import Foundation
import simd

/// Bone indices for the unified 25-bone vertebrate biomechanical skeleton shared by all 6 land animals
/// (Brachiosaurus, Triceratops, Red Deer Stag, Alpine Ibex, Brown Bear, Walking Grouse).
public enum LandAnimalBone: Int, CaseIterable, Sendable {
    case pelvis = 0
    case lumbar = 1
    case thorax = 2
    case neck0 = 3
    case neck1 = 4
    case head = 5
    case tail0 = 6
    case tail1 = 7
    case tail2 = 8

    // Forelimbs (or Left/Right legs on bipedal Walking Grouse)
    case lfUpper = 9
    case lfLower = 10
    case lfCannon = 11
    case lfFoot = 12

    case rfUpper = 13
    case rfLower = 14
    case rfCannon = 15
    case rfFoot = 16

    // Hindlimbs (or Left/Right balance wings on bipedal Walking Grouse)
    case lrUpper = 17
    case lrLower = 18
    case lrCannon = 19
    case lrFoot = 20

    case rrUpper = 21
    case rrLower = 22
    case rrCannon = 23
    case rrFoot = 24

    public static let count = 25
}

/// Gait archetype modeled after real extant mammals & ground birds.
public enum LandAnimalGaitModel: Sendable {
    /// Graviportal columnar walk + fast amble (African Elephant + Giraffe neck model -> Brachiosaurus).
    /// High duty factor (~0.74 walk -> 0.56 fast amble), strict 4-beat lateral sequence, never airborne.
    case elephantGiraffe
    /// Heavy muscular walk -> brisk diagonal trot -> heavy lumbering canter (Rhinoceros model -> Triceratops).
    case rhinoceros
    /// Cursorial ungulate: crisp 4-beat walk -> 3-beat canter -> explosive bounding transverse gallop with spinal pumping (Red Deer / Ibex).
    case cervid
    /// Plantigrade heavy carnivore: pace-biased rolling lateral amble -> running walk -> lumbering gallop (Brown Bear).
    case ursidPlantigrade
    /// Bipedal galliform ground bird: alternating strut with hold-and-thrust optokinetic head-bobbing -> horizontal scurrying dash (Grouse).
    case galliformBiped
}

/// Bind-pose joint coordinates for one articulated 3-bone + foot vertebrate limb (right side `+X`; left mirrors `-X`).
public struct LimbBindDef: Sendable {
    public let root: SIMD3<Float>       // Shoulder (forelimb) or Hip (hindlimb)
    public let mid1: SIMD3<Float>       // Elbow (forelimb, back) or Stifle/Knee (hindlimb/bird, forward)
    public let mid2: SIMD3<Float>       // Carpus/Wrist (forelimb, fwd) or Hock/Intertarsal (hindlimb/bird, back)
    public let ankle: SIMD3<Float>      // Fetlock / Distal ankle
    public let foot: SIMD3<Float>       // Ground-contact sole center (y = 0)
    /// +1 bends forward (-Z), -1 bends backward (+Z) in sagittal (z, y) plane.
    public let upperBendDir: Float      // Forelimb elbow = -1 (back); Hindlimb/bird stifle = +1 (forward)
    public let lowerBendDir: Float      // Forelimb carpus = +1 (forward); Hindlimb/bird hock = -1 (backward)
    /// Lateral outward plane tilt (radians) for slightly averted elbows (Triceratops ~0.18, Bear ~0.11, others 0).
    public let abductionRad: Float
    /// How straight the limb column stays during weight-bearing stance (0..1; 0.96 elephant pillar, 0.78-0.90 agile/rhino).
    public let stanceStraightness: Float
    /// Foot-lift height at peak swing (meters in unscaled bind space).
    public let walkLiftHeight: Float
    public let runLiftHeight: Float
    /// How much the lower joint (carpus / hock) folds during peak swing flexion (drives forelimb carpus angle / hindlimb L12 shortening).
    public let swingFoldFactor: Float
    /// How much the foot/pastern pitches down/back (toe-tuck / hoof-curl) during mid-swing (radians).
    public let swingFootDroopRad: Float
    /// Elastic fetlock/ankle cushion dip under mid-stance load (meters).
    public let stanceCushion: Float
    /// Natural resting foot Z stagger offset when standing calmly (positive = back, negative = forward; mirrored asymmetrically L/R).
    public let restStaggerZ: Float
    /// Foot heel-to-toe roll amplitude at strike/push-off (radians).
    public let footRollRad: Float
}

/// Complete bind-pose anatomical & biomechanical specification for one land-animal species.
public struct LandAnimalSkeletonDef: Sendable {
    public let species: WildlifeSpecies
    public let gaitModel: LandAnimalGaitModel
    public let isBiped: Bool

    // Axial skeleton bind joint positions (y = up, -z = forward, +x = right)
    public let pelvisPos: SIMD3<Float>
    public let lumbarPos: SIMD3<Float>
    public let thoraxPos: SIMD3<Float>
    public let neck0Pos: SIMD3<Float>
    public let neck1Pos: SIMD3<Float>
    public let headPos: SIMD3<Float>    // Atlanto-occipital joint (rigid skull pivot!)
    public let snoutPos: SIMD3<Float>   // Distal skull reference for head bone orientation
    public let tail0Pos: SIMD3<Float>
    public let tail1Pos: SIMD3<Float>
    public let tail2Pos: SIMD3<Float>
    public let tailTipPos: SIMD3<Float>

    // Right-side limb definitions (left side mirrors X)
    public let forelimb: LimbBindDef
    public let hindlimb: LimbBindDef

    // Breathing, weight-shift, spinal mobility & behavioral posture amplitudes
    public let breathFreqHz: Float
    public let breathAmp: Float
    public let spineWalkYaw: Float      // Horizontal S-curve counter-yaw during walking (rad)
    public let spineWalkRoll: Float     // Shoulder/pelvis roll during walking (rad)
    public let spineRunFlex: Float      // Sagittal lumbar flexion/extension during running/galloping (rad)
    public let walkHeaveAmp: Float      // Inverted-pendulum vertical bounce during walk (m)
    public let runBounceAmp: Float      // Aerial / running bounce amplitude (m)
    public let walkSwayX: Float         // Lateral CoM shift over stance legs during walk (m)
    public let grazeNeckPitch: Float    // Neck pitch drop when calmly grazing/browsing (rad; negative = down)
    public let grazeHeadPitch: Float    // Head pitch during grazing (rad)
    public let alertNeckLift: Float     // Neck pitch lift when alert/curious (rad; positive = up)
    public let scanYawAmp: Float        // Idle fixation-saccade head scan amplitude (rad)
    public let neckSwingCounterPitch: Float // Inertial neck nod during walking/running (giraffe/deer/rhino)
    public let tailWaveAmp: Float       // Traveling-wave lateral tail sway amplitude (rad)
    public let tailRunLift: Float       // Tail elevation when alert or fleeing (rad)
    public let trunkPitchFollow: Float  // Fraction of terrain fore-aft pitch absorbed by spine (0.78..0.88)
    public let trunkRollFollow: Float   // Fraction of terrain side-slope roll absorbed by spine (0.28..0.42)
}

/// Per-frame live input passed from `WildlifeGroundAnimalSimulator` / `WildlifeGroundWalkerEvaluator`
/// into `LandAnimalRigSolver` to compute exact 25-bone GPU skinning matrices.
public struct LandAnimalPoseInput: Sendable {
    public var worldTime: Double
    public var animSeed: Float
    public var stridePhase: Float       // 0 .. 2*pi, locked 1:1 to ground travel
    public var gaitBlend: Float         // 0 = standing/browsing, 1 = full locomotion
    public var runBlend: Float          // 0 = walk, 0.5 = trot/canter, 1 = full run/gallop
    public var turnBias: Float          // -1..1 signed turning curvature bias (+ = right turn)
    public var terrainPitch: Float      // rad (+ = uphill forward)
    public var terrainCrossSlope: Float // rad (+ = terrain rises to animal's right +X)
    public var lookYaw: Float           // rad (+ = look right toward cyclist)
    public var alertLevel: Float        // 0..1 curiosity / vigilance
    public var headPitch: Float         // rad (+ = head up, - = peer down)
    public var walkDuty: Float
    public var runDuty: Float
    public var swingAmp: Float
    public var runStrideBoost: Float
    /// Optional exact per-foot local terrain height overrides (x=LF, y=RF, z=LR, w=RR in unscaled animal-local Y)
    /// sampled directly from the 3D terrain surface so feet plant flush even on convex crests & concave hollows!
    public var footGroundYOverrides: SIMD4<Float>?
    /// Normalized wading depth (0 = dry land, 1 = deep wading) for lifted wading knees, damped bounce, and head-up clearance.
    public var wadeDepthNorm: Float
    /// Optional minimum unscaled animal-local Y height that the snout must clear (e.g. live water surface at projected snout XZ + margin).
    public var minSnoutLocalY: Float?

    public init(
        worldTime: Double,
        animSeed: Float,
        stridePhase: Float,
        gaitBlend: Float,
        runBlend: Float,
        turnBias: Float,
        terrainPitch: Float,
        terrainCrossSlope: Float,
        lookYaw: Float,
        alertLevel: Float,
        headPitch: Float,
        walkDuty: Float,
        runDuty: Float,
        swingAmp: Float,
        runStrideBoost: Float,
        footGroundYOverrides: SIMD4<Float>? = nil,
        wadeDepthNorm: Float = 0.0,
        minSnoutLocalY: Float? = nil
    ) {
        self.worldTime = worldTime
        self.animSeed = animSeed
        self.stridePhase = stridePhase
        self.gaitBlend = gaitBlend
        self.runBlend = runBlend
        self.turnBias = turnBias
        self.terrainPitch = terrainPitch
        self.terrainCrossSlope = terrainCrossSlope
        self.lookYaw = lookYaw
        self.alertLevel = alertLevel
        self.headPitch = headPitch
        self.walkDuty = walkDuty
        self.runDuty = runDuty
        self.swingAmp = swingAmp
        self.runStrideBoost = runStrideBoost
        self.footGroundYOverrides = footGroundYOverrides
        self.wadeDepthNorm = wadeDepthNorm
        self.minSnoutLocalY = minSnoutLocalY
    }
}

/// Solved 3-bone + foot joint positions for testing & verification.
public struct SolvedLimbJoints: Sendable {
    public let j0: SIMD3<Float> // Root (Shoulder / Hip)
    public let j1: SIMD3<Float> // Elbow / Stifle
    public let j2: SIMD3<Float> // Carpus / Hock
    public let j3: SIMD3<Float> // Fetlock / Ankle
    public let j4: SIMD3<Float> // Foot sole contact point
}

/// Closed-form 3-bone vertebrate limb IK + 25-bone biomechanical posture & gait solver for all 6 land animals.
public enum LandAnimalRigSolver {
    public static let boneCount = LandAnimalBone.count

    // MARK: - Species Anatomical Skeleton Definitions (1:1 Matched to Mesh Bind Poses!)

    public static func skeletonDef(for species: WildlifeSpecies) -> LandAnimalSkeletonDef? {
        switch species {
        case .brachiosaurus:
            return brachiosaurusDef
        case .triceratops:
            return triceratopsDef
        case .stag:
            return stagDef
        case .ibex:
            return ibexDef
        case .bear:
            return bearDef
        case .walkingBird:
            return grouseDef
        default:
            return nil
        }
    }

    // 1. Brachiosaurus — African Elephant (columnar limbs, 74% duty lateral walk, fast amble) + Giraffe (neck momentum & high browsing)
    public static let brachiosaurusDef = LandAnimalSkeletonDef(
        species: .brachiosaurus,
        gaitModel: .elephantGiraffe,
        isBiped: false,
        pelvisPos: SIMD3<Float>(0, 4.18,  1.88),
        lumbarPos: SIMD3<Float>(0, 4.76,  0.10),
        thoraxPos: SIMD3<Float>(0, 5.42, -1.70),
        neck0Pos:  SIMD3<Float>(0, 5.65, -2.72),
        neck1Pos:  SIMD3<Float>(0, 9.10, -4.60),
        headPos:   SIMD3<Float>(0, 12.22, -5.96),
        snoutPos:  SIMD3<Float>(0, 12.20, -7.08),
        tail0Pos:  SIMD3<Float>(0, 3.65,  2.95),
        tail1Pos:  SIMD3<Float>(0, 2.85,  5.65),
        tail2Pos:  SIMD3<Float>(0, 2.32,  8.35),
        tailTipPos: SIMD3<Float>(0, 2.15, 10.45),
        forelimb: LimbBindDef(
            root:  SIMD3<Float>(0.98, 4.65, -1.74),
            mid1:  SIMD3<Float>(1.12, 2.95, -1.50), // Elephant elbow (gentle columnar backward angle -> reserve reach!)
            mid2:  SIMD3<Float>(1.12, 1.32, -1.82), // Elephant carpus/wrist
            ankle: SIMD3<Float>(1.12, 0.42, -1.78),
            foot:  SIMD3<Float>(1.12, 0.00, -1.80),
            upperBendDir: -1.0,
            lowerBendDir:  1.0,
            abductionRad:  0.03,
            stanceStraightness: 0.96,
            walkLiftHeight: 0.56,
            runLiftHeight:  0.76,
            swingFoldFactor: 0.14,
            swingFootDroopRad: 0.24,
            stanceCushion: 0.06,
            restStaggerZ: 0.26,
            footRollRad: 0.14
        ),
        hindlimb: LimbBindDef(
            root:  SIMD3<Float>(0.86, 3.82, 1.84),
            mid1:  SIMD3<Float>(1.04, 2.28, 1.52), // Elephant forward-facing stifle/knee!
            mid2:  SIMD3<Float>(1.04, 0.96, 1.94), // Low elephant ankle/tarsus
            ankle: SIMD3<Float>(1.04, 0.36, 1.84),
            foot:  SIMD3<Float>(1.04, 0.00, 1.84),
            upperBendDir:  1.0,
            lowerBendDir: -1.0,
            abductionRad:  0.02,
            stanceStraightness: 0.95,
            walkLiftHeight: 0.50,
            runLiftHeight:  0.68,
            swingFoldFactor: 0.13,
            swingFootDroopRad: 0.22,
            stanceCushion: 0.05,
            restStaggerZ: 0.24,
            footRollRad: 0.14
        ),
        breathFreqHz: 0.14,
        breathAmp: 0.045,
        spineWalkYaw: 0.045,
        spineWalkRoll: 0.035,
        spineRunFlex: 0.030,
        walkHeaveAmp: 0.075,
        runBounceAmp: 0.125,
        walkSwayX: 0.115,
        grazeNeckPitch: -0.14, // High-canopy browsing sweep rather than ground grazing
        grazeHeadPitch: -0.12,
        alertNeckLift: 0.08,
        scanYawAmp: 0.34,
        neckSwingCounterPitch: 0.055,
        tailWaveAmp: 0.16,
        tailRunLift: 0.10,
        trunkPitchFollow: 0.80,
        trunkRollFollow: 0.32
    )

    // 2. Triceratops — Rhinoceros locomotion model (near-parasagittal slightly averted elbows, flexed rhino hindlegs, brisk trot/canter)
    public static let triceratopsDef = LandAnimalSkeletonDef(
        species: .triceratops,
        gaitModel: .rhinoceros,
        isBiped: false,
        pelvisPos: SIMD3<Float>(0, 1.94,  1.20),
        lumbarPos: SIMD3<Float>(0, 2.04, -0.05),
        thoraxPos: SIMD3<Float>(0, 1.86, -1.28),
        neck0Pos:  SIMD3<Float>(0, 1.76, -1.88),
        neck1Pos:  SIMD3<Float>(0, 1.74, -2.14),
        headPos:   SIMD3<Float>(0, 1.72, -2.30), // Rigid skull + frill + brow horns pivot cleanly here!
        snoutPos:  SIMD3<Float>(0, 1.24, -3.68),
        tail0Pos:  SIMD3<Float>(0, 1.56,  2.02),
        tail1Pos:  SIMD3<Float>(0, 1.24,  3.26),
        tail2Pos:  SIMD3<Float>(0, 1.02,  4.44),
        tailTipPos: SIMD3<Float>(0, 0.96, 5.18),
        forelimb: LimbBindDef(
            root:  SIMD3<Float>(0.66, 1.54, -1.22),
            mid1:  SIMD3<Float>(0.94, 0.94, -1.04), // Slightly out-bowed muscular ceratopsian/rhino elbow!
            mid2:  SIMD3<Float>(0.86, 0.48, -1.20), // Stout carpus/wrist
            ankle: SIMD3<Float>(0.85, 0.16, -1.24),
            foot:  SIMD3<Float>(0.85, 0.00, -1.26),
            upperBendDir: -1.0,
            lowerBendDir:  1.0,
            abductionRad:  0.20, // ~11.5 deg outward elbow flare per Fujiwara & Hutchinson (2012)
            stanceStraightness: 0.88,
            walkLiftHeight: 0.24,
            runLiftHeight:  0.40,
            swingFoldFactor: 0.22,
            swingFootDroopRad: 0.28,
            stanceCushion: 0.04,
            restStaggerZ: 0.14,
            footRollRad: 0.18
        ),
        hindlimb: LimbBindDef(
            root:  SIMD3<Float>(0.64, 1.68, 1.22),
            mid1:  SIMD3<Float>(0.84, 1.12, 0.98), // Muscular forward rhino stifle
            mid2:  SIMD3<Float>(0.84, 0.56, 1.34), // Distinct backward rhino hock
            ankle: SIMD3<Float>(0.84, 0.18, 1.26),
            foot:  SIMD3<Float>(0.84, 0.00, 1.26),
            upperBendDir:  1.0,
            lowerBendDir: -1.0,
            abductionRad:  0.04,
            stanceStraightness: 0.85,
            walkLiftHeight: 0.23,
            runLiftHeight:  0.39,
            swingFoldFactor: 0.21,
            swingFootDroopRad: 0.26,
            stanceCushion: 0.04,
            restStaggerZ: 0.16,
            footRollRad: 0.18
        ),
        breathFreqHz: 0.22,
        breathAmp: 0.024,
        spineWalkYaw: 0.065,
        spineWalkRoll: 0.052,
        spineRunFlex: 0.085,
        walkHeaveAmp: 0.036,
        runBounceAmp: 0.145,
        walkSwayX: 0.055,
        grazeNeckPitch: -0.34,
        grazeHeadPitch: -0.22,
        alertNeckLift: 0.14,
        scanYawAmp: 0.36,
        neckSwingCounterPitch: 0.060,
        tailWaveAmp: 0.19,
        tailRunLift: 0.18,
        trunkPitchFollow: 0.84,
        trunkRollFollow: 0.36
    )

    // 3. Red Deer Stag — Agile cervid (Z-shaped hock hindleg, crisp carpus fold, deep grazing, bounding transverse gallop with spine flexion!)
    public static let stagDef = LandAnimalSkeletonDef(
        species: .stag,
        gaitModel: .cervid,
        isBiped: false,
        pelvisPos: SIMD3<Float>(0, 1.24,  0.50),
        lumbarPos: SIMD3<Float>(0, 1.21,  0.04),
        thoraxPos: SIMD3<Float>(0, 1.28, -0.46),
        neck0Pos:  SIMD3<Float>(0, 1.36, -0.62),
        neck1Pos:  SIMD3<Float>(0, 1.66, -0.82),
        headPos:   SIMD3<Float>(0, 1.92, -0.98), // Rigid skull + antlers + ears + eyes!
        snoutPos:  SIMD3<Float>(0, 1.86, -1.34),
        tail0Pos:  SIMD3<Float>(0, 1.24,  0.74),
        tail1Pos:  SIMD3<Float>(0, 1.14,  0.80),
        tail2Pos:  SIMD3<Float>(0, 1.07,  0.84),
        tailTipPos: SIMD3<Float>(0, 1.02, 0.86),
        forelimb: LimbBindDef(
            root:  SIMD3<Float>(0.14, 1.24, -0.48),
            mid1:  SIMD3<Float>(0.16, 0.88, -0.36), // Backward-tucked deer elbow!
            mid2:  SIMD3<Float>(0.16, 0.50, -0.44), // Slender deer carpus ("front knee")
            ankle: SIMD3<Float>(0.16, 0.14, -0.44), // Fetlock
            foot:  SIMD3<Float>(0.16, 0.00, -0.49), // Forward-angled pastern & hoof
            upperBendDir: -1.0,
            lowerBendDir:  1.0,
            abductionRad:  0.0,
            stanceStraightness: 0.90,
            walkLiftHeight: 0.18,
            runLiftHeight:  0.38,
            swingFoldFactor: 0.30,
            swingFootDroopRad: 0.55,
            stanceCushion: 0.032,
            restStaggerZ: 0.11,
            footRollRad: 0.24
        ),
        hindlimb: LimbBindDef(
            root:  SIMD3<Float>(0.14, 1.22, 0.48),
            mid1:  SIMD3<Float>(0.17, 0.86, 0.34), // Forward-angled muscular thigh & stifle!
            mid2:  SIMD3<Float>(0.16, 0.48, 0.62), // Iconic sharp backward-angled deer hock!
            ankle: SIMD3<Float>(0.16, 0.14, 0.54), // Vertical slender cannon -> fetlock
            foot:  SIMD3<Float>(0.16, 0.00, 0.48), // Cloven hoof
            upperBendDir:  1.0,
            lowerBendDir: -1.0,
            abductionRad:  0.0,
            stanceStraightness: 0.84,
            walkLiftHeight: 0.17,
            runLiftHeight:  0.40,
            swingFoldFactor: 0.28,
            swingFootDroopRad: 0.48,
            stanceCushion: 0.035,
            restStaggerZ: 0.12,
            footRollRad: 0.26
        ),
        breathFreqHz: 0.32,
        breathAmp: 0.012,
        spineWalkYaw: 0.055,
        spineWalkRoll: 0.035,
        spineRunFlex: 0.24, // Explosive cervid lumbar spinal pumping during bounding gallop!
        walkHeaveAmp: 0.026,
        runBounceAmp: 0.24,
        walkSwayX: 0.022,
        grazeNeckPitch: -1.05, // Deep natural meadow grass grazing!
        grazeHeadPitch: -0.35,
        alertNeckLift: 0.16,
        scanYawAmp: 0.52,
        neckSwingCounterPitch: 0.075,
        tailWaveAmp: 0.12,
        tailRunLift: 0.58, // Iconic alert/fleeing deer tail flag!
        trunkPitchFollow: 0.85,
        trunkRollFollow: 0.35
    )

    // 4. Alpine Ibex — Nimble stocky mountain climber (Z-shaped climbing legs, sure-footed steep slope conformation, springy alpine bound)
    public static let ibexDef = LandAnimalSkeletonDef(
        species: .ibex,
        gaitModel: .cervid,
        isBiped: false,
        pelvisPos: SIMD3<Float>(0, 0.88,  0.36),
        lumbarPos: SIMD3<Float>(0, 0.87,  0.02),
        thoraxPos: SIMD3<Float>(0, 0.92, -0.34),
        neck0Pos:  SIMD3<Float>(0, 0.96, -0.46),
        neck1Pos:  SIMD3<Float>(0, 1.12, -0.58),
        headPos:   SIMD3<Float>(0, 1.24, -0.70), // Rigid bearded skull + sweeping ridged horns!
        snoutPos:  SIMD3<Float>(0, 1.17, -0.92),
        tail0Pos:  SIMD3<Float>(0, 0.88,  0.52),
        tail1Pos:  SIMD3<Float>(0, 0.92,  0.58),
        tail2Pos:  SIMD3<Float>(0, 0.96,  0.62),
        tailTipPos: SIMD3<Float>(0, 0.98, 0.65),
        forelimb: LimbBindDef(
            root:  SIMD3<Float>(0.13, 0.86, -0.35),
            mid1:  SIMD3<Float>(0.15, 0.60, -0.26), // Backward elbow
            mid2:  SIMD3<Float>(0.14, 0.36, -0.34), // Sturdy carpus
            ankle: SIMD3<Float>(0.14, 0.11, -0.34),
            foot:  SIMD3<Float>(0.14, 0.00, -0.38),
            upperBendDir: -1.0,
            lowerBendDir:  1.0,
            abductionRad:  0.02,
            stanceStraightness: 0.88,
            walkLiftHeight: 0.13,
            runLiftHeight:  0.29,
            swingFoldFactor: 0.28,
            swingFootDroopRad: 0.45,
            stanceCushion: 0.024,
            restStaggerZ: 0.08,
            footRollRad: 0.22
        ),
        hindlimb: LimbBindDef(
            root:  SIMD3<Float>(0.12, 0.86, 0.35),
            mid1:  SIMD3<Float>(0.15, 0.61, 0.24), // Forward stifle
            mid2:  SIMD3<Float>(0.15, 0.35, 0.46), // Sharp mountain-goat hock
            ankle: SIMD3<Float>(0.15, 0.11, 0.40),
            foot:  SIMD3<Float>(0.15, 0.00, 0.36),
            upperBendDir:  1.0,
            lowerBendDir: -1.0,
            abductionRad:  0.02,
            stanceStraightness: 0.83,
            walkLiftHeight: 0.13,
            runLiftHeight:  0.30,
            swingFoldFactor: 0.27,
            swingFootDroopRad: 0.42,
            stanceCushion: 0.026,
            restStaggerZ: 0.09,
            footRollRad: 0.24
        ),
        breathFreqHz: 0.36,
        breathAmp: 0.009,
        spineWalkYaw: 0.055,
        spineWalkRoll: 0.038,
        spineRunFlex: 0.22,
        walkHeaveAmp: 0.019,
        runBounceAmp: 0.18,
        walkSwayX: 0.018,
        grazeNeckPitch: -0.92,
        grazeHeadPitch: -0.30,
        alertNeckLift: 0.15,
        scanYawAmp: 0.56,
        neckSwingCounterPitch: 0.065,
        tailWaveAmp: 0.14,
        tailRunLift: 0.45,
        trunkPitchFollow: 0.86,
        trunkRollFollow: 0.38
    )

    // 5. Brown Bear — Heavy plantigrade ursid (pace-biased lateral amble, big shoulder/spine roll, flat long hind soles!)
    public static let bearDef = LandAnimalSkeletonDef(
        species: .bear,
        gaitModel: .ursidPlantigrade,
        isBiped: false,
        pelvisPos: SIMD3<Float>(0, 1.02,  0.60),
        lumbarPos: SIMD3<Float>(0, 1.05,  0.10),
        thoraxPos: SIMD3<Float>(0, 1.22, -0.48), // Signature grizzly shoulder hump!
        neck0Pos:  SIMD3<Float>(0, 1.13, -0.86),
        neck1Pos:  SIMD3<Float>(0, 1.16, -1.04),
        headPos:   SIMD3<Float>(0, 1.20, -1.18), // Proud broad grizzly skull clear of shoulders!
        snoutPos:  SIMD3<Float>(0, 1.10, -1.64),
        tail0Pos:  SIMD3<Float>(0, 0.96,  0.94),
        tail1Pos:  SIMD3<Float>(0, 0.93,  0.99),
        tail2Pos:  SIMD3<Float>(0, 0.91,  1.02),
        tailTipPos: SIMD3<Float>(0, 0.90, 1.04),
        forelimb: LimbBindDef(
            root:  SIMD3<Float>(0.27, 1.08, -0.48),
            mid1:  SIMD3<Float>(0.33, 0.66, -0.38), // Heavy backward/slightly outward elbow
            mid2:  SIMD3<Float>(0.30, 0.30, -0.48), // Sturdy bear wrist
            ankle: SIMD3<Float>(0.29, 0.08, -0.52),
            foot:  SIMD3<Float>(0.28, 0.00, -0.56), // Broad slightly toed-in forepaw
            upperBendDir: -1.0,
            lowerBendDir:  1.0,
            abductionRad:  0.12, // Grizzly frontal-plane lateral thrust
            stanceStraightness: 0.88,
            walkLiftHeight: 0.16,
            runLiftHeight:  0.30,
            swingFoldFactor: 0.24,
            swingFootDroopRad: 0.34,
            stanceCushion: 0.028,
            restStaggerZ: 0.13,
            footRollRad: 0.20
        ),
        hindlimb: LimbBindDef(
            root:  SIMD3<Float>(0.23, 1.00, 0.58),
            mid1:  SIMD3<Float>(0.30, 0.64, 0.46), // Forward stifle
            mid2:  SIMD3<Float>(0.29, 0.26, 0.64), // Low plantigrade bear heel/ankle!
            ankle: SIMD3<Float>(0.29, 0.07, 0.56), // Flat plantigrade hind sole
            foot:  SIMD3<Float>(0.29, 0.00, 0.50), // Broad clawed hindpaw
            upperBendDir:  1.0,
            lowerBendDir: -1.0,
            abductionRad:  0.05,
            stanceStraightness: 0.86,
            walkLiftHeight: 0.15,
            runLiftHeight:  0.30,
            swingFoldFactor: 0.22,
            swingFootDroopRad: 0.28,
            stanceCushion: 0.022,
            restStaggerZ: 0.14,
            footRollRad: 0.22
        ),
        breathFreqHz: 0.24,
        breathAmp: 0.018,
        spineWalkYaw: 0.105,  // Iconic grizzly rolling shoulder/pelvis sway!
        spineWalkRoll: 0.088, // Pronounced lateral body roll over plantigrade paws!
        spineRunFlex: 0.18,
        walkHeaveAmp: 0.025,
        runBounceAmp: 0.16,
        walkSwayX: 0.055,
        grazeNeckPitch: -0.48, // Low foraging / sniffing meadow ground
        grazeHeadPitch: -0.24,
        alertNeckLift: 0.22,   // Sniffing the wind alertly
        scanYawAmp: 0.44,
        neckSwingCounterPitch: 0.065,
        tailWaveAmp: 0.06,
        tailRunLift: 0.10,
        trunkPitchFollow: 0.84,
        trunkRollFollow: 0.40
    )

    // 6. Walking Grouse — Galliform ground bird (3-bone avian legs with backward intertarsal ankle, hold-and-thrust head-bob, fluttering run wings!)
    public static let grouseDef = LandAnimalSkeletonDef(
        species: .walkingBird,
        gaitModel: .galliformBiped,
        isBiped: true,
        pelvisPos: SIMD3<Float>(0, 0.37,  0.14),
        lumbarPos: SIMD3<Float>(0, 0.41,  0.00),
        thoraxPos: SIMD3<Float>(0, 0.44, -0.14),
        neck0Pos:  SIMD3<Float>(0, 0.50, -0.22), // Lower cervical drive (powers hold-and-thrust head-bob!)
        neck1Pos:  SIMD3<Float>(0, 0.62, -0.28),
        headPos:   SIMD3<Float>(0, 0.72, -0.32), // Rigid bird skull + beak + eyes
        snoutPos:  SIMD3<Float>(0, 0.70, -0.45),
        tail0Pos:  SIMD3<Float>(0, 0.40,  0.28),
        tail1Pos:  SIMD3<Float>(0, 0.52,  0.39),
        tail2Pos:  SIMD3<Float>(0, 0.62,  0.48),
        tailTipPos: SIMD3<Float>(0, 0.68, 0.54),
        // On biped grouse, `forelimb` slot holds the avian legs (chan +1/-1 -> bones 9..16)
        forelimb: LimbBindDef(
            root:  SIMD3<Float>(0.08, 0.34,  0.02), // Hip tucked in feathered flank
            mid1:  SIMD3<Float>(0.08, 0.24, -0.05), // Forward avian knee (inside drumstick)
            mid2:  SIMD3<Float>(0.08, 0.14,  0.06), // Classic backward avian intertarsal "ankle"!
            ankle: SIMD3<Float>(0.08, 0.025, 0.00), // Metatarsal toe base
            foot:  SIMD3<Float>(0.08, 0.00, -0.05), // 3 spreading forward toes
            upperBendDir:  1.0, // Avian knee bends FORWARD (-Z)!
            lowerBendDir: -1.0, // Avian intertarsal joint bends BACKWARD (+Z)!
            abductionRad:  0.0,
            stanceStraightness: 0.78,
            walkLiftHeight: 0.070,
            runLiftHeight:  0.115,
            swingFoldFactor: 0.34,
            swingFootDroopRad: 0.72, // Crisp bird toe-curl during swing!
            stanceCushion: 0.012,
            restStaggerZ: 0.032,
            footRollRad: 0.25
        ),
        // On biped grouse, `hindlimb` slot holds the folded flank wings (chan +3/-3 -> bones 17..24)
        hindlimb: LimbBindDef(
            root:  SIMD3<Float>(0.18, 0.44, -0.08),
            mid1:  SIMD3<Float>(0.20, 0.40,  0.04),
            mid2:  SIMD3<Float>(0.17, 0.37,  0.16),
            ankle: SIMD3<Float>(0.13, 0.36,  0.24),
            foot:  SIMD3<Float>(0.10, 0.35,  0.28),
            upperBendDir: -1.0,
            lowerBendDir:  1.0,
            abductionRad:  0.0,
            stanceStraightness: 0.90,
            walkLiftHeight: 0.0,
            runLiftHeight:  0.0,
            swingFoldFactor: 0.0,
            swingFootDroopRad: 0.0,
            stanceCushion: 0.0,
            restStaggerZ: 0.0,
            footRollRad: 0.0
        ),
        breathFreqHz: 0.65,
        breathAmp: 0.004,
        spineWalkYaw: 0.06,
        spineWalkRoll: 0.075, // Subtle avian side-to-side hip waddle
        spineRunFlex: 0.08,
        walkHeaveAmp: 0.014,
        runBounceAmp: 0.026,
        walkSwayX: 0.018,
        grazeNeckPitch: -0.95, // Crisp pecking bursts down to ground
        grazeHeadPitch: -0.35,
        alertNeckLift: 0.16,
        scanYawAmp: 0.65,
        neckSwingCounterPitch: 0.0,
        tailWaveAmp: 0.05,
        tailRunLift: -0.45, // Lowers & streams tail horizontally backward while scurrying!
        trunkPitchFollow: 0.72,
        trunkRollFollow: 0.32
    )

    // MARK: - Closed-Form 3-Bone Vertebrate Limb IK Solver

    /// Solves exact closed-form 3-bone vertebrate limb kinematics (`J0 -> J1 -> J2 -> J3 -> J4`):
    /// - Preserves exact bone lengths `(L1, L2, L3, L4)` with zero snapping or NaN across all postures.
    /// - Enforces true anatomical joint bends:
    ///   - Forelimb: Elbow (`J1`) bends BACKWARD (`-1`), Carpus (`J2`) bends FORWARD (`+1`)
    ///   - Hindlimb / Avian leg: Stifle/Knee (`J1`) bends FORWARD (`+1`), Hock/Intertarsal (`J2`) bends BACKWARD (`-1`)
    /// - Supports lateral elbow abduction (`abductionRad`) for near-parasagittal ceratopsians & bears.
    public static func solveThreeBoneLimb(
        bind: LimbBindDef,
        sideSign: Float,         // -1 = Left (-X), +1 = Right (+X)
        rootWorld: SIMD3<Float>, // Live posed shoulder or hip joint in animal-local space
        footWorld: SIMD3<Float>, // Target foot ground/swing contact point in animal-local space
        footPitchRad: Float,     // Pitch of foot/pastern relative to horizontal (+ = toe up, - = toe down/tucked)
        groundNormal: SIMD3<Float>,
        stanceWeight: Float,     // 1 = planted flat on ground plane, 0 = mid-air swing
        swingLiftFrac: Float     // 0 = stance, 0..1 = normalized mid-swing lift height (drives carpus/hock fold)
    ) -> SolvedLimbJoints {
        // Mirror right-side bind coordinates when solving a left limb
        let b0 = SIMD3<Float>(bind.root.x * sideSign, bind.root.y, bind.root.z)
        let b1 = SIMD3<Float>(bind.mid1.x * sideSign, bind.mid1.y, bind.mid1.z)
        let b2 = SIMD3<Float>(bind.mid2.x * sideSign, bind.mid2.y, bind.mid2.z)
        let b3 = SIMD3<Float>(bind.ankle.x * sideSign, bind.ankle.y, bind.ankle.z)
        let b4 = SIMD3<Float>(bind.foot.x * sideSign, bind.foot.y, bind.foot.z)

        let L1 = max(0.02, simd_length(b1 - b0))
        let L2 = max(0.02, simd_length(b2 - b1))
        let L3 = max(0.02, simd_length(b3 - b2))
        let L4 = max(0.01, simd_length(b4 - b3))
        let L12Rest = simd_length(b2 - b0)
        let Ltot = L1 + L2 + L3

        // 1. Place fetlock/ankle (`J3`) cleanly above `footWorld` (`J4`) using anatomical pastern vector
        //    rotated by ground slope (when planted) or swing toe-droop (when airborne).
        let bindPastern = b3 - b4 // points from sole up-and-slightly-back to fetlock
        let slopePitch = atan2(groundNormal.z, max(0.25, groundNormal.y)) // + when ground rises forward (-Z)
        let slopeRoll = atan2(-groundNormal.x, max(0.25, groundNormal.y)) // + when ground rises to right (+X)
        let effFootPitch = slopePitch * stanceWeight + footPitchRad
        let effFootRoll = slopeRoll * stanceWeight

        var pasternVec = rotateX(bindPastern, effFootPitch)
        pasternVec = rotateRollRight(pasternVec, -effFootRoll)
        // Subtle elastic fetlock drop under mid-stance weight load
        let cushionDrop = bind.stanceCushion * stanceWeight
        pasternVec.y = max(L4 * 0.15, pasternVec.y - cushionDrop)
        let pLen = simd_length(pasternVec)
        if pLen > 1e-4 { pasternVec *= (L4 / pLen) }

        var j0 = rootWorld
        var j4 = footWorld
        var j3 = j4 + pasternVec

        // Guard reach: during stance, real scapulae/pelvises slide slightly downward along the ribcage/hip
        // to preserve exact ground contact; beyond that small compliance margin, smoothly clamp reach to 99.2% of Ltot.
        let maxReach = Ltot * 0.992
        let rawVec = j3 - j0
        let rawDist = simd_length(rawVec)
        if rawDist > maxReach && rawDist > 1e-4 {
            let excess = rawDist - maxReach
            let maxSocketCompliance = Ltot * 0.045 * stanceWeight
            let appliedCompliance = min(excess, maxSocketCompliance)
            if appliedCompliance > 1e-5 {
                j0 += (rawVec / rawDist) * appliedCompliance
            }
            let remVec = j3 - j0
            let remDist = simd_length(remVec)
            if remDist > maxReach && remDist > 1e-4 {
                j3 = j0 + remVec * (maxReach / remDist)
                j4 = j3 - pasternVec
            }
        }

        // 2. Construct the limb's primary sagittal solving plane (forelimbs also apply optional lateral elbow abduction).
        let isForelimb = (bind.upperBendDir < 0 && bind.lowerBendDir > 0)
        let heavyForelimbBlend = clamp01((abs(bind.abductionRad) - 0.04) / 0.08)
        let dVec = j3 - j0
        let D = max(0.02, simd_length(dVec))
        let eHat = dVec / D

        let refLat = SIMD3<Float>(1, 0, 0)
        let proj = refLat - eHat * simd_dot(refLat, eHat)
        let planeLat = simd_length_squared(proj) > 1e-6 ? simd_normalize(proj) : SIMD3<Float>(1, 0, 0)

        // Forward perpendicular in the limb plane: when eHat = (0, -1, 0) and planeLat = (1, 0, 0),
        // cross(planeLat, eHat) = (1,0,0) x (0,-1,0) = (0, 0, -1) = FORWARD (-Z)!!
        let fwdPerp = simd_normalize(simd_cross(planeLat, eHat))

        // 3. Solve 3-bone vertebrate limb `(J0 -> J1 -> J2 -> J3)`:
        //    - Quadruped FORELIMBS (`upperBendDir < 0, lowerBendDir > 0`):
        //      In real elephants, sauropods, ungulates & carnivores, the carpus/wrist ("front knee", `J2`) locks
        //      into a straight weight-bearing column during stance and only flexes forward when unweighted/lifted
        //      in swing; stance compression is absorbed by the elbow (`J1`) flexing backward.
        //      Factorizing Stage-1 `(L1, L23)` -> `J1` (elbow) and Stage-2 `(L2, L3)` -> `J2` (carpus) directly
        //      controls carpus straightness in stance and crisp forward carpus flexion during swing!
        //    - Quadruped HINDLIMBS & AVIAN LEGS (`upperBendDir > 0, lowerBendDir < 0`):
        //      Retain their natural Z-shaped stifle/hock posture via Stage-1 `(L12, L3)` -> `J2` (hock/ankle)
        //      followed by Stage-2 `(L1, L2)` -> `J1` (stifle/knee).
        let j1: SIMD3<Float>
        let j2: SIMD3<Float>

        if isForelimb {
            // Target carpus ("front knee") bend angle: straight columnar strut in stance (~2-3 deg),
            // smoothly flexing forward only when unweighted/lifted during swing, then extending straight before touchdown.
            let stanceCarpusRad = mix(0.055, 0.032, clamp01((bind.stanceStraightness - 0.85) / 0.12))
            let peakSwingCarpusRad = min(1.75, 0.55 + bind.swingFoldFactor * 3.1)
            let swingFlex = pow(clamp01(swingLiftFrac), 1.25)
            let targetCarpusRad = mix(stanceCarpusRad, peakSwingCarpusRad, swingFlex)
            let rawL23Target = sqrt(max(1e-6, L2 * L2 + L3 * L3 + 2.0 * L2 * L3 * cos(targetCarpusRad)))
            // During lifted swing, cap Stage-1 chord bend (58 deg slender/columnar, 48 deg thick muscular limbs)
            // so deep gallop/wading compression redistributes into natural carpus tuck rather than elbow fold-through.
            // Ramp in gradually across mid-lift (0.18..0.68) so steep-slope stance elbows don't flick the carpus at lift-off.
            let maxStage1Rad = mix(1.0123, 0.8378, heavyForelimbBlend)
            let sinPhi = sin(maxStage1Rad)
            let disc = D * D - L1 * L1 * sinPhi * sinPhi
            let l23ElbowCap: Float = disc >= 0.0 ? (-L1 * cos(maxStage1Rad) + sqrt(disc)) : 0.0
            let capW = smoothstep01(0.18, 0.68, swingLiftFrac)
            let rawL23 = mix(rawL23Target, min(rawL23Target, l23ElbowCap), capW)

            // Strict triangle-inequality feasibility clamp for BOTH Stage-1 `(L1, L23, D)` AND Stage-2 `(L2, L3, L23)`!
            let eps = 0.004 * Ltot
            let l23Min = abs(L2 - L3) + 0.04 * (L2 + L3)
            let l23Max = (L2 + L3) * 0.9998
            let feasibleLo = max(l23Min, abs(D - L1) + eps)
            let feasibleHi = min(l23Max, D + L1 - eps)
            let L23: Float
            if feasibleLo <= feasibleHi {
                L23 = max(feasibleLo, min(feasibleHi, rawL23))
            } else {
                L23 = 0.5 * (feasibleLo + feasibleHi)
            }

            // Stage-1 Two-Bone IK on `(J0, J3)` with `(L1, L23)` -> exact Elbow `J1` (bends backward `+Z`, optional lateral bow)
            var elbowDir = fwdPerp * bind.upperBendDir
            if abs(bind.abductionRad) > 1e-4 {
                let outBias = SIMD3<Float>(sideSign * sin(bind.abductionRad) * 1.15, 0, 0)
                let combined = elbowDir + outBias
                let projOut = combined - eHat * simd_dot(combined, eHat)
                if simd_length_squared(projOut) > 1e-6 {
                    elbowDir = simd_normalize(projOut)
                }
            }
            let a1 = (L1 * L1 - L23 * L23 + D * D) / (2.0 * D)
            let h1 = sqrt(max(0.0, L1 * L1 - a1 * a1))
            j1 = j0 + eHat * a1 + elbowDir * h1

            // Stage-2 Two-Bone IK on `(J1, J3)` with `(L2, L3)` -> exact Carpus `J2` (columnar in stance, bends forward `-Z` in swing)
            let lVec = j3 - j1
            let lD = max(0.01, simd_length(lVec))
            let lHat = lVec / lD
            let lProj = refLat - lHat * simd_dot(refLat, lHat)
            let lPlaneLat = simd_length_squared(lProj) > 1e-6 ? simd_normalize(lProj) : SIMD3<Float>(1, 0, 0)
            let lowerFwdPerp = simd_normalize(simd_cross(lPlaneLat, lHat))
            let a2 = (L2 * L2 - L3 * L3 + lD * lD) / (2.0 * lD)
            let h2 = sqrt(max(0.0, L2 * L2 - a2 * a2))
            j2 = j1 + lHat * a2 + lowerFwdPerp * (bind.lowerBendDir * h2)
        } else {
            // Stage-1 Two-Bone IK on `(J0, J3)` with effective upper-pair chord `L12` and lower segment `L3`
            // to find exact `J2` (Hock/Intertarsal on hindlimb & bird!).
            let dRest = simd_length(b3 - b0)
            let compressFrac = clamp01((Ltot - D) / max(0.05, Ltot - dRest * 0.55))
            // Blend smoothly between straight column at full extension and anatomical upper-pair bend at rest/compression/swing
            let l12Max = (L1 + L2) * 0.994
            let l12Min = abs(L1 - L2) + 0.04 * (L1 + L2)
            let targetL12Base = mix(l12Max, min(l12Max, L12Rest * (0.94 + 0.06 * bind.stanceStraightness)), pow(compressFrac, 0.72))
            let swingShorten = (L1 + L2) * bind.swingFoldFactor * swingLiftFrac
            let rawL12 = targetL12Base - swingShorten

            // Strict triangle-inequality feasibility clamp for BOTH Stage-1 `(L12, L3, D)` AND Stage-2 `(L1, L2, L12)`!
            let eps = 0.006 * Ltot
            let feasibleLo = max(l12Min, abs(D - L3) + eps)
            let feasibleHi = min(l12Max, D + L3 - eps)
            let L12: Float
            if feasibleLo <= feasibleHi {
                L12 = max(feasibleLo, min(feasibleHi, rawL12))
            } else {
                L12 = 0.5 * (feasibleLo + feasibleHi)
            }

            let a1 = (L12 * L12 - L3 * L3 + D * D) / (2.0 * D)
            let h1 = sqrt(max(0.0, L12 * L12 - a1 * a1))
            j2 = j0 + eHat * a1 + fwdPerp * (bind.lowerBendDir * h1)

            // Stage-2 Two-Bone IK on `(J0, J2)` with exact upper bone `L1` and middle bone `L2`
            // to find exact `J1` (Stifle/Knee bending FORWARD!).
            let uVec = j2 - j0
            let uD = max(0.01, simd_length(uVec))
            let uHat = uVec / uD
            let upperFwdPerp = simd_normalize(simd_cross(planeLat, uHat))

            let a2 = (L1 * L1 - L2 * L2 + uD * uD) / (2.0 * uD)
            let h2 = sqrt(max(0.0, L1 * L1 - a2 * a2))
            j1 = j0 + uHat * a2 + upperFwdPerp * (bind.upperBendDir * h2)
        }

        return SolvedLimbJoints(j0: j0, j1: j1, j2: j2, j3: j3, j4: j4)
    }

    // MARK: - Complete 25-Bone Biomechanical Rig Evaluation

    /// Solves the complete 25-bone GPU skinning matrix array for one land animal instance at the given frame.
    /// Returns exactly 25 `simd_float4x4` skinning matrices (`M_posed * inverse(M_bind)`) in animal-local space.
    public static func solveRig(
        species: WildlifeSpecies,
        input: LandAnimalPoseInput,
        into outMatrices: inout [simd_float4x4]
    ) {
        if outMatrices.count != boneCount {
            outMatrices = [simd_float4x4](repeating: matrix_identity_float4x4, count: boneCount)
        }
        guard let def = skeletonDef(for: species) else { return }

        let t = Float(input.worldTime)
        let seed = input.animSeed
        let gait = clamp01(input.gaitBlend)
        let run = clamp01(input.runBlend)
        let alert = clamp01(input.alertLevel)
        let wade = clamp01(input.wadeDepthNorm)
        let turnBias = max(-1.0, min(1.0, input.turnBias))
        let phase = input.stridePhase
        let twoPi: Float = .pi * 2.0
        let twoPiD: Double = .pi * 2.0

        // Precision-preserving continuous wave evaluator (no hourly modulo pop!)
        func sinWave(radPerSec: Double, phaseOffset: Float) -> Float {
            let ang = (input.worldTime * radPerSec + Double(phaseOffset)).truncatingRemainder(dividingBy: twoPiD)
            return Float(sin(ang))
        }

        // Exact local ground plane equation in gravity-aligned animal-local space:
        // y_ground(x, z) = -z * slopeFwd + x * slopeRight
        let slopeFwd = tan(max(-0.55, min(0.55, input.terrainPitch)))
        let slopeRight = tan(max(-0.52, min(0.52, input.terrainCrossSlope)))
        let groundNormal = simd_normalize(SIMD3<Float>(-slopeRight, 1.0, slopeFwd))

        func groundY(x: Float, z: Float) -> Float {
            -z * slopeFwd + x * slopeRight
        }

        // 1. Live duty factor & stride amplitude (exact match to CPU phase integration -> ZERO foot slip!)
        let liveDuty = mix(input.walkDuty, input.runDuty, run)
        let liveSwingAmp = max(0.04, input.swingAmp) * (1.0 + input.runStrideBoost * run)

        // 2. Compute species-authentic limb phase offsets with monotonic, zero-moonwalk gait transitions!
        //    Recall: foot lands at t_land = fract(1 - legOffFrac) as stridePhase advances.
        let (offLF, offRF, offLR, offRR) = gaitPhaseOffsets(model: def.gaitModel, runBlend: run)

        // 3. Standing idle life: deep breathing, slow contrapposto weight shifting, fixation-saccade scanning & grazing bouts!
        let idleWeight = (1.0 - gait)
        let calmIdle = idleWeight * (1.0 - alert)
        let breathWave = sinWave(radPerSec: Double(def.breathFreqHz) * twoPiD, phaseOffset: seed * 1.37)
        let weightShift = sinWave(radPerSec: 0.42, phaseOffset: seed * 2.13) * idleWeight * (def.isBiped ? 0.008 : (def.forelimb.root.x * 0.045))

        // Discrete fixation-hold-saccade yaw scan (real animals fixate, snap, fixate — never continuous metronome sine!)
        let saccadeFreq: Float = def.isBiped ? 0.55 : (def.gaitModel == .elephantGiraffe ? 0.14 : 0.24)
        let saccadeYaw = evalFixationSaccade(t: t, freqHz: saccadeFreq, seed: seed) * def.scanYawAmp * (1.0 - alert * 0.85) * mix(1.0, 0.30, gait)

        // Natural grazing / browsing cycle (smoothly dips down to graze/peck with micro-nibbles, then rises to scan!)
        let grazeWave = evalGrazingBout(t: t, seed: seed, isBird: def.isBiped, isGiant: def.gaitModel == .elephantGiraffe) * calmIdle

        // 4. Torso / Spine Dynamics (Pelvis -> Lumbar -> Thorax)
        //    - Walk: gentle inverted-pendulum heave + lateral CoM sway + horizontal S-wave counter-yaw + shoulder roll
        //    - Run/Gallop: aerial bounce + dramatic sagittal lumbar flexion/extension (cervids & bears!)
        //    - Slopes: gravity-aligned legs with partial trunk pitch & cross-slope roll!
        let walkHeave = (cos(phase * 2.0) * 0.55 - 0.35) * def.walkHeaveAmp * gait * (1.0 - run)
        let gallopBounce: Float
        if def.gaitModel == .elephantGiraffe {
            // Elephants/sauropods NEVER leave the ground — deeper compliant amble pendulum!
            gallopBounce = (cos(phase * 2.0) * 0.65 - 0.55) * def.runBounceAmp * gait * run
        } else if def.gaitModel == .galliformBiped {
            gallopBounce = (sin(phase * 2.0) * 0.50 - 0.25) * def.runBounceAmp * gait * run
        } else {
            // Bounded aerial suspension peaks between LF push-off (t=0.08) and RH strike (t=0.68) -> peak around phase ~ 0.38*2pi
            gallopBounce = (sin(phase - 0.65) * 0.55 + 0.32) * def.runBounceAmp * gait * run * (1.0 - 0.72 * wade)
        }
        let breathHeave = breathWave * def.breathAmp * (0.45 + 0.55 * idleWeight)

        // Real animals lower their CoM slightly on side-slopes & steep grades so downhill legs stay comfortably
        // within full extension while uphill legs bend naturally — eliminating hovering downhill feet!
        let maxHalfStanceX = max(def.forelimb.root.x, def.hindlimb.root.x)
        let halfWheelbase = max(abs(def.forelimb.root.z), abs(def.hindlimb.root.z))
        let sideSlopeDrop = abs(slopeRight) * maxHalfStanceX * max(0.25, 1.0 - def.trunkRollFollow) * 0.85
        let foreSlopeDrop = abs(slopeFwd) * halfWheelbase * max(0.10, 1.0 - def.trunkPitchFollow) * 0.85
        let refLimbH = max(0.28, min(def.forelimb.root.y, def.hindlimb.root.y))
        let strideAngleDrop = min(refLimbH * 0.08, (liveSwingAmp * liveSwingAmp) / (2.4 * refLimbH)) * gait * (1.0 - 0.7 * run)
        // Extra convex-crest drop when exact 4-foot terrain heights dip below the center tangent plane!
        var crestDrop: Float = 0.0
        if let ov = input.footGroundYOverrides {
            let avgFootY = def.isBiped ? (0.5 * (ov.x + ov.y)) : (0.25 * (ov.x + ov.y + ov.z + ov.w))
            if avgFootY < 0.0 {
                crestDrop = min(refLimbH * 0.22, -avgFootY)
            }
        }
        let totalHeave = walkHeave + gallopBounce + breathHeave - sideSlopeDrop - foreSlopeDrop - strideAngleDrop - crestDrop

        // Lateral CoM sway over supporting stance legs
        let swayPhase = (def.gaitModel == .ursidPlantigrade) ? (phase - 0.35) : (phase - 0.65)
        let bodySwayX = sin(swayPhase) * def.walkSwayX * gait * (1.0 - 0.55 * run) + weightShift

        // Spine terrain slope conformance (partial pitch + partial roll, while legs remain vertical against gravity!)
        // When walking downhill into water, partially level the trunk so long-headed quadrupeds (Triceratops, Bear)
        // keep their muzzle comfortably above the waterline instead of pitching nose-first into the river.
        let wadePrompt = smoothstep01(0.02, 0.25, wade)
        let effectiveTerrainPitch: Float = (input.terrainPitch < 0.0 && wadePrompt > 0.0 && def.gaitModel != .elephantGiraffe && !def.isBiped)
            ? input.terrainPitch * mix(1.0, 0.52, wadePrompt)
            : input.terrainPitch
        let trunkBasePitch = effectiveTerrainPitch * def.trunkPitchFollow
        let trunkBaseRoll = -input.terrainCrossSlope * def.trunkRollFollow // negative rollRight lifts +X when terrain rises right

        // Dynamic gait pitching & lumbar spinal pumping:
        // During gallop: lumbar arches (pelvis pitches down/forward, thorax pitches up) while hind legs gather under belly,
        // then extends flat/long during suspension!
        let gallopCycle = sin(phase - 0.35)
        let spinalFlex = gallopCycle * def.spineRunFlex * gait * run
        let birdRunLean: Float = def.isBiped ? (-0.28 * run * gait) : 0.0
        let walkSpineYaw = sin(phase) * def.spineWalkYaw * gait * (1.0 - 0.65 * run)
        let walkSpineRoll = cos(phase) * def.spineWalkRoll * gait * (1.0 - 0.40 * run)
        let turnSpineYaw = turnBias * (def.isBiped ? 0.14 : 0.20) * (0.35 + 0.65 * gait)

        // Center of trunk motion around lumbar pivot (keeps mid-body anchored over terrain height = 0 at center!)
        let lumbarBase = def.lumbarPos
        let lumbarCenter = SIMD3<Float>(
            lumbarBase.x + bodySwayX,
            lumbarBase.y + totalHeave + groundY(x: 0, z: lumbarBase.z) * 0.25,
            lumbarBase.z
        )

        // Pelvis orientation & position (rear spine module)
        let pelvisPitch = trunkBasePitch + birdRunLean - spinalFlex * 0.85
        let pelvisYaw   = -turnSpineYaw * 0.55 - walkSpineYaw
        let pelvisRoll  = trunkBaseRoll - walkSpineRoll * 0.65 + weightShift * 0.35

        // Lumbar orientation (mid spine module)
        let lumbarPitch = trunkBasePitch + birdRunLean + spinalFlex * 0.15
        let lumbarYaw: Float = 0.0
        let lumbarRoll  = trunkBaseRoll + walkSpineRoll * 0.25

        // Thorax / Shoulder girdle orientation (front spine module — counter-yaws against pelvis in walk!)
        let thoraxPitch = trunkBasePitch + birdRunLean + spinalFlex * 0.95 + breathWave * 0.012
        let thoraxYaw   = turnSpineYaw * 0.65 + walkSpineYaw
        let thoraxRoll  = trunkBaseRoll + walkSpineRoll * 1.15 - weightShift * 0.25

        let rotLumbar = makeEuler(pitch: lumbarPitch, yawRight: lumbarYaw, rollRight: lumbarRoll)
        let rotPelvis = makeEuler(pitch: pelvisPitch, yawRight: pelvisYaw, rollRight: pelvisRoll)
        let rotThorax = makeEuler(pitch: thoraxPitch, yawRight: thoraxYaw, rollRight: thoraxRoll)

        // Place pelvis & thorax smoothly from lumbar along curved spine (preserves exact spine segment lengths!)
        let pelvisOffsetBind = def.pelvisPos - def.lumbarPos
        let thoraxOffsetBind = def.thoraxPos - def.lumbarPos
        let pelvisCenter = lumbarCenter + mul3(rotLumbar, pelvisOffsetBind * 0.5) + mul3(rotPelvis, pelvisOffsetBind * 0.5)
        let thoraxCenter = lumbarCenter + mul3(rotLumbar, thoraxOffsetBind * 0.5) + mul3(rotThorax, thoraxOffsetBind * 0.5)

        // Compute exact bone skinning matrices for axial spine (0, 1, 2)
        outMatrices[LandAnimalBone.pelvis.rawValue] = makeSkinFromRigid(bindOrigin: def.pelvisPos, posedOrigin: pelvisCenter, posedRot: rotPelvis)
        outMatrices[LandAnimalBone.lumbar.rawValue] = makeSkinFromRigid(bindOrigin: def.lumbarPos, posedOrigin: lumbarCenter, posedRot: rotLumbar)
        // Subtle ribcage breath expansion encoded cleanly on thorax (lateral X and dorsal Y axes)
        let breathScaleXY: Float = 1.0 + breathWave * (def.isBiped ? 0.012 : 0.018) * (0.5 + 0.5 * idleWeight)
        let thoraxRotScaled = simd_float3x3(
            rotThorax.columns.0 * breathScaleXY,
            rotThorax.columns.1 * (1.0 + (breathScaleXY - 1.0) * 0.45),
            rotThorax.columns.2
        )
        outMatrices[LandAnimalBone.thorax.rawValue] = makeSkinFromRigid(bindOrigin: def.thoraxPos, posedOrigin: thoraxCenter, posedRot: thoraxRotScaled)

        // 5. Multi-Segment Articulated Neck + 100% RIGID Skull (`neck0 -> neck1 -> head`)
        //    - Vestibulocollic reflex: head counter-pitches/counter-rolls to stay horizon-leveled on hills!
        //    - Curvature-leading turn bend + curious cyclist look distributed gracefully across neck0 (35%), neck1 (38%), head (27%)!
        //    - Walking Grouse: true two-phase Hold-and-Thrust optokinetic avian head-bobbing driven by lower cervical neck0!
        let neckBasePosed = thoraxCenter + mul3(rotThorax, def.neck0Pos - def.thoraxPos)

        let totalLookYaw = input.lookYaw + saccadeYaw + turnBias * (def.gaitModel == .elephantGiraffe ? 0.34 : 0.24) * gait
        let grazeNibble = (grazeWave > 0.25) ? (sinWave(radPerSec: def.isBiped ? 11.5 : 4.2, phaseOffset: seed) * (def.isBiped ? 0.14 : 0.06) * smoothstep01(0.25, 0.70, grazeWave)) : 0.0
        // Smoothly cross-fade walk 2x neck nod -> cervid gallop 1x neck nod (zero discontinuity during acceleration!)
        let gallopNodBlend: Float = (def.gaitModel == .cervid) ? smoothstep01(0.25, 0.65, run) : 0.0
        let strideNeckWave = mix(sin(phase * 2.0 - 0.7), sin(phase - 0.7), gallopNodBlend)
        let strideNeckNod = strideNeckWave * def.neckSwingCounterPitch * gait * (1.0 + 0.8 * run)
        let alertPitch = def.alertNeckLift * alert * (1.0 - run * 0.6)
        // Elevate neck/head promptly while wading (plus downhill-pitch compensation) so snout and eyes stay dry above the waterline
        let downhillComp: Float = (def.gaitModel == .elephantGiraffe || def.isBiped)
            ? 0.0
            : max(0.0, -thoraxPitch) * 0.72 * wadePrompt
        let wadeNeckLift: Float = (def.gaitModel == .elephantGiraffe ? (0.04 * wade) : (def.isBiped ? 0.0 : (0.14 * wadePrompt + 0.16 * wade))) + downhillComp
        let runNeckExtend: Float = (def.gaitModel == .rhinoceros ? -0.14 : (def.gaitModel == .elephantGiraffe ? -0.10 : -0.12)) * run * gait * (1.0 - 0.75 * wadePrompt)

        // Avian optokinetic Hold-and-Thrust head-bobbing on Walking Grouse!
        var avianBobZ: Float = 0.0
        var avianBobY: Float = 0.0
        if def.gaitModel == .galliformBiped {
            let bobStrength = gait * (1.0 - run * 0.88) // Suppresses into steady forward head during fast scurry!
            let bob = evalAvianHeadBob(stridePhase: phase)
            avianBobZ = bob.zNorm * (liveSwingAmp * 0.72) * bobStrength
            avianBobY = bob.yNorm * 0.022 * bobStrength
        }

        // Distribute yaw & pitch gracefully across neck0, neck1, and rigid head!
        var neck0Pitch = thoraxPitch * 0.45 + def.grazeNeckPitch * grazeWave * 0.65 + (alertPitch + wadeNeckLift) * 0.60 + strideNeckNod + runNeckExtend - avianBobZ * 2.2
        let neck0Yaw   = thoraxYaw * 0.55 + totalLookYaw * 0.34
        let neck0Roll  = thoraxRoll * 0.45

        var neck1Pitch = thoraxPitch * 0.20 + def.grazeNeckPitch * grazeWave * 0.35 + (alertPitch + wadeNeckLift) * 0.50 + input.headPitch * 0.30 + strideNeckNod * 0.5 + runNeckExtend * 0.5 + avianBobZ * 1.4
        let neck1Yaw   = neck0Yaw + totalLookYaw * 0.36
        let neck1Roll  = thoraxRoll * 0.18 + totalLookYaw * 0.04

        // Rigid skull orientation: horizon-leveled (cancels slope roll & excess trunk pitch!) + crisp head gaze + slight curious head tilt!
        let curiousTilt = sin(input.lookYaw) * 0.08 * alert * (1.0 - run)
        var headPitch = def.grazeHeadPitch * grazeWave + grazeNibble + input.headPitch * 0.70 + wadeNeckLift * 0.55 + (def.isBiped ? (0.04 * run) : 0.0)
        let headYaw   = neck1Yaw + totalLookYaw * 0.30
        let headRoll  = curiousTilt

        var rotNeck0 = makeEuler(pitch: neck0Pitch, yawRight: neck0Yaw, rollRight: neck0Roll)
        var rotNeck1 = makeEuler(pitch: neck1Pitch, yawRight: neck1Yaw, rollRight: neck1Roll)
        var rotHead  = makeEuler(pitch: headPitch,  yawRight: headYaw,  rollRight: headRoll)

        var neck1Posed = neckBasePosed + mul3(rotNeck0, def.neck1Pos - def.neck0Pos) + SIMD3<Float>(0, avianBobY * 0.5, avianBobZ * 0.45)
        var headPosed  = neck1Posed + mul3(rotNeck1, def.headPos - def.neck1Pos) + SIMD3<Float>(0, avianBobY * 0.5, avianBobZ * 0.55)

        // Closed-loop snout waterline clearance: when live water at the projected snout sits above the posed snout
        // (e.g. pitching downhill into a river before body depth rises), lift neck & head cleanly above the surface.
        if let minSnoutY = input.minSnoutLocalY, !def.isBiped {
            let snoutOffFromHead = def.snoutPos - def.headPos
            let posedSnoutY = (headPosed + mul3(rotHead, snoutOffFromHead)).y
            if posedSnoutY < minSnoutY {
                let deficit = minSnoutY - posedSnoutY
                let leverArm = max(0.35, hypot(def.snoutPos.z - def.neck0Pos.z, def.snoutPos.y - def.neck0Pos.y))
                let extraRad = min(0.72, asin(min(0.92, deficit / leverArm)) * 1.15)
                neck0Pitch += extraRad * 0.45
                neck1Pitch += extraRad * 0.65
                headPitch  += extraRad * 0.90
                rotNeck0 = makeEuler(pitch: neck0Pitch, yawRight: neck0Yaw, rollRight: neck0Roll)
                rotNeck1 = makeEuler(pitch: neck1Pitch, yawRight: neck1Yaw, rollRight: neck1Roll)
                rotHead  = makeEuler(pitch: headPitch,  yawRight: headYaw,  rollRight: headRoll)
                neck1Posed = neckBasePosed + mul3(rotNeck0, def.neck1Pos - def.neck0Pos) + SIMD3<Float>(0, avianBobY * 0.5, avianBobZ * 0.45)
                headPosed  = neck1Posed + mul3(rotNeck1, def.headPos - def.neck1Pos) + SIMD3<Float>(0, avianBobY * 0.5, avianBobZ * 0.55)
            }
        }

        outMatrices[LandAnimalBone.neck0.rawValue] = makeSkinFromRigid(bindOrigin: def.neck0Pos, posedOrigin: neckBasePosed, posedRot: rotNeck0)
        outMatrices[LandAnimalBone.neck1.rawValue] = makeSkinFromRigid(bindOrigin: def.neck1Pos, posedOrigin: neck1Posed, posedRot: rotNeck1)
        outMatrices[LandAnimalBone.head.rawValue]  = makeSkinFromRigid(bindOrigin: def.headPos,  posedOrigin: headPosed,  posedRot: rotHead)

        // 6. Traveling-Wave Counterbalance Tail (`tail0 -> tail1 -> tail2`)
        let tailRootPosed = pelvisCenter + mul3(rotPelvis, def.tail0Pos - def.pelvisPos)
        let idleTailFreq: Double = def.gaitModel == .elephantGiraffe ? 0.55 : 1.35
        let tailPitchLift = def.tailRunLift * max(alert * 0.55, run)
        let tailWaveFreq = phase
        let tailBaseYaw = pelvisYaw - turnBias * 0.22 * gait

        let tYaw0 = tailBaseYaw + (sin(tailWaveFreq - 0.4) * def.tailWaveAmp * gait + sinWave(radPerSec: idleTailFreq, phaseOffset: seed) * def.tailWaveAmp * 0.45 * idleWeight) * 0.55
        let tYaw1 = tYaw0 + (sin(tailWaveFreq - 1.3) * def.tailWaveAmp * gait + sinWave(radPerSec: idleTailFreq, phaseOffset: seed - 0.9) * def.tailWaveAmp * 0.55 * idleWeight) * 0.85 - turnBias * 0.16 * gait
        let tYaw2 = tYaw1 + (sin(tailWaveFreq - 2.3) * def.tailWaveAmp * gait + sinWave(radPerSec: idleTailFreq, phaseOffset: seed - 1.8) * def.tailWaveAmp * 0.65 * idleWeight) * 1.15 - turnBias * 0.18 * gait

        let tPitch0 = pelvisPitch * 0.70 + tailPitchLift * 0.55 + sinWave(radPerSec: 0.9, phaseOffset: seed) * 0.04
        let tPitch1 = tPitch0 + tailPitchLift * 0.30 + sin(phase * 2.0 - 1.0) * 0.04 * gait
        let tPitch2 = tPitch1 + tailPitchLift * 0.15 + sin(phase * 2.0 - 2.0) * 0.06 * gait

        let rotTail0 = makeEuler(pitch: tPitch0, yawRight: tYaw0, rollRight: pelvisRoll * 0.5)
        let rotTail1 = makeEuler(pitch: tPitch1, yawRight: tYaw1, rollRight: pelvisRoll * 0.25)
        let rotTail2 = makeEuler(pitch: tPitch2, yawRight: tYaw2, rollRight: 0.0)

        let tail1Posed = tailRootPosed + mul3(rotTail0, def.tail1Pos - def.tail0Pos)
        let tail2Posed = tail1Posed + mul3(rotTail1, def.tail2Pos - def.tail1Pos)

        outMatrices[LandAnimalBone.tail0.rawValue] = makeSkinFromRigid(bindOrigin: def.tail0Pos, posedOrigin: tailRootPosed, posedRot: rotTail0)
        outMatrices[LandAnimalBone.tail1.rawValue] = makeSkinFromRigid(bindOrigin: def.tail1Pos, posedOrigin: tail1Posed,    posedRot: rotTail1)
        outMatrices[LandAnimalBone.tail2.rawValue] = makeSkinFromRigid(bindOrigin: def.tail2Pos, posedOrigin: tail2Posed,    posedRot: rotTail2)

        // 7. Articulated 3-Bone + Foot Limbs with Exact Ground-Plane Conformance & Natural Staggered Resting Stance!
        func solveAndWriteLimb(
            bind: LimbBindDef,
            sideSign: Float,
            parentBindOrigin: SIMD3<Float>,
            parentPosedOrigin: SIMD3<Float>,
            parentPosedRot: simd_float3x3,
            legOffFrac: Float,
            staggerSign: Float,
            firstBoneIndex: Int,
            footGroundYOverride: Float?
        ) {
            let rootBind = SIMD3<Float>(bind.root.x * sideSign, bind.root.y, bind.root.z)
            let mid1Bind = SIMD3<Float>(bind.mid1.x * sideSign, bind.mid1.y, bind.mid1.z)
            let mid2Bind = SIMD3<Float>(bind.mid2.x * sideSign, bind.mid2.y, bind.mid2.z)
            let ankleBind = SIMD3<Float>(bind.ankle.x * sideSign, bind.ankle.y, bind.ankle.z)
            let footBind = SIMD3<Float>(bind.foot.x * sideSign, bind.foot.y, bind.foot.z)

            // Attach shoulder/hip cleanly to live animated thorax/pelvis!
            let rootPosed = parentPosedOrigin + mul3(parentPosedRot, rootBind - parentBindOrigin)

            // Evaluate zero-slip duty-factored step cycle
            let step = evalStepCycle(phaseRad: phase + legOffFrac * twoPi, duty: liveDuty)
            let stanceWeight = (1.0 - gait) + gait * step.stanceWeight

            // Blend seamlessly between natural staggered contrapposto resting foot placement (gait == 0)
            // and exact zero-slip ground-locked stride excursion (gait == 1)!
            let restZ = footBind.z + bind.restStaggerZ * staggerSign
            let strideZ = footBind.z + step.zNorm * liveSwingAmp
            let targetFootZ = mix(restZ, strideZ, gait)

            // Subtle dynamic lateral foot placement (wider when turning/running for stability; slight inward placement on narrow walk)
            let targetFootX = footBind.x + turnBias * 0.04 * abs(footBind.x) * gait

            // Exact terrain height under THIS individual foot (uses exact 3D sampled height on convex crests / hollows!)
            let planeGroundY = groundY(x: targetFootX, z: targetFootZ)
            let exactGroundY: Float
            if let ovY = footGroundYOverride {
                // Keep exact sampled terrain height at rest foot + local slope delta along stride excursion
                exactGroundY = ovY - (targetFootZ - footBind.z) * slopeFwd
            } else {
                exactGroundY = planeGroundY
            }
            let rawLiftH = mix(bind.walkLiftHeight, bind.runLiftHeight, run) * (1.0 + 0.55 * wade)
            let liftH: Float
            if bind.upperBendDir < 0 && bind.lowerBendDir > 0 {
                // Cap upward forelimb swing lift against available shoulder-to-ground clearance so extreme
                // gallop/wading lifts never fold upper arm and forearm through each other while keeping the
                // swinging foot strictly above the terrain surface on all slopes.
                let lTotEst = simd_length(mid1Bind - rootBind) + simd_length(mid2Bind - mid1Bind) + simd_length(ankleBind - mid2Bind)
                let l4Est = simd_length(footBind - ankleBind)
                let heavyBlend = clamp01((abs(bind.abductionRad) - 0.04) / 0.08)
                let minChord = lTotEst * mix(0.64, 0.68, heavyBlend)
                let dx = targetFootX - rootPosed.x
                let dz = targetFootZ - rootPosed.z
                let minVert = sqrt(max(0.0, minChord * minChord - dx * dx - dz * dz))
                let maxLiftAboveGround = max(0.04 * lTotEst, (rootPosed.y - exactGroundY) - (minVert + l4Est * 0.85))
                liftH = min(rawLiftH, maxLiftAboveGround)
            } else {
                liftH = rawLiftH
            }
            let targetFootY = exactGroundY + step.yLift * liftH * gait

            // Foot / pastern pitch: heel-strike (+), flat stance (0), toe-off (-), mid-swing hoof/toe tuck (-)
            let footPitch = step.footPitch * bind.footRollRad * gait - step.yLift * bind.swingFootDroopRad * gait

            let solved = solveThreeBoneLimb(
                bind: bind,
                sideSign: sideSign,
                rootWorld: rootPosed,
                footWorld: SIMD3<Float>(targetFootX, targetFootY, targetFootZ),
                footPitchRad: footPitch,
                groundNormal: groundNormal,
                stanceWeight: stanceWeight,
                swingLiftFrac: step.yLift * gait
            )

            // Build exact orthonormal skinning matrices for all 4 limb bones (`upper`, `lower`, `cannon`, `foot`)
            let refLat = SIMD3<Float>(1, 0, 0)
            outMatrices[firstBoneIndex + 0] = makeSegmentSkin(bindA: rootBind, bindB: mid1Bind, posedA: solved.j0, posedB: solved.j1, refLat: refLat)
            outMatrices[firstBoneIndex + 1] = makeSegmentSkin(bindA: mid1Bind, bindB: mid2Bind, posedA: solved.j1, posedB: solved.j2, refLat: refLat)
            outMatrices[firstBoneIndex + 2] = makeSegmentSkin(bindA: mid2Bind, bindB: ankleBind, posedA: solved.j2, posedB: solved.j3, refLat: refLat)

            // Footpad / Hoof bone: anchored directly to `solved.j3` (exact zero-seam match with cannon bone!)
            // and aligned along the exact solved pastern segment `j3 -> j4` + ground normal!
            outMatrices[firstBoneIndex + 3] = makeSegmentSkin(bindA: ankleBind, bindB: footBind, posedA: solved.j3, posedB: solved.j4, refLat: SIMD3<Float>(cos(turnBias * 0.06 * gait), -groundNormal.x * stanceWeight, sin(turnBias * 0.06 * gait)))
        }

        let ov = input.footGroundYOverrides
        if def.isBiped {
            // Walking Grouse: Left/Right articulated avian legs on forelimb bone slots (9..16)
            solveAndWriteLimb(
                bind: def.forelimb, sideSign: -1.0,
                parentBindOrigin: def.pelvisPos, parentPosedOrigin: pelvisCenter, parentPosedRot: rotPelvis,
                legOffFrac: offLF, staggerSign: -0.65,
                firstBoneIndex: LandAnimalBone.lfUpper.rawValue,
                footGroundYOverride: ov?.x
            )
            solveAndWriteLimb(
                bind: def.forelimb, sideSign: 1.0,
                parentBindOrigin: def.pelvisPos, parentPosedOrigin: pelvisCenter, parentPosedRot: rotPelvis,
                legOffFrac: offRF, staggerSign: 0.65,
                firstBoneIndex: LandAnimalBone.rfUpper.rawValue,
                footGroundYOverride: ov?.y
            )

            // Folded flank wings on hindlimb bone slots (17..24): sleekly tucked when walking, fluttered out for balance when fleeing!
            let wingSpread = run * gait * 0.55
            let wingFlutter = sinWave(radPerSec: 22.0, phaseOffset: seed) * 0.28 * run * gait
            for (sideSign, startIdx) in [(Float(-1.0), LandAnimalBone.lrUpper.rawValue), (Float(1.0), LandAnimalBone.rrUpper.rawValue)] {
                let wRootBind = SIMD3<Float>(def.hindlimb.root.x * sideSign, def.hindlimb.root.y, def.hindlimb.root.z)
                let wRootPosed = thoraxCenter + mul3(rotThorax, wRootBind - def.thoraxPos)
                let wRot = rotThorax * makeEuler(
                    pitch: -0.12 * wingSpread,
                    yawRight: -sideSign * wingSpread * 0.45,
                    rollRight: -sideSign * (wingSpread * 0.85 + wingFlutter)
                )
                let wMat = makeSkinFromRigid(bindOrigin: wRootBind, posedOrigin: wRootPosed, posedRot: wRot)
                for k in 0..<4 {
                    outMatrices[startIdx + k] = wMat
                }
            }
        } else {
            // Quadrupeds: LF (9..12), RF (13..16), LR (17..20), RR (21..24)
            // Natural asymmetric resting stagger: LF slightly forward (-0.75), RF slightly back (+0.65),
            // LR slightly back (+0.70), RR slightly forward (-0.60) -> unmistakable organic contrapposto!
            let sideFlip: Float = (sin(seed * 7.3) >= 0) ? 1.0 : -1.0
            solveAndWriteLimb(
                bind: def.forelimb, sideSign: -1.0,
                parentBindOrigin: def.thoraxPos, parentPosedOrigin: thoraxCenter, parentPosedRot: rotThorax,
                legOffFrac: offLF, staggerSign: -0.75 * sideFlip,
                firstBoneIndex: LandAnimalBone.lfUpper.rawValue,
                footGroundYOverride: ov?.x
            )
            solveAndWriteLimb(
                bind: def.forelimb, sideSign: 1.0,
                parentBindOrigin: def.thoraxPos, parentPosedOrigin: thoraxCenter, parentPosedRot: rotThorax,
                legOffFrac: offRF, staggerSign: 0.65 * sideFlip,
                firstBoneIndex: LandAnimalBone.rfUpper.rawValue,
                footGroundYOverride: ov?.y
            )
            solveAndWriteLimb(
                bind: def.hindlimb, sideSign: -1.0,
                parentBindOrigin: def.pelvisPos, parentPosedOrigin: pelvisCenter, parentPosedRot: rotPelvis,
                legOffFrac: offLR, staggerSign: 0.70 * sideFlip,
                firstBoneIndex: LandAnimalBone.lrUpper.rawValue,
                footGroundYOverride: ov?.z
            )
            solveAndWriteLimb(
                bind: def.hindlimb, sideSign: 1.0,
                parentBindOrigin: def.pelvisPos, parentPosedOrigin: pelvisCenter, parentPosedRot: rotPelvis,
                legOffFrac: offRR, staggerSign: -0.60 * sideFlip,
                firstBoneIndex: LandAnimalBone.rrUpper.rawValue,
                footGroundYOverride: ov?.w
            )
        }
    }

    // MARK: - Species-Authentic Gait Phase & Kinematics Helpers

    /// Returns `(offLF, offRF, offLR, offRR)` in `[0, 1)` such that a leg lands at `t_land = fract(1 - off)`.
    /// Uses species-authentic phase progressions from walk (`runBlend = 0`) to fast amble / trot / canter / gallop (`runBlend = 1`):
    /// - Elephant/Sauropod: constant 4-beat lateral-sequence amble
    /// - Cervid: strictly monotonic walk -> canter -> transverse gallop (`|delta| <= 0.19` cycles)
    /// - Rhinoceros: walk -> diagonal trot -> heavy canter
    /// - Ursid: pace-biased lateral amble -> lumbering gallop
    public static func gaitPhaseOffsets(model: LandAnimalGaitModel, runBlend r: Float) -> (lf: Float, rf: Float, lr: Float, rr: Float) {
        let rb = clamp01(r)
        switch model {
        case .elephantGiraffe:
            // Strict African elephant / sauropod 4-beat lateral-sequence walk & fast amble:
            // LH (t=0.00) -> LF (t=0.24) -> RH (t=0.50) -> RF (t=0.74)
            return (lf: 0.76, rf: 0.26, lr: 0.00, rr: 0.50)

        case .rhinoceros:
            // Rhinoceros / Triceratops:
            // Walk (0.0): lateral sequence LH(0.00) -> LF(0.25) -> RH(0.50) -> RF(0.75)
            // Trot (0.5): diagonal pairs [LH+RF](0.875), [RH+LF](0.375)
            // Heavy Canter (1.0): RH(0.62) -> LH(0.82) -> RF(0.92) -> LF(0.10)
            if rb <= 0.5 {
                let u = smoothstep01(0.0, 0.5, rb)
                let tLH = mix(0.00, -0.125, u)
                let tRF = mix(0.75,  0.875, u)
                let tRH = mix(0.50,  0.375, u)
                let tLF = mix(0.25,  0.375, u)
                return (lf: wrap01(1.0 - tLF), rf: wrap01(1.0 - tRF), lr: wrap01(1.0 - tLH), rr: wrap01(1.0 - tRH))
            } else {
                let u = smoothstep01(0.5, 1.0, rb)
                let tLH = mix(-0.125, -0.18, u) // 0.875 -> 0.82
                let tRF = mix( 0.875,  0.92, u)
                let tRH = mix( 0.375,  0.62, u)
                let tLF = mix( 0.375,  0.10, u)
                return (lf: wrap01(1.0 - tLF), rf: wrap01(1.0 - tRF), lr: wrap01(1.0 - tLH), rr: wrap01(1.0 - tRH))
            }

        case .cervid:
            // Red Deer / Alpine Ibex:
            // Single silky monotonic transition:
            // Walk (0.0): LH(0.00) -> LF(0.25) -> RH(0.50) -> RF(0.75)
            // Canter (0.5): RH(0.59) -> [RF(0.845)+LH(0.91)] -> LF(0.165)
            // Transverse Gallop (1.0): RH(0.68) -> LH(0.82) -> RF(0.94) -> LF(0.08) -> Gathered Suspension!
            // Max phase shift of ANY leg is <= 0.19 cycles!
            let u = smoothstep01(0.0, 1.0, rb)
            let tLH = mix(0.00, -0.18, u) // lands 0.00 -> 0.82
            let tLF = mix(0.25,  0.08, u) // lands 0.25 -> 0.08
            let tRH = mix(0.50,  0.68, u) // lands 0.50 -> 0.68
            let tRF = mix(0.75,  0.94, u) // lands 0.75 -> 0.94
            return (lf: wrap01(1.0 - tLF), rf: wrap01(1.0 - tRF), lr: wrap01(1.0 - tLH), rr: wrap01(1.0 - tRH))

        case .ursidPlantigrade:
            // Brown Bear:
            // Walk (0.0): pace-biased rolling lateral amble: LH(0.00) -> LF(0.18) -> RH(0.50) -> RF(0.68)
            // Lumbering Gallop (1.0): RH(0.66) -> LH(0.82) -> RF(0.93) -> LF(0.07)
            let u = smoothstep01(0.0, 1.0, rb)
            let tLH = mix(0.00, -0.18, u)
            let tLF = mix(0.18,  0.07, u)
            let tRH = mix(0.50,  0.66, u)
            let tRF = mix(0.68,  0.93, u)
            return (lf: wrap01(1.0 - tLF), rf: wrap01(1.0 - tRF), lr: wrap01(1.0 - tLH), rr: wrap01(1.0 - tRH))

        case .galliformBiped:
            // Bipedal alternating strut / scurrying run
            return (lf: 0.00, rf: 0.50, lr: 0.00, rr: 0.50)
        }
    }

    /// Duty-factored zero-slip step cycle evaluator:
    /// - `zNorm` in `[-1, +1]`: strictly linear `-1 -> +1` during stance `[0, duty)` so planted foot speed == exact `-bodySpeed`!
    /// - `yLift` in `[0, 1]`: `0` during stance, asymmetric quick-lift smooth-plant arch during swing `[duty, 1)`.
    /// - `stanceWeight` in `[0, 1]`: `1` during stance, smooth taper to `0` in swing.
    /// - `footPitch`: heel-strike (`+`), flat mid-stance (`0`), toe-off push (`-`).
    public static func evalStepCycle(phaseRad: Float, duty: Float) -> (zNorm: Float, yLift: Float, stanceWeight: Float, footPitch: Float) {
        let invTwoPi: Float = 1.0 / (2.0 * .pi)
        let u = wrap01(phaseRad * invTwoPi)
        let d = max(0.20, min(0.88, duty))

        if u < d {
            let s = u / d // 0 = touchdown, 0.5 = mid-stance, 1.0 = lift-off
            let zNorm = -1.0 + 2.0 * s
            // Subtle heel-strike pitch-up on touchdown (0..0.15), dead flat mid-stance, smooth heel-lift push-off (0.78..1.0)
            let heelStrike = (1.0 - smoothstep01(0.0, 0.16, s)) * 0.45
            let toeOff = -smoothstep01(0.76, 1.0, s) * 0.85
            return (zNorm, 0.0, 1.0, heelStrike + toeOff)
        } else {
            let r = clamp01((u - d) / max(0.05, 1.0 - d))
            // Foot lags slightly behind advancing knee/hock at start of swing then swings cleanly forward into touchdown
            let rLag = pow(r, 1.16)
            let rSmooth = rLag * rLag * (3.0 - 2.0 * rLag)
            let zNorm = 1.0 - 2.0 * rSmooth
            // Asymmetric vertical arch: brisk lift-off (peaks around r = 0.40) for crisp ground clearance, soft cushioned landing!
            let yLift = sin(pow(r, 0.80) * .pi)
            let stanceW = 1.0 - smoothstep01(0.0, 0.16, r) * (1.0 - smoothstep01(0.86, 1.0, r))
            let swingPitch = mix(-0.85, 0.45, smoothstep01(0.35, 0.95, r))
            return (zNorm, yLift, stanceW, swingPitch)
        }
    }

    /// True two-phase optokinetic avian head-bobbing (2 cycles per full bipedal stride):
    /// - Hold phase (`u in [0, 0.62)`): head translates linearly BACKWARD in body space (`-1 -> +1`) to stay fixed in world space!
    /// - Thrust phase (`u in [0.62, 1.0)`): head snaps smoothly FORWARD (`+1 -> -1`) to next visual fixation!
    public static func evalAvianHeadBob(stridePhase: Float) -> (zNorm: Float, yNorm: Float) {
        let u = wrap01((stridePhase / .pi)) // 2 bobs per full 2*pi L+R stride
        let holdFrac: Float = 0.62
        if u < holdFrac {
            let s = u / holdFrac
            // Linear backward drift in local space (holds head stationary in world space!)
            return (zNorm: -1.0 + 2.0 * s, yNorm: -sin(s * .pi) * 0.30)
        } else {
            let r = (u - holdFrac) / (1.0 - holdFrac)
            let rSmooth = r * r * (3.0 - 2.0 * r)
            // Brisk forward thrust to next fixation point
            return (zNorm: 1.0 - 2.0 * rSmooth, yNorm: sin(r * .pi) * 0.85)
        }
    }

    /// Discrete biological fixation-hold-saccade curve (animals hold their gaze steady, snap to a new angle, hold again).
    private static func evalFixationSaccade(t: Float, freqHz: Float, seed: Float) -> Float {
        let x = t * freqHz + seed * 3.17
        let cell = floor(x)
        let frac = x - cell
        // Dwell motionless for 72% of each interval, smoothly snap over the final 28%!
        let blend = smoothstep01(0.72, 0.98, frac)
        let v0 = hashSigned(cell, seed)
        let v1 = hashSigned(cell + 1.0, seed)
        return mix(v0, v1, blend)
    }

    /// Periodic natural grazing / browsing bouts with calm vigilance pauses between bouts (0 = head up, 1 = grazing).
    private static func evalGrazingBout(t: Float, seed: Float, isBird: Bool, isGiant: Bool) -> Float {
        let cyclePeriod: Float = isBird ? 4.8 : (isGiant ? 16.0 : 12.5)
        let phase = wrap01((t + seed * 2.71) / cyclePeriod)
        if isBird {
            // Quick pecking double-dip burst
            let dip1 = smoothstep01(0.12, 0.20, phase) * (1.0 - smoothstep01(0.24, 0.34, phase))
            let dip2 = smoothstep01(0.36, 0.43, phase) * (1.0 - smoothstep01(0.47, 0.56, phase))
            return max(dip1, dip2)
        } else {
            // Smooth dip down -> sustained grazing -> smooth vigilant head-lift
            return smoothstep01(0.18, 0.34, phase) * (1.0 - smoothstep01(0.68, 0.84, phase))
        }
    }

    // MARK: - Rigid & Segment Matrix Math Helpers

    private static func makeSkinFromRigid(bindOrigin: SIMD3<Float>, posedOrigin: SIMD3<Float>, posedRot: simd_float3x3) -> simd_float4x4 {
        // p_posed = posedOrigin + posedRot * (p_bind - bindOrigin) = posedRot * p_bind + (posedOrigin - posedRot * bindOrigin)
        let t = posedOrigin - mul3(posedRot, bindOrigin)
        return simd_float4x4(
            SIMD4<Float>(posedRot.columns.0, 0),
            SIMD4<Float>(posedRot.columns.1, 0),
            SIMD4<Float>(posedRot.columns.2, 0),
            SIMD4<Float>(t, 1)
        )
    }

    private static func makeSegmentSkin(
        bindA: SIMD3<Float>,
        bindB: SIMD3<Float>,
        posedA: SIMD3<Float>,
        posedB: SIMD3<Float>,
        refLat: SIMD3<Float>
    ) -> simd_float4x4 {
        let rBind = makeOrthonormalBasis(dir: bindB - bindA, refLat: refLat)
        let rPosed = makeOrthonormalBasis(dir: posedB - posedA, refLat: refLat)
        // Exact rigid rotation taking bind basis -> posed basis: R = rPosed * transpose(rBind)
        let rot = rPosed * rBind.transpose
        return makeSkinFromRigid(bindOrigin: bindA, posedOrigin: posedA, posedRot: rot)
    }

    private static func makeOrthonormalBasis(dir: SIMD3<Float>, refLat: SIMD3<Float>) -> simd_float3x3 {
        let len = simd_length(dir)
        let zAxis = len > 1e-5 ? (dir / len) : SIMD3<Float>(0, -1, 0)
        var xProj = refLat - zAxis * simd_dot(refLat, zAxis)
        if simd_length_squared(xProj) < 1e-6 {
            let alt = SIMD3<Float>(0, 0, -1)
            xProj = alt - zAxis * simd_dot(alt, zAxis)
        }
        let xAxis = simd_normalize(xProj)
        let yAxis = simd_normalize(simd_cross(zAxis, xAxis))
        return simd_float3x3(xAxis, yAxis, zAxis)
    }

    /// Composes `YawRight * PitchUp * RollRight` matching `RideShaders.swift` sign conventions:
    /// - Positive `pitch` lifts `-Z` forward toward `+Y` up.
    /// - Positive `yawRight` turns `-Z` forward toward `+X` right.
    /// - Positive `rollRight` tilts `+Y` up toward `+X` right.
    private static func makeEuler(pitch: Float, yawRight: Float, rollRight: Float) -> simd_float3x3 {
        let cp = cos(pitch), sp = sin(pitch)
        let cy = cos(yawRight), sy = sin(yawRight)
        let cr = cos(rollRight), sr = sin(rollRight)

        let mPitch = simd_float3x3(
            SIMD3<Float>(1,  0,  0),
            SIMD3<Float>(0, cp, sp),
            SIMD3<Float>(0, -sp, cp)
        )
        let mYaw = simd_float3x3(
            SIMD3<Float>(cy, 0, sy),
            SIMD3<Float>(0,  1, 0),
            SIMD3<Float>(-sy, 0, cy)
        )
        let mRoll = simd_float3x3(
            SIMD3<Float>(cr, -sr, 0),
            SIMD3<Float>(sr,  cr, 0),
            SIMD3<Float>(0,   0,  1)
        )
        return mYaw * mPitch * mRoll
    }

    private static func rotateX(_ v: SIMD3<Float>, _ angle: Float) -> SIMD3<Float> {
        let c = cos(angle), s = sin(angle)
        return SIMD3<Float>(v.x, v.y * c - v.z * s, v.y * s + v.z * c)
    }

    private static func rotateRollRight(_ v: SIMD3<Float>, _ angle: Float) -> SIMD3<Float> {
        let c = cos(angle), s = sin(angle)
        return SIMD3<Float>(v.x * c + v.y * s, -v.x * s + v.y * c, v.z)
    }

    private static func mul3(_ m: simd_float3x3, _ v: SIMD3<Float>) -> SIMD3<Float> {
        m.columns.0 * v.x + m.columns.1 * v.y + m.columns.2 * v.z
    }

    private static func clamp01(_ x: Float) -> Float {
        max(0.0, min(1.0, x))
    }

    private static func wrap01(_ x: Float) -> Float {
        let f = x - floor(x)
        return f < 0 ? f + 1.0 : f
    }

    private static func mix(_ a: Float, _ b: Float, _ t: Float) -> Float {
        a + (b - a) * t
    }

    private static func smoothstep01(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = clamp01((x - edge0) / max(1e-5, edge1 - edge0))
        return t * t * (3.0 - 2.0 * t)
    }

    private static func hashSigned(_ n: Float, _ seed: Float) -> Float {
        let h = sin(n * 127.1 + seed * 311.7) * 43758.5453123
        let f = h - floor(h)
        // Bias slightly away from tiny center deadzone so fixations look decisive
        return (f * 2.0 - 1.0)
    }
}
