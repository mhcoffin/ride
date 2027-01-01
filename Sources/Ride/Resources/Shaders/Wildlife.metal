// MARK: - Animated Wildlife & Prehistoric Encounters Pass (GPU Instanced + Shadow Casting!)

struct WildlifeInstance {
    float4 positionAndScale; // xyz = anchor world pos, w = uniform scale
    float4 motionParams;     // x = baseYaw, y = orbitRadiusOrWalkAmp (or pitch), z = phase (or stridePhase), w = courseDistance
    float4 behaviorParams;   // x = densityThreshold (0..1), y = hueShift (-1..1), z = animSpeed (or turnBias/bankRoll), w = isPrehistoric or gaitBlend/flightBlend
    float4 poseParams;       // x = lookYaw (rad), y = alertLevel (0..1), z = runBlend (0..1), w = headPitch (rad)
};

struct WildlifeOut {
    float4 clipPos [[position]];
    float3 worldPos;
    float3 localPos;
    float3 worldNormal;
    float4 color;
    float4 extra;
    float viewDist;
    float hueShift;
    float distFade;
    float animYaw;
    float isWingSheet;
};

// Fast 3D cellular pebble/scale evaluator on a 2x2x2 jittered cell neighborhood.
// Outputs raised polygonal scale dome height, groove mask, and exact analytical 3D gradient.
void evalHideScales3D(float3 p, thread float& outScaleHeight, thread float& outGrooveMask, thread float3& outGrad) {
    float3 baseCell = floor(p - 0.5);
    float d1 = 8.0;
    float d2 = 8.0;
    float3 r1 = float3(0.0);
    float3 r2 = float3(0.0);
    for (int z = 0; z <= 1; z++) {
        for (int y = 0; y <= 1; y++) {
            for (int x = 0; x <= 1; x++) {
                float3 c = baseCell + float3(float(x), float(y), float(z));
                float3 h = float3(
                    hash13(c),
                    hash13(c + float3(17.1, 31.7, 11.3)),
                    hash13(c + float3(43.3, 13.9, 29.1))
                );
                float3 pt = c + (0.22 + 0.56 * h);
                float3 r = pt - p;
                float d = dot(r, r);
                if (d < d1) {
                    d2 = d1; r2 = r1;
                    d1 = d;  r1 = r;
                } else if (d < d2) {
                    d2 = d;  r2 = r;
                }
            }
        }
    }
    float f1 = sqrt(max(d1, 1e-6));
    float f2 = sqrt(max(d2, 1e-6));
    float edge = max(0.0, f2 - f1);

    // Raised polygonal scale plateau with sharp recessed groove between scales + convex dome crown
    float tEdge = clamp(edge / 0.22, 0.0, 1.0);
    float plateau = tEdge * tEdge * (3.0 - 2.0 * tEdge);
    float dPlateau = (6.0 * tEdge * (1.0 - tEdge)) / 0.22;

    float tDome = clamp(f1 / 0.58, 0.0, 1.0);
    float dome = 1.0 - tDome * tDome * (3.0 - 2.0 * tDome);
    float dDome = -(6.0 * tDome * (1.0 - tDome)) / 0.58;

    float3 gF1 = -r1 / f1;
    float3 gF2 = -r2 / f2;
    float3 gEdge = gF2 - gF1;

    outScaleHeight = plateau * 0.72 + dome * 0.28;
    outGrooveMask = plateau;
    outGrad = (dPlateau * 0.72) * gEdge + (dDome * 0.28) * gF1;
}

// Organic non-periodic 3D leather hide creases (ridged noise + gentle joint wrinkles, zero horizontal banding!)
float evalHideCreases(float3 lp, float scaleF) {
    float3 p = lp * (0.95 * scaleF);
    float3 warp = float3(
        vnoise3(p * 0.85 + float3(3.1, 7.4, 1.9)),
        vnoise3(p * 0.85 + float3(11.7, 2.3, 9.2)),
        vnoise3(p * 0.85 + float3(5.8, 14.1, 4.6))
    ) - 0.5;
    float3 pw = p + warp * 1.15;
    // Branching isotropic ridged leather creases (like weathered elephant/rhino hide!)
    float r1 = 1.0 - abs(2.0 * vnoise3(pw * 1.85) - 1.0);
    float r2 = 1.0 - abs(2.0 * vnoise3(pw * 3.65 + float3(13.2, 6.7, 8.9)) - 1.0);
    // Smooth rounded skin pads separated by narrow recessed creases
    float pad1 = 1.0 - pow(clamp(r1, 0.0, 1.0), 2.8);
    float pad2 = 1.0 - pow(clamp(r2, 0.0, 1.0), 3.2);
    return pad1 * 0.65 + pad2 * 0.35;
}

// Duty-factored zero-slip elephantine step cycle evaluator:
// Returns float3(zNorm, yLift, swingProgress):
// - Stance on u in [0, duty) glides foot linearly backward (-1 -> +1) while yLift == 0 (zero foot slip!).
// - Swing on u in [duty, 1) lifts early (~r=0.42) while the heavy foot lags slightly behind the advancing knee
//   before swinging cleanly forward and planting softly flat on the ground!
inline float3 evalElephantStepCycle(float phaseRad, float duty) {
    const float INV_TWO_PI = 0.15915494;
    float u = fract(phaseRad * INV_TWO_PI);
    if (u < duty) {
        float s = u / max(0.05, duty);
        return float3(-1.0 + 2.0 * s, 0.0, 0.0);
    } else {
        float r = clamp((u - duty) / max(0.05, 1.0 - duty), 0.0, 1.0);
        float rLag = pow(r, 1.18);
        float rSmooth = rLag * rLag * (3.0 - 2.0 * rLag);
        float liftArch = sin(pow(r, 0.82) * 3.14159265);
        return float3(1.0 - 2.0 * rSmooth, liftArch, r);
    }
}

// Exact sagittal-plane 2-bone analytical Inverse Kinematics (Hip/Shoulder -> Knee/Hock -> Footpad)
// with bone-length preservation, smooth multi-zone skinning, normal rotation & flat-planted foot leveling!
inline void applyTwoBoneLegIK(
    thread float3& p,
    thread float3& n,
    float w,
    float2 hipRestZY,
    float2 kneeRestZY,
    float2 footRestZY,
    float2 hipOffsetZY,
    float2 footOffsetZY,
    float bendDir,        // +1.0 = forward elephant knee (-Z), -1.0 = backward deer hock (+Z)
    float stanceFlatness, // 1.0 = footpad flat on ground, 0.0 = natural trailing ankle droop in mid-air
    float boneSlack       // subtle scapular/pelvic excursion so extended stride never hyperextends
) {
    float2 u0 = kneeRestZY - hipRestZY;
    float2 v0 = footRestZY - kneeRestZY;
    float L1rest = max(0.05, length(u0));
    float L2rest = max(0.05, length(v0));
    float2 u0Hat = u0 / L1rest;
    float2 v0Hat = v0 / L2rest;

    float L1 = L1rest + boneSlack * 0.52;
    float L2 = L2rest + boneSlack * 0.48;

    float2 H = hipRestZY + hipOffsetZY;
    float2 F = footRestZY + footOffsetZY;
    float2 dVec = F - H;
    float minD = abs(L1 - L2) + 0.03 * (L1 + L2);
    float maxD = (L1 + L2) - 0.008 * (L1 + L2);
    float rawD = max(1e-4, length(dVec));
    // If stride reach slightly exceeds maxD, extend bone lengths continuously (extScale == 1.0 at boundary)
    // so there is zero knee pop, the hip stays seamless with the torso, and the planted foot stays anchored!
    if (rawD > maxD) {
        float extScale = rawD / max(1e-4, maxD);
        L1 *= extScale;
        L2 *= extScale;
        maxD = rawD;
    }
    float D = clamp(rawD, minD, maxD);
    float2 eHat = dVec / rawD;

    // Perpendicular in (z, y): when eHat points down (0, -1), float2(eHat.y, -eHat.x) = (-1, 0) = FORWARD (-Z)
    float2 bendPerp = bendDir * float2(eHat.y, -eHat.x);
    float a = (L1 * L1 - L2 * L2 + D * D) / (2.0 * D);
    float h = sqrt(max(0.0, L1 * L1 - a * a));
    float2 K = H + eHat * a + bendPerp * h;

    float2 uHat = normalize(K - H);
    float2 vHat = normalize(F - K);

    // Exact 2D rotation angles from rest bones to solved IK bones
    float c1 = clamp(dot(u0Hat, uHat), -1.0, 1.0);
    float s1 = u0Hat.x * uHat.y - u0Hat.y * uHat.x;
    float c2 = clamp(dot(v0Hat, vHat), -1.0, 1.0);
    float s2 = v0Hat.x * vHat.y - v0Hat.y * vHat.x;

    // Footpad leveling: 0 rad when planted on ground, naturally trailing lower-leg angle during swing
    float ang2 = atan2(s2, c2);
    float footAng = ang2 * (1.0 - stanceFlatness) * 0.62;
    float cf = cos(footAng), sf = sin(footAng);

    float2 p0ZY = float2(p.z, p.y);
    float2 n0ZY = float2(n.z, n.y);

    // 0. Hip/shoulder socket follow (seamless blend into torso at w -> 0)
    float2 pHipZY = p0ZY + hipOffsetZY;
    float2 nHipZY = n0ZY;

    // 1. Upper bone rigid skinning around H0 -> H
    float2 r1 = p0ZY - hipRestZY;
    float2 pUpZY = H + float2(r1.x * c1 - r1.y * s1, r1.x * s1 + r1.y * c1);
    float2 nUpZY = float2(n0ZY.x * c1 - n0ZY.y * s1, n0ZY.x * s1 + n0ZY.y * c1);

    // 2. Lower bone rigid skinning anchored at F0 -> F (guarantees exact foot contact & zero ankle stretch!)
    float2 r2 = p0ZY - footRestZY;
    float2 pLoZY = F + float2(r2.x * c2 - r2.y * s2, r2.x * s2 + r2.y * c2);
    float2 nLoZY = float2(n0ZY.x * c2 - n0ZY.y * s2, n0ZY.x * s2 + n0ZY.y * c2);

    // 3. Footpad & toenail leveling around F0 -> F
    float2 pFtZY = F + float2(r2.x * cf - r2.y * sf, r2.x * sf + r2.y * cf);
    float2 nFtZY = float2(n0ZY.x * cf - n0ZY.y * sf, n0ZY.x * sf + n0ZY.y * cf);

    float hipMix   = smoothstep(0.00, 0.14, w);
    float kneeMix  = smoothstep(0.36, 0.64, w);
    float ankleMix = smoothstep(0.84, 0.96, w);

    float2 pLegZY = mix(pHipZY, pUpZY, hipMix);
    float2 nLegZY = mix(nHipZY, nUpZY, hipMix);

    pLegZY = mix(pLegZY, pLoZY, kneeMix);
    nLegZY = mix(nLegZY, nLoZY, kneeMix);

    pLegZY = mix(pLegZY, pFtZY, ankleMix);
    nLegZY = mix(nLegZY, nFtZY, ankleMix);

    p.z = pLegZY.x;
    p.y = pLegZY.y;
    float3 nOut = float3(n.x, nLegZY.y, nLegZY.x);
    float nLen = length(nOut);
    n = (nLen > 1e-4) ? (nOut / nLen) : n;
}

// Smoothly turns & tilts an animal's neck & head around its anatomical neck base pivot (for cyclist curiosity!)
inline void applyNeckHeadLook(
    thread float3& p,
    thread float3& n,
    float3 pivot,
    float yawAng,
    float pitchAng
) {
    if (abs(yawAng) < 1e-4 && abs(pitchAng) < 1e-4) { return; }
    float3 d = p - pivot;
    if (abs(pitchAng) > 1e-4) {
        float cp = cos(pitchAng), sp = sin(pitchAng);
        d = float3(d.x, d.y * cp - d.z * sp, d.y * sp + d.z * cp);
        n = float3(n.x, n.y * cp - n.z * sp, n.y * sp + n.z * cp);
    }
    if (abs(yawAng) > 1e-4) {
        float cy = cos(yawAng), sy = sin(yawAng);
        d = float3(d.x * cy - d.z * sy, d.y, d.x * sy + d.z * cy);
        n = float3(n.x * cy - n.z * sy, n.y, n.x * sy + n.z * cy);
    }
    p = pivot + d;
    n = normalize(n);
}

// Exact 25-bone biomechanical skeletal skinning for all 6 land animals (Brachiosaurus, Triceratops, Stag, Ibex, Bear, Grouse).
// Uses continuous anatomical chain addressing from (chan, w) so spines bend, 3-bone limbs articulate smoothly
// across elbow/stifle/carpus/hock/fetlock, feet conform to exact terrain slope, and skulls stay 100% rigid!
inline void skinLandAnimalVertex(
    thread float3& p,
    thread float3& n,
    float2 animUV,
    float animMode,
    const device float4x4* rigBones,
    uint iid
) {
    uint base = iid * 25u;
    float chan = animUV.x;
    float w = clamp(animUV.y, 0.0, 1.0);
    bool isBiped = (int(round(animMode)) == 3);

    uint bA = 0u;
    uint bB = 0u;
    float blend = 0.0;

    if (abs(chan) < 0.5) {
        // Spine / Torso: pelvis (0) -> lumbar (1) -> thorax (2)
        if (w < 0.5) {
            bA = 0u; bB = 1u;
            blend = smoothstep(0.05, 0.45, w);
        } else {
            bA = 1u; bB = 2u;
            blend = smoothstep(0.55, 0.95, w);
        }
    } else if (chan > 1.5 && chan < 2.5) {
        // Articulated Neck & 100% Rigid Skull: thorax (2) -> neck0 (3) -> neck1 (4) -> rigid head (5)
        if (w < 0.34) {
            bA = 2u; bB = 3u;
            blend = smoothstep(0.00, 0.34, w);
        } else if (w < 0.70) {
            bA = 3u; bB = 4u;
            blend = smoothstep(0.34, 0.70, w);
        } else if (w < 0.92) {
            bA = 4u; bB = 5u;
            blend = smoothstep(0.70, 0.92, w);
        } else {
            bA = 5u; bB = 5u;
            blend = 0.0;
        }
    } else if (chan < -1.5 && chan > -2.5) {
        // Traveling-Wave Counterbalance Tail: pelvis (0) -> tail0 (6) -> tail1 (7) -> tail2 (8)
        if (w < 0.34) {
            bA = 0u; bB = 6u;
            blend = smoothstep(0.00, 0.34, w);
        } else if (w < 0.68) {
            bA = 6u; bB = 7u;
            blend = smoothstep(0.34, 0.68, w);
        } else {
            bA = 7u; bB = 8u;
            blend = smoothstep(0.68, 0.98, w);
        }
    } else if (abs(chan) > 0.5 && abs(chan) < 1.5) {
        // Forelimbs (or Left/Right avian legs on Walking Grouse): LF 9..12, RF 13..16
        uint rootB = isBiped ? 0u : 2u;
        uint limbBase = (chan > 0.0) ? 9u : 13u;
        if (w < 0.14) {
            bA = rootB; bB = limbBase + 0u;
            blend = smoothstep(0.00, 0.14, w);
        } else if (w < 0.48) {
            bA = limbBase + 0u; bB = limbBase + 1u;
            blend = smoothstep(0.24, 0.42, w);
        } else if (w < 0.78) {
            bA = limbBase + 1u; bB = limbBase + 2u;
            blend = smoothstep(0.57, 0.75, w);
        } else if (w < 0.94) {
            bA = limbBase + 2u; bB = limbBase + 3u;
            blend = smoothstep(0.84, 0.94, w);
        } else {
            bA = limbBase + 3u; bB = limbBase + 3u;
            blend = 0.0;
        }
    } else if (abs(chan) > 2.5) {
        // Hindlimbs (or Left/Right folded balance wings on Walking Grouse): LR 17..20, RR 21..24
        uint rootB = isBiped ? 2u : 0u;
        uint limbBase = (chan > 0.0) ? 17u : 21u;
        if (w < 0.14) {
            bA = rootB; bB = limbBase + 0u;
            blend = smoothstep(0.00, 0.14, w);
        } else if (w < 0.48) {
            bA = limbBase + 0u; bB = limbBase + 1u;
            blend = smoothstep(0.24, 0.42, w);
        } else if (w < 0.78) {
            bA = limbBase + 1u; bB = limbBase + 2u;
            blend = smoothstep(0.57, 0.75, w);
        } else if (w < 0.94) {
            bA = limbBase + 2u; bB = limbBase + 3u;
            blend = smoothstep(0.84, 0.94, w);
        } else {
            bA = limbBase + 3u; bB = limbBase + 3u;
            blend = 0.0;
        }
    }

    float4x4 mA = rigBones[base + bA];
    float4x4 mB = rigBones[base + bB];
    float4 pA = mA * float4(p, 1.0);
    float4 pB = mB * float4(p, 1.0);
    float3 nA = (mA * float4(n, 0.0)).xyz;
    float3 nB = (mB * float4(n, 0.0)).xyz;
    p = mix(pA.xyz, pB.xyz, blend);
    float3 nMix = mix(nA, nB, blend);
    float nLen = length(nMix);
    n = (nLen > 1e-4) ? (nMix / nLen) : n;
}

// Shared real-time skeletal/kinematic deformation helper used identically by main & shadow passes!
void animateWildlifeVertex(
    float3 localP,
    float3 localN,
    float2 animUV,
    float animMode,
    WildlifeInstance inst,
    float t,
    bool isDynamicGround,
    float4 legIKParams,
    float4 gaitParams,
    thread float3& outWorldPos,
    thread float3& outWorldNorm,
    thread float& outYaw,
    thread float& outWingOpen
) {
    float scale = inst.positionAndScale.w;
    float baseYaw = inst.motionParams.x;
    float orbitOrWalk = inst.motionParams.y;
    float phase = inst.motionParams.z;
    float speed = inst.behaviorParams.z;

    float chan = animUV.x;
    float w = clamp(animUV.y, 0.0, 1.0);
    float3 p = localP;
    float3 n = localN;
    float3 worldCenter = inst.positionAndScale.xyz;
    float yaw = baseYaw;
    float bankRoll = 0.0;
    float pitch = 0.0;
    outWingOpen = 1.0;
    const float TWO_PI = 6.2831853;

    int mode = int(round(animMode));

    if (mode == 1) {
        // SOARING FLYER (Golden Eagle / Pterodactyl): thermal orbit + alternating wingbeats & glides!
        float orbitR = max(8.0, orbitOrWalk);
        float angSpeed = (speed * 7.5) / orbitR;
        float orbitAng = fmod(baseYaw + t * angSpeed + phase, TWO_PI);
        worldCenter.x += cos(orbitAng) * orbitR;
        worldCenter.z += sin(orbitAng) * orbitR;
        float bobT = fmod(t * 0.55 + phase, TWO_PI);
        worldCenter.y += sin(bobT) * 1.4;
        // Exact tangent heading: velocity is (-sin(a), cos(a)), and rotP(0,0,-1) = (sin(yaw), -cos(yaw)).
        // Orbit center lies on animal's +X (right) side, so negative bankRoll dips the inside +X wing into the turn!
        float2 skyVel = float2(-sin(orbitAng), cos(orbitAng));
        yaw = atan2(skyVel.x, -skyVel.y);
        bankRoll = -(0.24 + 0.10 * sin(fmod(t * 0.65 + phase, TWO_PI)));
        pitch = cos(bobT) * 0.06;

        // Alternate graceful wingbeats with outstretched soaring glides!
        float glideCycle = smoothstep(0.15, 0.65, sin(fmod(t * 0.42 + phase * 1.7, TWO_PI)));
        float flapFreq = (inst.behaviorParams.w > 0.5) ? 2.8 : 4.2;
        float flapAng = fmod(t * flapFreq + phase, TWO_PI);
        float flapWave = sin(flapAng) * (0.55 * glideCycle + 0.08);
        if (abs(chan) > 0.5 && abs(chan) < 1.5) {
            float wingSign = (chan > 0.0) ? -1.0 : 1.0; // left wing (-X) vs right wing (+X)
            float flapY = flapWave * w * w * (abs(p.x) * 0.65 + 0.35);
            p.y += flapY;
            p.x -= wingSign * abs(flapWave) * w * 0.12;
            n = normalize(n + float3(-wingSign * flapWave * 0.35 * w, 0.0, 0.0));
        } else if (chan > 1.5 && chan < 2.5) {
            p.y += sin(flapAng - 0.8) * 0.04 * w * glideCycle;
        }
    } else if (mode == 2) {
        // ROOSTED BIRD (Raven / Chough perched on stone bridge pier or cedar post): lively head-tilts!
        if (chan > 1.5 && chan < 2.5) {
            float lookYaw = sin(fmod(t * 1.35 + phase, TWO_PI)) * 0.42
                          + sin(fmod(t * 2.9 + phase * 2.1, TWO_PI)) * 0.18;
            float lookPitch = sin(fmod(t * 0.95 + phase * 1.3, TWO_PI)) * 0.16;
            float3 pivot = float3(0.0, 0.36, -0.10);
            float3 d = p - pivot;
            float cy = cos(lookYaw * w), sy = sin(lookYaw * w);
            d = float3(d.x * cy - d.z * sy, d.y + lookPitch * w * 0.08, d.x * sy + d.z * cy);
            p = pivot + d;
        } else if (chan < -1.5 && chan > -2.5) {
            p.y += sin(fmod(t * 2.2 + phase, TWO_PI)) * 0.015 * w;
        }
    } else if (mode == 3) {
        // WALKING BIRD (Alpine Grouse): terrain-conforming strut, curious head-cock & frantic scurrying dash!
        if (isDynamicGround) {
            float stridePhase = phase;
            float turnBias = clamp(speed, -1.0, 1.0);
            float gaitBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
            float lookYaw   = inst.poseParams.x;
            float alertLvl  = clamp(inst.poseParams.y, 0.0, 1.0);
            float runBlend  = clamp(inst.poseParams.z, 0.0, 1.0);
            float headPitch = inst.poseParams.w;
            float animSeed  = inst.behaviorParams.y * 9.37 + inst.behaviorParams.x * 17.13;

            // Lean forward briskly during a frightened scurrying dash
            pitch = orbitOrWalk - 0.16 * runBlend;
            float walkDuty = (gaitParams.x > 0.1) ? gaitParams.x : 0.56;
            float runDuty  = (gaitParams.y > 0.1) ? gaitParams.y : 0.42;
            float runBoost = (gaitParams.z > 0.01) ? gaitParams.z : 0.45;
            float baseSwing = (gaitParams.w > 0.02) ? gaitParams.w : 0.11;
            float liveDuty = mix(walkDuty, runDuty, runBlend);
            float swingAmp = max(0.04, baseSwing) * (1.0 + runBoost * runBlend);
            float zScale = mix(0.18, 1.0, gaitBlend);

            bool isLegVert = (abs(chan) > 0.5 && abs(chan) < 1.5);
            float bodyAtten = isLegVert ? (1.0 - w) : 1.0;
            p.y += sin(stridePhase * 2.0) * (0.012 + 0.016 * runBlend) * gaitBlend * bodyAtten;

            if (isLegVert) {
                float legOff = (chan > 0.0) ? 0.0 : (0.50 * TWO_PI);
                float3 step = evalElephantStepCycle(stridePhase + legOff, liveDuty);
                p.z += step.x * swingAmp * w * zScale;
                p.y += step.y * (0.055 + 0.040 * runBlend) * w * gaitBlend;
            } else if (chan > 1.5 && chan < 2.5) {
                float peck = pow(max(0.0, sin(fmod(t * 0.85 + animSeed * 1.7, TWO_PI))), 8.0) * (1.0 - gaitBlend) * (1.0 - alertLvl);
                p.x += (turnBias * 0.08 + sin(fmod(t * 1.4 + animSeed, TWO_PI)) * 0.045 * (1.0 - gaitBlend) * (1.0 - alertLvl)) * w;
                p.z -= (sin(stridePhase * 2.0) * 0.062 * gaitBlend + peck * 0.09 + 0.06 * runBlend) * w;
                p.y += (cos(stridePhase * 2.0) * 0.024 * gaitBlend - peck * 0.14 + 0.03 * alertLvl * (1.0 - runBlend)) * w;
                applyNeckHeadLook(p, n, float3(0.0, 0.44, -0.14), lookYaw * w, headPitch * w);
            } else if (chan < -1.5 && chan > -2.5) {
                p.x += turnBias * 0.06 * w;
                p.y += (sin(fmod(t * 2.1 + animSeed, TWO_PI)) * 0.018 - 0.05 * runBlend) * w;
            }
        } else if (orbitOrWalk > 0.15) {
            float L = orbitOrWalk;
            float W = orbitOrWalk * 0.28;
            float walkSpeed = 0.68 * speed;
            float loopOmega = walkSpeed / max(0.8, L);
            float ang = fmod(t * loopOmega + phase, TWO_PI);
            float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
            float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
            worldCenter.xz += fwdBase * (cos(ang) * L) + rightBase * (sin(ang) * W);
            float dfwd = -sin(ang) * L;
            float dright = cos(ang) * W;
            float2 velXZ = fwdBase * dfwd + rightBase * dright;
            yaw = atan2(velXZ.x, -velXZ.y);
            float turnScale = clamp(length(float2(dfwd, dright)) / max(0.1, L), 0.42, 1.0);

            float strideAng = fmod(t * 4.2 * speed + phase, TWO_PI);
            if (abs(chan) > 0.5 && abs(chan) < 1.5) {
                float legPhase = strideAng + (chan > 0.0 ? 0.0 : 3.14159265);
                float swing = sin(legPhase);
                float lift = max(0.0, -cos(legPhase));
                p.z += swing * 0.11 * w * turnScale;
                p.y += lift * 0.055 * w * turnScale;
            } else if (chan > 1.5 && chan < 2.5) {
                p.z -= sin(strideAng * 2.0) * 0.062 * w * turnScale;
                p.y += cos(strideAng * 2.0) * 0.024 * w * turnScale;
            }
        } else if (chan > 1.5 && chan < 2.5) {
            p.y += sin(fmod(t * 2.1 + phase, TWO_PI)) * 0.022 * w;
        }
    } else if (mode == 4) {
        // GIANT SAUROPOD (Brachiosaurus): elephant-style 2-bone knee IK, curious neck-tracking & brisk elephant amble!
        if (isDynamicGround) {
            pitch = orbitOrWalk;
            float stridePhase = phase;
            float turnBias  = clamp(speed, -1.0, 1.0);
            float gaitBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
            float lookYaw   = inst.poseParams.x;
            float alertLvl  = clamp(inst.poseParams.y, 0.0, 1.0);
            float runBlend  = clamp(inst.poseParams.z, 0.0, 1.0);
            float headPitch = inst.poseParams.w;
            float animSeed  = inst.behaviorParams.y * 9.37 + inst.behaviorParams.x * 17.13;

            // Elephants & sauropods keep a 4-beat lateral cadence even at a brisk fast-walk
            float walkDuty = (gaitParams.x > 0.1) ? gaitParams.x : 0.68;
            float runDuty  = (gaitParams.y > 0.1) ? gaitParams.y : 0.56;
            float runBoost = (gaitParams.z > 0.01) ? gaitParams.z : 0.22;
            float baseSwing = (gaitParams.w > 0.05) ? gaitParams.w : 0.86;
            float liveDuty = mix(walkDuty, runDuty, runBlend);
            float swingAmp = max(0.25, baseSwing) * (1.0 + runBoost * runBlend);
            float zScale = mix(0.16, 1.0, gaitBlend);

            float fHipY = (legIKParams.x > 0.5) ? legIKParams.x : 4.55;
            float fHipZ = (legIKParams.x > 0.5) ? legIKParams.y : -1.74;
            float rHipY = (abs(legIKParams.z) > 0.5) ? abs(legIKParams.z) : 3.72;
            float rHipZ = (abs(legIKParams.z) > 0.5) ? legIKParams.w : 1.84;

            float sweep = sin(fmod(t * 0.44 + animSeed, TWO_PI)) * (1.0 - alertLvl * 0.72);
            float nod   = sin(fmod(t * 0.72 + animSeed * 1.4, TWO_PI)) * (1.0 - alertLvl * 0.65);

            // Authentic elephant inverted-pendulum heave: cushions down on foot-plant, vaults over planted pillar!
            float torsoHeave = cos(stridePhase * 2.0) * (0.075 + 0.045 * runBlend) * gaitBlend
                             - (0.055 + 0.040 * runBlend) * gaitBlend
                             + sin(fmod(t * 0.90 + animSeed, TWO_PI)) * 0.040 * (1.0 - gaitBlend);
            float torsoSwayX = sin(stridePhase - 0.6) * (0.105 + 0.045 * runBlend) * gaitBlend;

            bool isFrontLeg = (abs(chan) > 0.5 && abs(chan) < 1.5);
            bool isRearLeg  = (abs(chan) > 2.5);

            if (isFrontLeg) {
                float legOff = (chan > 0.0) ? (0.75 * TWO_PI) : (0.25 * TWO_PI);
                float3 step = evalElephantStepCycle(stridePhase + legOff, liveDuty);
                float footDZ = step.x * swingAmp * zScale;
                float footDY = step.y * (0.72 + 0.16 * runBlend) * gaitBlend;
                float stanceFlat = 1.0 - smoothstep(0.02, 0.24, step.y * gaitBlend);
                p.x += torsoSwayX * (1.0 - w);
                applyTwoBoneLegIK(
                    p, n, w,
                    float2(fHipZ, fHipY),
                    float2(fHipZ - 0.22, fHipY * 0.488),
                    float2(fHipZ - 0.06, 0.00),
                    float2(0.0, torsoHeave),
                    float2(footDZ, footDY),
                    1.0,
                    stanceFlat,
                    0.10 + 0.04 * runBlend
                );
            } else if (isRearLeg) {
                float legOff = (chan > 0.0) ? 0.0 : (0.50 * TWO_PI);
                float3 step = evalElephantStepCycle(stridePhase + legOff, liveDuty);
                float footDZ = step.x * swingAmp * zScale;
                float footDY = step.y * (0.66 + 0.16 * runBlend) * gaitBlend;
                float stanceFlat = 1.0 - smoothstep(0.02, 0.24, step.y * gaitBlend);
                p.x += torsoSwayX * (1.0 - w);
                applyTwoBoneLegIK(
                    p, n, w,
                    float2(rHipZ, rHipY),
                    float2(rHipZ - 0.23, rHipY * 0.495),
                    float2(rHipZ, 0.00),
                    float2(0.0, torsoHeave),
                    float2(footDZ, footDY),
                    1.0,
                    stanceFlat,
                    0.12 + 0.04 * runBlend
                );
            } else {
                p.y += torsoHeave;
                p.x += torsoSwayX;
                if (chan > 1.5 && chan < 2.5) {
                    // Majestic neck leads into turns, counterbalances stride, & turns smoothly to peer down at cyclist!
                    p.x += (turnBias * 1.45 + sweep * mix(1.50, 0.78, gaitBlend)) * w * w;
                    p.y += (nod * mix(0.76, 0.40, gaitBlend) + cos(stridePhase * 2.0 - 0.8) * (0.20 + 0.10 * runBlend) * gaitBlend) * w * w;
                    p.z -= (nod * mix(0.34, 0.18, gaitBlend) + sin(stridePhase * 2.0 - 0.8) * 0.14 * gaitBlend) * w;
                    applyNeckHeadLook(p, n, float3(0.0, 5.55, -2.65), lookYaw * w, headPitch * w);
                } else if (chan < -1.5 && chan > -2.5) {
                    p.x += (turnBias * 2.15 - sweep * mix(1.55, 0.75, gaitBlend) - sin(stridePhase - 0.6) * (0.42 + 0.18 * runBlend) * gaitBlend) * w * w;
                    p.y += (sin(fmod(t * 0.68 + animSeed + 1.0, TWO_PI)) * 0.28 + 0.22 * runBlend) * w;
                }
            }
        } else {
            // Static fallback browser: keep all 4 pillar legs firmly planted (only neck +2 and tail -2 move!)
            float sweep = sin(fmod(t * 0.52 * speed + phase, TWO_PI));
            float nod   = sin(fmod(t * 0.80 * speed + phase * 1.4, TWO_PI));
            bool isLegVert = (abs(chan) > 0.5 && abs(chan) < 1.5) || (abs(chan) > 2.5);
            float bodyAtten = isLegVert ? (1.0 - w) : 1.0;
            p.y += sin(fmod(t * 0.95 + phase, TWO_PI)) * 0.04 * bodyAtten;
            if (chan > 1.5 && chan < 2.5) {
                p.x += sweep * 1.45 * w * w;
                p.y += nod * 0.72 * w * w;
                p.z -= nod * 0.35 * w;
            } else if (chan < -1.5 && chan > -2.5) {
                p.x -= sweep * 1.65 * w * w;
                p.y += sin(fmod(t * 0.72 * speed + phase + 1.0, TWO_PI)) * 0.35 * w;
            }
        }
    } else if (mode == 0) {
        // QUADRUPED (Triceratops, Brown Bear, Red Deer Stag, Alpine Ibex):
        // 2-bone knee/hock IK, curious head-tracking & smooth 4-beat walk -> bounding transverse gallop!
        if (isDynamicGround) {
            float stridePhase = phase;
            float turnBias  = clamp(speed, -1.0, 1.0);
            float gaitBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
            float lookYaw   = inst.poseParams.x;
            float alertLvl  = clamp(inst.poseParams.y, 0.0, 1.0);
            float runBlend  = clamp(inst.poseParams.z, 0.0, 1.0);
            float headPitch = inst.poseParams.w;
            float animSeed  = inst.behaviorParams.y * 9.37 + inst.behaviorParams.x * 17.13;

            float frontHipY = (legIKParams.x > 0.1) ? legIKParams.x : 1.15;
            float frontHipZ = (legIKParams.x > 0.1) ? legIKParams.y : -0.44;
            float rearHipY  = (abs(legIKParams.z) > 0.1) ? abs(legIKParams.z) : 1.16;
            float rearBend  = (legIKParams.z < 0.0) ? -1.0 : 1.0;
            float rearHipZ  = (abs(legIKParams.z) > 0.1) ? legIKParams.w : 0.50;

            // Exact per-species gait parameters from CPU WildlifeGroundWalkSpec (zero foot slip at both walk & gallop!)
            float isAgile = (rearBend < 0.0) ? 1.0 : 0.0;
            float walkDuty = (gaitParams.x > 0.1) ? gaitParams.x : 0.62;
            float runDuty  = (gaitParams.y > 0.1) ? gaitParams.y : mix(0.45, 0.38, isAgile);
            float runBoost = (gaitParams.z > 0.01) ? gaitParams.z : mix(0.40, 0.54, isAgile);
            float baseSwing = (gaitParams.w > 0.04) ? gaitParams.w : 0.28;
            float liveDuty = mix(walkDuty, runDuty, runBlend);
            float swingAmp = max(0.08, baseSwing) * (1.0 + runBoost * runBlend);
            float zScale = mix(0.16, 1.0, gaitBlend);

            // Gallop spinal pitch rocking (nose-up on hind push-off, level/down on foreleg catch)
            float gallopPitch = sin(stridePhase) * (0.075 + 0.055 * isAgile) * runBlend;
            pitch = orbitOrWalk + gallopPitch;

            // Inverted-pendulum walk heave smoothly morphing into aerial bounding bounce during gallop!
            float walkHeave = cos(stridePhase * 2.0) * (frontHipY * 0.022) - (frontHipY * 0.015);
            float gallopBounce = (sin(stridePhase - 0.55) * 0.5 + 0.35) * (frontHipY * (0.11 + 0.09 * isAgile));
            float torsoHeave = mix(walkHeave, gallopBounce, runBlend) * gaitBlend
                             + sin(fmod(t * 1.35 + animSeed, TWO_PI)) * 0.014 * (1.0 - gaitBlend);
            float torsoSwayX = sin(stridePhase - 0.6) * (frontHipY * 0.020) * gaitBlend * (1.0 - 0.5 * runBlend);

            bool isFrontLeg = (abs(chan) > 0.5 && abs(chan) < 1.5);
            bool isRearLeg  = (abs(chan) > 2.5);

            if (isFrontLeg) {
                // Smooth phase morph: 4-beat lateral walk (LF 0.75, RF 0.25) -> paired gallop forelegs (LF 0.69, RF 0.83)
                float legOffFrac = (chan > 0.0) ? (0.75 - 0.06 * runBlend) : (0.25 - 0.42 * runBlend);
                float3 step = evalElephantStepCycle(stridePhase + legOffFrac * TWO_PI, liveDuty);
                float footDZ = step.x * swingAmp * zScale;
                float footDY = step.y * (frontHipY * (0.18 + (0.13 + 0.08 * isAgile) * runBlend)) * gaitBlend;
                float stanceFlat = 1.0 - smoothstep(0.02, 0.24, step.y * gaitBlend);
                p.x += torsoSwayX * (1.0 - w);
                applyTwoBoneLegIK(
                    p, n, w,
                    float2(frontHipZ, frontHipY),
                    float2(frontHipZ - 0.055 * frontHipY, frontHipY * 0.50),
                    float2(frontHipZ, 0.0),
                    float2(0.0, torsoHeave),
                    float2(footDZ, footDY),
                    1.0,
                    stanceFlat,
                    frontHipY * (0.036 + 0.045 * runBlend)
                );
            } else if (isRearLeg) {
                // Smooth phase morph: 4-beat lateral walk (LR 0.00, RR 0.50) -> paired gallop hind push-off (LR 0.18, RR 0.32)
                float legOffFrac = (chan > 0.0) ? (0.00 + 0.18 * runBlend) : (0.50 - 0.18 * runBlend);
                float3 step = evalElephantStepCycle(stridePhase + legOffFrac * TWO_PI, liveDuty);
                float footDZ = step.x * swingAmp * zScale;
                float footDY = step.y * (rearHipY * (0.17 + (0.13 + 0.08 * isAgile) * runBlend)) * gaitBlend;
                float stanceFlat = 1.0 - smoothstep(0.02, 0.24, step.y * gaitBlend);
                p.x += torsoSwayX * (1.0 - w);
                applyTwoBoneLegIK(
                    p, n, w,
                    float2(rearHipZ, rearHipY),
                    float2(rearHipZ - rearBend * 0.065 * rearHipY, rearHipY * 0.50),
                    float2(rearHipZ, 0.0),
                    float2(0.0, torsoHeave),
                    float2(footDZ, footDY),
                    rearBend,
                    stanceFlat,
                    rearHipY * (0.038 + 0.048 * runBlend)
                );
            } else {
                p.y += torsoHeave;
                p.x += torsoSwayX;
                if (chan > 1.5 && chan < 2.5) {
                    // Alertness suppresses grass-grazing dip & lifts head to watch cyclist curiously!
                    float calmIdle = (1.0 - gaitBlend) * (1.0 - alertLvl);
                    float grazeWave = max(0.0, sin(fmod(t * 0.52 + animSeed, TWO_PI)));
                    float scanX = sin(fmod(t * 0.82 + animSeed * 1.7, TWO_PI)) * mix(0.18, 0.07, gaitBlend) * (1.0 - alertLvl * 0.78);
                    p.x += (turnBias * (swingAmp * 1.15) + scanX) * w * w;
                    p.y += (cos(stridePhase * 2.0) * 0.042 * gaitBlend - grazeWave * 0.28 * calmIdle + frontHipY * 0.07 * alertLvl * (1.0 - runBlend)) * w * w;
                    p.z -= (grazeWave * 0.14 * calmIdle + frontHipY * 0.08 * runBlend) * w;
                    float3 neckPivot = float3(0.0, frontHipY * 1.12, frontHipZ - frontHipY * 0.16);
                    applyNeckHeadLook(p, n, neckPivot, lookYaw * w, headPitch * w);
                } else if (chan < -1.5 && chan > -2.5) {
                    p.x += (turnBias * (swingAmp * 1.65) + sin(stridePhase) * 0.12 * gaitBlend
                          + sin(fmod(t * 1.8 + animSeed, TWO_PI)) * 0.08 * (1.0 - gaitBlend)) * w;
                    // Alert deer/ibex/running tail flag lift!
                    p.y += (0.08 * alertLvl + 0.12 * runBlend) * frontHipY * w;
                }
            }
        } else {
            // Static fallback grazing / alert standing: keep all 4 legs firmly planted!
            bool isLegVert = (abs(chan) > 0.5 && abs(chan) < 1.5) || (abs(chan) > 2.5);
            float bodyAtten = isLegVert ? (1.0 - w) : 1.0;
            p.y += sin(fmod(t * 1.4 + phase, TWO_PI)) * 0.015 * bodyAtten;
            if (chan > 1.5 && chan < 2.5) {
                float grazeWave = sin(fmod(t * 0.55 * speed + phase, TWO_PI));
                float scanX = sin(fmod(t * 0.85 * speed + phase * 1.7, TWO_PI)) * 0.16;
                p.x += scanX * w * w;
                p.y -= max(0.0, grazeWave) * 0.28 * w * w;
                p.z -= max(0.0, grazeWave) * 0.14 * w;
            } else if (chan < -1.5 && chan > -2.5) {
                p.x += sin(fmod(t * 1.8 + phase, TWO_PI)) * 0.08 * w;
            }
        }
    } else if (mode == 5) {
        // FLOCKING CORVIDS (Crows & Mountain Jays): perched on road/trees -> startled burst -> wheeling flight -> alight!
        float flightBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
        float wingOpen = smoothstep(0.0, 0.22, flightBlend);
        outWingOpen = wingOpen;
        pitch = orbitOrWalk;
        bankRoll = speed;

        if (wingOpen < 0.98) {
            float hop = pow(max(0.0, sin(fmod(t * 1.15 + phase * 1.7, TWO_PI))), 14.0) * 0.055 * (1.0 - wingOpen);
            p.y += hop;
        }
        if (abs(chan) > 0.5 && abs(chan) < 1.5) {
            float wingSign = (chan > 0.0) ? -1.0 : 1.0;
            // Preserve wing chord & camber along the flank when folded so perched birds keep visible folded wings!
            float chordRel = clamp(p.z, -0.14, 0.18);
            float camberRel = p.y - 0.24;
            float3 foldedP = float3(
                wingSign * (0.086 - 0.020 * w + max(0.0, camberRel) * 0.45),
                0.23 - 0.075 * w - chordRel * 0.36,
                0.04 + 0.24 * w + chordRel * 0.42
            );
            float3 foldedN = normalize(float3(wingSign * 0.85, 0.52, 0.0));
            p = mix(foldedP, p, wingOpen);
            n = normalize(mix(foldedN, n, wingOpen));
            if (wingOpen > 0.01) {
                float glideDip = 0.65 + 0.35 * sin(fmod(t * 1.45 + phase, TWO_PI));
                float flapAng = fmod(t * 11.2 + phase * 2.3, TWO_PI);
                float flapWave = sin(flapAng) * 0.82 * glideDip * wingOpen;
                p.y += flapWave * w * w * (abs(p.x) * 0.68 + 0.12);
                p.x -= wingSign * abs(flapWave) * w * 0.06;
                n = normalize(n + float3(-wingSign * flapWave * 0.35 * w, 0.0, 0.0));
            }
        } else if (chan > 2.5) {
            // Tuck legs back cleanly against belly in flight
            p.y += 0.11 * w * wingOpen;
            p.z += 0.14 * w * wingOpen;
        } else if (chan > 1.5 && chan < 2.5) {
            // Curious perched head-tilts & pecking dips when calm on road/branches
            float perchFactor = 1.0 - wingOpen;
            float lookYaw = sin(fmod(t * 1.5 + phase, TWO_PI)) * 0.44 * perchFactor;
            float peckDip = pow(max(0.0, sin(fmod(t * 0.72 + phase * 2.1, TWO_PI))), 10.0) * 0.13 * perchFactor;
            float3 pivot = float3(0.0, 0.28, -0.09);
            float3 d = p - pivot;
            float cyH = cos(lookYaw * w), syH = sin(lookYaw * w);
            d = float3(d.x * cyH - d.z * syH, d.y - peckDip * w, d.x * syH + d.z * cyH);
            p = pivot + d;
        } else if (chan < -1.5 && chan > -2.5) {
            p.y += sin(fmod(t * 2.4 + phase, TWO_PI)) * 0.016 * w * (1.0 - wingOpen);
        }
    } else if (mode == 6) {
        // SMALL SONGBIRDS (Bluebirds & Alpine Wrens): perched hops/tail-bobs + periodic undulating flit-arcs!
        float flitAmp = max(0.0, orbitOrWalk);
        float cycleT = fract(t * (0.14 * max(0.3, speed)) + phase * 0.159155);
        float flitU = clamp((cycleT - 0.62) / 0.38, 0.0, 1.0);
        float inFlight = (flitAmp > 0.3) ? (smoothstep(0.0, 0.07, flitU) * (1.0 - smoothstep(0.93, 1.0, flitU))) : 0.0;
        float wingOpen = smoothstep(0.0, 0.20, inFlight);
        outWingOpen = wingOpen;

        if (inFlight > 0.001) {
            float ang = flitU * TWO_PI;
            float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
            float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
            float fwdOff = (1.0 - cos(ang)) * 0.50 * flitAmp;
            float sideOff = sin(ang) * 0.42 * flitAmp;
            float arcY = sin(flitU * 3.14159265) * (0.95 + 0.24 * flitAmp) + sin(flitU * 18.84955) * 0.12 * inFlight;
            worldCenter.xz += fwdBase * fwdOff + rightBase * sideOff;
            worldCenter.y += arcY;

            float dfwd = sin(ang) * 0.50 * flitAmp;
            float dside = cos(ang) * 0.42 * flitAmp;
            float2 velXZ = fwdBase * dfwd + rightBase * dside;
            float horizSpd = length(velXZ);
            if (horizSpd > 0.05) {
                yaw = atan2(velXZ.x, -velXZ.y);
            }
            float dy = cos(flitU * 3.14159265) * (0.48 + 0.12 * flitAmp);
            pitch = clamp(atan2(dy, max(0.4, horizSpd)), -0.45, 0.50) * inFlight;
            bankRoll = -0.26 * inFlight;
        } else {
            float hop = pow(max(0.0, sin(fmod(t * 2.1 * speed + phase, TWO_PI))), 10.0) * 0.042;
            p.y += hop;
        }

        if (abs(chan) > 0.5 && abs(chan) < 1.5) {
            float wingSign = (chan > 0.0) ? -1.0 : 1.0;
            // Preserve chord & camber when folded against flanks so perched bluebirds/wrens show crisp folded wings
            float chordRel = clamp(p.z, -0.09, 0.12);
            float camberRel = p.y - 0.18;
            float3 foldedP = float3(
                wingSign * (0.058 - 0.014 * w + max(0.0, camberRel) * 0.40),
                0.18 - 0.045 * w - chordRel * 0.38,
                0.02 + 0.15 * w + chordRel * 0.45
            );
            float3 foldedN = normalize(float3(wingSign * 0.85, 0.52, 0.0));
            p = mix(foldedP, p, wingOpen);
            n = normalize(mix(foldedN, n, wingOpen));
            if (wingOpen > 0.01) {
                float flapAng = fmod(t * 22.0 + phase * 3.1, TWO_PI);
                float flapWave = sin(flapAng) * 0.92 * wingOpen;
                p.y += flapWave * w * w * (abs(p.x) * 0.78 + 0.08);
                n = normalize(n + float3(-wingSign * flapWave * 0.35 * w, 0.0, 0.0));
            }
        } else if (chan > 2.5) {
            p.y += 0.08 * w * wingOpen;
            p.z += 0.10 * w * wingOpen;
        } else if (chan > 1.5 && chan < 2.5) {
            float perchFactor = 1.0 - wingOpen;
            float lookYaw = sin(fmod(t * 2.2 * speed + phase, TWO_PI)) * 0.46 * perchFactor;
            float3 pivot = float3(0.0, 0.21, -0.06);
            float3 d = p - pivot;
            float cyH = cos(lookYaw * w), syH = sin(lookYaw * w);
            d = float3(d.x * cyH - d.z * syH, d.y + sin(fmod(t * 3.1 + phase, TWO_PI)) * 0.015 * w * perchFactor, d.x * syH + d.z * cyH);
            p = pivot + d;
        } else if (chan < -1.5 && chan > -2.5) {
            // Jaunty songbird/wren tail bob!
            p.y += sin(fmod(t * 4.2 * speed + phase, TWO_PI)) * 0.022 * w * (1.0 - wingOpen);
        }
    } else if (mode == 7) {
        // HIGH-SOARING VULTURES: lazy wide thermal kettles, pronounced V-dihedral rocking glide & rare heavy wingbeats!
        float orbitR = max(20.0, orbitOrWalk);
        float angSpeed = (speed * 7.0) / orbitR;
        float orbitAng = fmod(baseYaw + t * angSpeed + phase, TWO_PI);
        worldCenter.x += cos(orbitAng) * orbitR;
        worldCenter.z += sin(orbitAng) * orbitR;
        float bobT = fmod(t * 0.36 + phase, TWO_PI);
        worldCenter.y += sin(bobT) * 2.2;
        float2 skyVel = float2(-sin(orbitAng), cos(orbitAng));
        yaw = atan2(skyVel.x, -skyVel.y);
        // Characteristic Turkey Vulture teetering dihedral roll in rising thermals!
        bankRoll = -(0.18 + 0.14 * sin(fmod(t * 1.15 + phase * 1.9, TWO_PI)));
        pitch = cos(bobT) * 0.04;

        // Almost pure effortless soaring with rare slow lazy flaps
        float flapBurst = pow(max(0.0, sin(fmod(t * 0.24 + phase * 1.3, TWO_PI))), 6.0);
        float flapWave = sin(fmod(t * 2.6 + phase, TWO_PI)) * (0.36 * flapBurst + 0.025);
        if (abs(chan) > 0.5 && abs(chan) < 1.5) {
            float wingSign = (chan > 0.0) ? -1.0 : 1.0;
            p.y += flapWave * w * w * (abs(p.x) * 0.55 + 0.25);
            p.x -= wingSign * abs(flapWave) * w * 0.07;
            n = normalize(n + float3(-wingSign * flapWave * 0.28 * w, 0.0, 0.0));
        }
    } else if (mode == 8) {
        // SHORE & WADING BIRDS (Great Blue Heron & White Ibis):
        // Patient stalking with sudden dart-strike (Heron) or rhythmic curved-bill probing/sweeping (Ibis)!
        bool isIbis = (inst.poseParams.x > 0.5);
        float spd = max(0.45, speed);

        // Subtle breathing poise while standing in shallow water or on shoreline bars
        float breath = sin(fmod(t * 1.15 * spd + phase, TWO_PI)) * 0.007;
        if (abs(chan) < 0.5 || abs(chan) > 2.5) {
            p.y += breath;
        }

        if (chan > 1.5 && chan < 2.5) {
            if (!isIbis) {
                // Great Blue Heron: poised stealth scanning + sudden downward fishing dart-strike!
                float3 pivot = float3(0.0, 0.64, -0.18);
                float scanYaw = sin(fmod(t * 0.48 * spd + phase, TWO_PI)) * 0.36
                              + sin(fmod(t * 1.12 * spd + phase * 1.7, TWO_PI)) * 0.12;
                float strikeCycle = fract(t * 0.095 * spd + phase * 0.159155);
                float strikeDown = smoothstep(0.76, 0.81, strikeCycle) * (1.0 - smoothstep(0.84, 0.94, strikeCycle));
                float neckYaw = scanYaw * (1.0 - strikeDown) * w;
                float neckPitch = (-0.98 * strikeDown + sin(fmod(t * 0.85 * spd + phase, TWO_PI)) * 0.06 * (1.0 - strikeDown)) * w;
                applyNeckHeadLook(p, n, pivot, neckYaw, neckPitch);
                p.z -= 0.13 * strikeDown * w;
            } else {
                // White Ibis: rhythmic curved-bill shallow probing & tactile side-to-side sweeping!
                float3 pivot = float3(0.0, 0.42, -0.14);
                float probeWave = smoothstep(-0.12, 0.58, sin(fmod(t * 0.56 * spd + phase, TWO_PI)));
                float sweepYaw = sin(fmod(t * 3.5 * spd + phase * 2.1, TWO_PI)) * 0.28 * probeWave;
                float scanYaw = sin(fmod(t * 1.15 * spd + phase, TWO_PI)) * 0.38 * (1.0 - probeWave);
                float peckBob = sin(fmod(t * 6.4 * spd + phase, TWO_PI)) * 0.08 * probeWave;
                float neckYaw = (sweepYaw + scanYaw) * w;
                float neckPitch = (-0.78 * probeWave + peckBob) * w;
                applyNeckHeadLook(p, n, pivot, neckYaw, neckPitch);
                p.z -= 0.06 * probeWave * w;
            }
        } else if (chan < -1.5 && chan > -2.5) {
            p.y += sin(fmod(t * 1.9 * spd + phase, TWO_PI)) * 0.010 * w;
        }
    } else if (mode == 9) {
        // SWIMMING & BANK-RESTING WATER WILDLIFE (Canada Goose, River Otter, Beaver, Muskrat):
        // Supports both buoyant open-water / river-slope swimming AND shoreline basking / grazing!
        int sKind = int(round(inst.poseParams.x));
        bool inWater = (inst.poseParams.y > 0.5);
        float spd = max(0.45, speed);
        float waterSlope = inst.behaviorParams.w;

        if (inWater) {
            if (orbitOrWalk > 0.15) {
                float a = orbitOrWalk;
                float b = max(0.35, (inst.poseParams.w > 0.10) ? inst.poseParams.w : (a * 0.42));
                float swimSpd = (sKind == 1) ? 1.30 : ((sKind == 0) ? 0.50 : ((sKind == 2) ? 0.60 : 0.56));
                swimSpd *= spd;
                float perim = max(2.0, 3.14159265 * (a + b));
                float ang = fmod(t * (swimSpd * TWO_PI / perim) + phase, TWO_PI);
                float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
                float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
                float fwdOff = cos(ang) * a;
                float sideOff = sin(ang) * b;
                worldCenter.xz += fwdBase * fwdOff + rightBase * sideOff;
                worldCenter.y -= fwdOff * waterSlope;

                float dfwd = -sin(ang) * a;
                float dside = cos(ang) * b;
                float2 velXZ = fwdBase * dfwd + rightBase * dside;
                float horizLen = max(0.05, length(velXZ));
                yaw = atan2(velXZ.x, -velXZ.y);
                float dy = -dfwd * waterSlope;
                pitch = clamp(atan2(dy, horizLen), -0.22, 0.22);
                if (sKind == 1) {
                    bankRoll = -0.14 * cos(ang);
                }
            }

            // Gentle buoyant water-ripple bob
            worldCenter.y += sin(fmod(t * 2.3 * spd + phase, TWO_PI)) * ((sKind == 0) ? 0.015 : 0.011);

            if (sKind == 0) {
                // Canada Goose: proud gliding paddle, calm head scanning & occasional drinking/dabbling dip!
                bankRoll += sin(fmod(t * 3.4 * spd + phase, TWO_PI)) * 0.028;
                if (chan > 1.5 && chan < 2.5) {
                    float3 pivot = float3(0.0, 0.33, -0.22);
                    float dabble = pow(max(0.0, sin(fmod(t * 0.42 * spd + phase * 1.7, TWO_PI))), 10.0);
                    float lookY = sin(fmod(t * 0.95 * spd + phase, TWO_PI)) * 0.36 * (1.0 - dabble);
                    applyNeckHeadLook(p, n, pivot, lookY * w, -0.62 * dabble * w);
                } else if (chan < -1.5 && chan > -2.5) {
                    p.y += sin(fmod(t * 2.6 * spd + phase, TWO_PI)) * 0.014 * w;
                }
            } else if (sKind == 1) {
                // River Otter: sinuous aquatic undulation, sweeping rudder tail & C1-smooth playful porpoising arch!
                float swimWave = fmod(t * 5.6 * spd + phase, TWO_PI);
                float halfWave = fmod(t * 2.8 * spd + phase * 0.5, TWO_PI);
                float porpCycle = fract(t * 0.14 * spd + phase * 0.159155);
                if (porpCycle > 0.65) {
                    float uP = (porpCycle - 0.65) / 0.35;
                    float sP = sin(uP * 3.14159265);
                    worldCenter.y += (sP * sP) * 0.065;
                    // Exact derivative of sin^2(pi*u) is proportional to sin(2*pi*u) -> C1-smooth 0 at both boundaries!
                    pitch += sin(uP * TWO_PI) * 0.18;
                }
                if (abs(chan) < 0.5) {
                    p.x += sin(swimWave + w * 1.4) * 0.028;
                    p.y += sin(halfWave + w * 1.8) * 0.016;
                } else if (chan < -1.5 && chan > -2.5) {
                    p.x += sin(swimWave - w * 2.6) * 0.11 * w;
                    p.y += cos(swimWave - w * 2.2) * 0.048 * w;
                } else if (chan > 1.5 && chan < 2.5) {
                    float3 pivot = float3(0.0, 0.22, -0.33);
                    float lookY = sin(fmod(t * 1.35 * spd + phase, TWO_PI)) * 0.34;
                    applyNeckHeadLook(p, n, pivot, lookY * w, 0.08 * w);
                }
            } else if (sKind == 2) {
                // Beaver: steady purposeful swim with subtle broad flat-paddle tail scull!
                if (chan < -1.5 && chan > -2.5) {
                    float scull = fmod(t * 3.4 * spd + phase, TWO_PI);
                    p.x += sin(scull - w * 1.4) * 0.055 * w;
                    p.y += sin(scull * 2.0) * 0.016 * w;
                } else if (chan > 1.5 && chan < 2.5) {
                    float3 pivot = float3(0.0, 0.23, -0.26);
                    float lookY = sin(fmod(t * 0.85 * spd + phase, TWO_PI)) * 0.28;
                    applyNeckHeadLook(p, n, pivot, lookY * w, 0.05 * w);
                }
            } else {
                // Muskrat: brisk waterline swim with signature rapid side-to-side slender rudder-tail whip!
                float whip = fmod(t * 8.4 * spd + phase, TWO_PI);
                if (abs(chan) < 0.5) {
                    p.x += sin(whip) * 0.010;
                } else if (chan < -1.5 && chan > -2.5) {
                    p.x += sin(whip - w * 2.4) * 0.072 * w;
                } else if (chan > 1.5 && chan < 2.5) {
                    float3 pivot = float3(0.0, 0.12, -0.14);
                    float lookY = sin(fmod(t * 1.9 * spd + phase, TWO_PI)) * 0.32;
                    applyNeckHeadLook(p, n, pivot, lookY * w, 0.04 * w);
                }
            }
        } else {
            // Shoreline bank resting / grazing / basking / gnawing (feet planted cleanly!)
            if (sKind == 0) {
                // Shore Canada Goose: peaceful meadow grazing dips & upright sentinel scans
                if (chan > 1.5 && chan < 2.5) {
                    float3 pivot = float3(0.0, 0.33, -0.22);
                    float graze = smoothstep(0.15, 0.72, sin(fmod(t * 0.45 * spd + phase, TWO_PI)));
                    float nibble = sin(fmod(t * 4.8 * spd + phase, TWO_PI)) * 0.07 * graze;
                    float scanY = sin(fmod(t * 1.05 * spd + phase * 1.4, TWO_PI)) * 0.42 * (1.0 - graze);
                    applyNeckHeadLook(p, n, pivot, scanY * w, (-0.92 * graze + nibble) * w);
                } else if (chan < -1.5 && chan > -2.5) {
                    p.y += sin(fmod(t * 1.8 * spd + phase, TWO_PI)) * 0.012 * w;
                }
            } else if (sKind == 1) {
                // Bank-basking River Otter: curious alert scanning & playful tail sway
                if (chan > 1.5 && chan < 2.5) {
                    float3 pivot = float3(0.0, 0.22, -0.33);
                    float lookY = sin(fmod(t * 1.25 * spd + phase, TWO_PI)) * 0.46;
                    float liftP = (0.14 + 0.10 * sin(fmod(t * 0.75 * spd + phase * 1.5, TWO_PI)));
                    applyNeckHeadLook(p, n, pivot, lookY * w, liftP * w);
                } else if (chan < -1.5 && chan > -2.5) {
                    p.x += sin(fmod(t * 2.1 * spd + phase, TWO_PI) - w * 1.3) * 0.065 * w;
                }
            } else if (sKind == 2) {
                // Bank-foraging Beaver: rhythmic gnawing/nibbling dips punctuated by alert pauses
                if (chan > 1.5 && chan < 2.5) {
                    float3 pivot = float3(0.0, 0.23, -0.26);
                    float gnawBout = smoothstep(0.05, 0.60, sin(fmod(t * 0.52 * spd + phase, TWO_PI)));
                    float gnawBob = sin(fmod(t * 5.2 * spd + phase, TWO_PI)) * 0.12 * gnawBout;
                    float scanY = sin(fmod(t * 1.1 * spd + phase, TWO_PI)) * 0.34 * (1.0 - gnawBout);
                    applyNeckHeadLook(p, n, pivot, scanY * w, (-0.28 * gnawBout + gnawBob) * w);
                } else if (chan < -1.5 && chan > -2.5) {
                    p.y += sin(fmod(t * 1.4 * spd + phase, TWO_PI)) * 0.008 * w;
                }
            } else {
                // Bank-edge Muskrat: quick alert twitches & rapid nibbles
                if (chan > 1.5 && chan < 2.5) {
                    float3 pivot = float3(0.0, 0.12, -0.14);
                    float lookY = sin(fmod(t * 2.2 * spd + phase, TWO_PI)) * 0.44;
                    float nibP = -0.18 * smoothstep(0.2, 0.8, sin(fmod(t * 0.85 * spd + phase, TWO_PI)));
                    applyNeckHeadLook(p, n, pivot, lookY * w, nibP * w);
                } else if (chan < -1.5 && chan > -2.5) {
                    p.x += sin(fmod(t * 3.1 * spd + phase, TWO_PI)) * 0.025 * w;
                }
            }
        }
    }

    // Apply banking roll & pitch (primarily for soaring eagles, vultures, flocking birds & pterodactyls)
    if (abs(bankRoll) > 1e-4) {
        float cr = cos(bankRoll), sr = sin(bankRoll);
        p = float3(p.x * cr - p.y * sr, p.x * sr + p.y * cr, p.z);
        n = float3(n.x * cr - n.y * sr, n.x * sr + n.y * cr, n.z);
    }
    if (abs(pitch) > 1e-4) {
        float cp = cos(pitch), sp = sin(pitch);
        p = float3(p.x, p.y * cp - p.z * sp, p.y * sp + p.z * cp);
        n = float3(n.x, n.y * cp - n.z * sp, n.y * sp + n.z * cp);
    }

    // Scale + Yaw into world space
    p *= scale;
    float cy = cos(yaw), sy = sin(yaw);
    float3 rotP = float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy);
    float3 rotN = normalize(float3(n.x * cy - n.z * sy, n.y, n.x * sy + n.z * cy));

    outWorldPos = worldCenter + rotP;
    outWorldNorm = rotN;
    outYaw = yaw;
}

vertex WildlifeOut wildlifeVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device WildlifeInstance* instances [[buffer(2)]],
    const device float4x4* rigBones [[buffer(3)]],
    uint iid [[instance_id]]
) {
    WildlifeInstance inst = instances[iid];
    WildlifeOut out;

    // Instant zero-stutter GPU density & prehistoric toggle filtering!
    int animModeInt = int(round(in.extra.w));
    float density = u.wildlifeParams.x;
    bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
    bool isSkinnedRig = (abs(u.wildlifeParams.z - 4.0) < 0.25);
    bool isDynamicGround = (u.wildlifeParams.z > 2.5 && u.wildlifeParams.z < 4.5);
    bool isPrehistoricGated = (animModeInt != 5 && animModeInt < 8) && !isDynamicGround && (inst.behaviorParams.w > 0.5 && !allowPrehistoric);
    if (inst.behaviorParams.x > density || isPrehistoricGated) {
        out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
        out.worldPos = float3(0);
        out.localPos = float3(0);
        out.worldNormal = float3(0, 1, 0);
        out.color = float4(0);
        out.extra = float4(0);
        out.viewDist = 1e6;
        out.hueShift = 0;
        out.distFade = 0;
        out.animYaw = 0;
        out.isWingSheet = 0;
        return out;
    }

    float3 wPos;
    float3 wNorm;
    float animYaw;
    float wingOpen = 1.0;
    if (isSkinnedRig) {
        float3 p = in.position;
        float3 n = in.normal;
        skinLandAnimalVertex(p, n, in.uv, in.extra.w, rigBones, iid);
        float scale = inst.positionAndScale.w;
        float yaw = inst.motionParams.x;
        p *= scale;
        float cy = cos(yaw), sy = sin(yaw);
        float3 rotP = float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy);
        float3 rotN = normalize(float3(n.x * cy - n.z * sy, n.y, n.x * sy + n.z * cy));
        wPos = inst.positionAndScale.xyz + rotP;
        wNorm = rotN;
        animYaw = yaw;
    } else {
        animateWildlifeVertex(in.position, in.normal, in.uv, in.extra.w, inst, u.cameraPos.w, isDynamicGround, u.wildlifeLegIK, u.wildlifeGaitParams, wPos, wNorm, animYaw, wingOpen);
    }

    wPos += u.modelMatrix[3].xyz;
    float vDist = length(wPos - u.cameraPos.xyz);
    bool isSkyWorld = (int(round(u.forwardDir.w)) == 3);
    float aheadDist = int(round(u.forwardDir.w)) == 2 ? vDist : (inst.motionParams.w - u.rideParams.x);
    float distFade = isSkyWorld
        ? (1.0 - smoothstep(720.0, 960.0, vDist))
        : (1.0 - smoothstep(460.0, 650.0, aheadDist));

    // Identify open single-surface cambered wing/tail sheets on winged birds & pterodactyls
    // so only open sheets flip normals via [[front_facing]], never closed torso/crest/leg tubes or folded wings.
    bool isWingedMode = (animModeInt == 1 || animModeInt == 5 || animModeInt == 6 || animModeInt == 7);
    bool isWing = isWingedMode && (abs(abs(in.uv.x) - 1.0) < 0.15);
    bool isFeatherTail = isWingedMode && (abs(in.uv.x + 2.0) < 0.15) && (in.extra.y > 0.55);

    out.worldPos = wPos;
    out.localPos = in.position;
    out.worldNormal = wNorm;
    out.clipPos = u.viewProjection * float4(wPos, 1.0);
    out.color = in.color;
    out.extra = in.extra;
    out.viewDist = vDist;
    out.hueShift = inst.behaviorParams.y;
    out.distFade = distFade;
    out.animYaw = animYaw;
    out.isWingSheet = ((isWing && wingOpen > 0.10) || isFeatherTail) ? 1.0 : 0.0;
    return out;
}

fragment SceneFragOut wildlifeFragment(
    WildlifeOut in [[stage_in]],
    bool isFrontFacing [[front_facing]],
    constant RideUniforms& u [[buffer(0)]],
    depth2d_array<float> shadowMap [[texture(0)]],
    texture3d<float> skyCloudDeckLightTex [[texture(8)]],
    texture3d<float> skyCloudPuffLightTex [[texture(9)]]
) {
    if (in.distFade <= 0.004) { discard_fragment(); }
    if (in.distFade < 0.995) {
        float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
        if (in.distFade < ign * 0.86 + 0.06) { discard_fragment(); }
    }

    int style = int(round(u.forwardDir.w));
    bool isSkyIslands = (style == 3);
    bool isAlpine = (style == 1) || isSkyIslands;
    float finish = in.extra.y;
    int animMode = int(round(in.extra.w));
    float ao = clamp(in.extra.z, 0.45, 1.08);
    float3 nGeom = normalize(in.worldNormal);
    float3 sunD = normalize(u.sunDir.xyz);
    float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
    float skyWeather = isSkyIslands
        ? evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz)
        : 0.0;
    float3 sunLight = isSkyIslands ? evalSkySunLight(skyWeather) : (isAlpine ? float3(3.35, 3.18, 2.82) : float3(3.25, 2.92, 2.24));
    float3 skyAmbTint = isSkyIslands ? evalSkyAmbientTint(skyWeather) : float3(1.0);

    // Single-sheet soaring wings & eagle tail are wound CCW from above (with setFrontFacing(.counterClockwise)),
    // so hardware [[front_facing]] cleanly identifies dorsal vs. ventral sides with zero mid-triangle seam!
    bool isWingUnderside = (in.isWingSheet > 0.5) && !isFrontFacing;
    if (isWingUnderside) {
        nGeom = -nGeom;
        ao *= 0.84;
    }
    float3 n = nGeom;

    // Object-local coordinates lock procedural hide/fur/feather detail to the animal's anatomy (zero swimming!)
    float3 lp = in.localPos;
    float fwL = max(length(fwidth(lp)), 1e-4);
    float cyYaw = cos(in.animYaw), syYaw = sin(in.animYaw);

    // Organic per-individual coat/hide hue variation & biological countershading
    float3 baseCol = in.color.rgb;
    float colLum = dot(baseCol, float3(0.299, 0.587, 0.114));
    bool isGlossyEye = (finish > 0.85 && colLum < 0.075);
    if (!isGlossyEye) {
        baseCol *= float3(1.0 + in.hueShift * 0.08, 1.0 + in.hueShift * 0.03, 1.0 - in.hueShift * 0.06);
        if (isWingUnderside) {
            baseCol *= 0.88;
        }
    }

    // Offset shadow lookup toward the sun for winged/soaring birds so thin single-sheet wings never
    // self-shadow across coarse cascade texels, while tree/mountain shadows still shade them naturally!
    float shadow;
    if (animMode == 1 || animMode == 7) {
        shadow = sampleShadow(in.worldPos + sunD * 0.90, nGeom, sunD, in.viewDist, u, shadowMap, 0.04);
    } else if (animMode == 5 || animMode == 6) {
        shadow = sampleShadow(in.worldPos + sunD * 0.40, nGeom, sunD, in.viewDist, u, shadowMap, 0.035);
    } else {
        shadow = sampleShadow(in.worldPos, nGeom, sunD, in.viewDist, u, shadowMap, 0.065);
    }
    if (isSkyIslands) {
        shadow *= evalSkyIslandsCloudShadow(in.worldPos, u.cameraPos.w, skyCloudDeckLightTex, skyCloudPuffLightTex);
    }
    float riderShadow = mix(0.40, 1.0, shadow);

    float3 col;
    if (finish > 0.85) {
        if (isGlossyEye) {
            // Wet obsidian eye sphere with crisp HDR corneal sun glint & analytical Sky/Mountain IBL reflection!
            float3 halfVec = normalize(sunD + viewDir);
            float ndv = clamp(dot(n, viewDir), 0.02, 1.0);
            float fres = 0.05 + 0.72 * pow(1.0 - ndv, 4.4);
            float3 envRefl = evalSpecularIBL(reflect(-viewDir, n), 0.04, sunD, isAlpine);
            float ndl = max(0.0, dot(n, sunD)) * riderShadow;
            float glint = pow(max(0.0, dot(n, halfVec)), 140.0) * 1.90 * shadow;
            col = srgbToLinear(baseCol) * (evalDiffuseIBL(n, isAlpine) * skyAmbTint * 0.6 + sunLight * ndl * 0.8) + envRefl * fres + sunLight * glint;
        } else {
            // Antlers, Ibex horns, beaks, claws, hooves, toenails: annular keratin growth rings + weathered tips
            float ringFade = 1.0 - smoothstep(0.015, 0.06, fwL);
            float ringPhase = (lp.y * 28.0 + lp.z * 22.0 + vnoise3(lp * 7.5) * 2.2);
            float ring = 0.5 + 0.5 * sin(ringPhase);
            if (ringFade > 0.02) {
                float dRing = cos(ringPhase) * 0.5 * ringFade;
                float3 gL = float3(0.0, dRing * 28.0, dRing * 22.0) * 0.014;
                float3 gW = float3(gL.x * cyYaw - gL.z * syYaw, gL.y, gL.x * syYaw + gL.z * cyYaw);
                n = normalize(n - (gW - n * dot(gW, n)));
            }
            float3 halfVec = normalize(sunD + viewDir);
            float3 skyAmb = evalDiffuseIBL(n, isAlpine) * skyAmbTint;
            float grain = fbm3(lp * 4.5);
            float ringShade = mix(0.84, 1.08, mix(0.5, ring, ringFade));
            float ndl = max(0.0, dot(n, sunD)) * riderShadow;
            float spec = pow(max(0.0, dot(n, halfVec)), 32.0) * 0.24 * shadow;
            col = srgbToLinear(baseCol * ringShade * (0.88 + 0.22 * grain)) * (skyAmb + sunLight * ndl * 0.94) * ao + sunLight * spec;
        }
    } else if (finish > 0.55) {
        // Avian plumage (Eagles, Ravens, Grouse): scalloped overlapping feather layers + barb bump relief
        float barbFade = 1.0 - smoothstep(0.006, 0.025, fwL);
        float scallopPhase = lp.z * 32.0 + sin(lp.x * 26.0 + lp.y * 14.0) * 1.4;
        float scallop = 0.5 + 0.5 * sin(scallopPhase);
        float fineBarb = (barbFade > 0.02) ? vnoise3(lp * float3(48.0, 24.0, 14.0)) : 0.5;
        if (barbFade > 0.02) {
            float dS = cos(scallopPhase) * 0.5 * barbFade;
            float3 gL = float3(dS * 12.0, dS * 6.0, dS * 32.0) * 0.012;
            float3 gW = float3(gL.x * cyYaw - gL.z * syYaw, gL.y, gL.x * syYaw + gL.z * cyYaw);
            n = normalize(n - (gW - n * dot(gW, n)));
        }
        float3 halfVec = normalize(sunD + viewDir);
        float rim = pow(1.0 - max(0.0, dot(n, viewDir)), 3.0);
        float3 skyAmb = evalDiffuseIBL(n, isAlpine) * skyAmbTint;
        float wrapNdl = clamp((dot(n, sunD) + 0.34) / 1.34, 0.0, 1.0) * riderShadow;
        float spec = pow(max(0.0, dot(n, halfVec)), 28.0) * 0.16 * shadow;
        float plumDetail = mix(1.0, 0.84 + 0.22 * scallop + 0.14 * (fineBarb - 0.5), barbFade);
        float3 featherCol = baseCol * plumDetail;
        col = srgbToLinear(featherCol) * (skyAmb + sunLight * wrapNdl * 0.94) * ao + sunLight * spec + skyAmb * rim * 0.12;
    } else if (finish > 0.20) {
        // DINOSAUR HIDE & PTERODACTYL MEMBRANE (Brachiosaurus, Triceratops, Pterodactyl):
        // Weathered elephantine leather creases + fine cellular pebbled scales + organic mottled hide + matte BRDF!
        float scaleF = (animMode == 4) ? 1.0 : ((animMode == 1) ? 3.2 : 2.1);
        float creaseFade = 1.0 - smoothstep(0.08, 0.30, fwL * scaleF);
        float pebbleFade = 1.0 - smoothstep(0.012, 0.045, fwL * scaleF);

        // 1. Subtle organic branching elephantine skin creases (skipped completely at long range)
        float hCrease = 0.62;
        float3 gradLocal = float3(0.0);
        if (creaseFade > 0.02) {
            hCrease = evalHideCreases(lp, scaleF);
            float eps = 0.065 / scaleF;
            float hx = evalHideCreases(lp + float3(eps, 0.0, 0.0), scaleF);
            float hy = evalHideCreases(lp + float3(0.0, eps, 0.0), scaleF);
            float hz = evalHideCreases(lp + float3(0.0, 0.0, eps), scaleF);
            float3 gCrease = float3(hx - hCrease, hy - hCrease, hz - hCrease) / eps;
            gradLocal += gCrease * (0.11 / scaleF) * creaseFade;
        }

        // 2. Authentic fine pebbled osteoderm scales with analytical 3D bump gradient (band-limited below Nyquist!)
        float scaleH = 0.62;
        float grooveMask = 0.80;
        if (pebbleFade > 0.02) {
            float3 gScale;
            float pebbleFreq = (animMode == 4) ? 6.2 : 5.8;
            evalHideScales3D(lp * (pebbleFreq * scaleF), scaleH, grooveMask, gScale);
            gradLocal += gScale * (0.14 * pebbleFade);
        }

        // Rotate local bump gradient into world space & project cleanly onto tangent plane of nGeom
        float3 gradW = float3(gradLocal.x * cyYaw - gradLocal.z * syYaw, gradLocal.y, gradLocal.x * syYaw + gradLocal.z * cyYaw);
        float3 surfGrad = gradW - nGeom * dot(gradW, nGeom);
        n = normalize(nGeom - surfGrad);

        // 3. Natural biological hide coloration: broad dappled camouflage mottling, warm pale countershaded belly,
        //    subtle recessed crease & scale shading, and dusty earthy lower legs (grounding feet into terrain!)
        float macroPatch = fbm3(lp * (0.42 * scaleF) + float3(3.1, 0.7, 5.4));
        float medMottle  = fbm3(lp * (1.35 * scaleF) + float3(11.2, 4.3, 2.9));
        float fineGrain  = vnoise3(lp * (3.6 * scaleF) + float3(5.7, 2.1, 8.3));
        float dorsalMask = smoothstep(-0.10, 0.58, nGeom.y);
        float bellyMask  = smoothstep(0.18, -0.58, nGeom.y);

        float dapple = smoothstep(0.38, 0.68, macroPatch * 0.62 + medMottle * 0.38);
        float3 darkDapple = baseCol * float3(0.73, 0.72, 0.66);
        float3 warmTan    = baseCol * float3(1.18, 1.13, 1.00) + float3(0.045, 0.035, 0.02);
        float3 hideCol = mix(baseCol, darkDapple, dapple * (0.36 + 0.30 * dorsalMask));
        hideCol = mix(hideCol, warmTan, (1.0 - dapple) * 0.28 * (1.0 - dorsalMask * 0.45));

        // Pale dusty countershaded underbelly
        hideCol = mix(hideCol, hideCol * 1.24 + float3(0.06, 0.05, 0.03), bellyMask * 0.44);

        // Subtle tactile leather crease + pebbled scale shading (organic pachyderm skin, never gravel!)
        float creaseTex = mix(0.89, 1.05, mix(0.62, hCrease, creaseFade));
        float pebbleTex = mix(0.89, 1.05, mix(0.70, grooveMask * 0.65 + scaleH * 0.35, pebbleFade));
        float leatherGrain = mix(1.0, 0.93 + 0.14 * fineGrain, creaseFade);
        hideCol *= creaseTex * pebbleTex * leatherGrain;

        // Ground-contact alpine dust/earth weathering up the lower legs & ankles
        if (animMode == 4 || animMode == 0) {
            float dustH = (animMode == 4) ? 1.85 : 0.72;
            float dustMask = smoothstep(dustH, 0.06, lp.y) * (0.42 + 0.58 * medMottle);
            float3 dustCol = isAlpine ? float3(0.46, 0.43, 0.36) : float3(0.38, 0.34, 0.26);
            hideCol = mix(hideCol, dustCol, dustMask * 0.44);
        }

        // 4. Dry matte weathered-leather shading in linear HDR (eliminates plastic sheen!)
        float3 halfVec = normalize(sunD + viewDir);
        float rim = pow(1.0 - max(0.0, dot(n, viewDir)), 3.5);
        float3 skyAmb = evalDiffuseIBL(n, isAlpine) * skyAmbTint;
        float rawNdl = dot(n, sunD);
        float wrapNdl = clamp((rawNdl + 0.26) / 1.26, 0.0, 1.0) * riderShadow;
        float leatherSpec = pow(max(0.0, dot(n, halfVec)), 10.0) * 0.032 * (0.45 + 0.55 * scaleH) * shadow;
        float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.5) * 0.36 * shadow;
        float3 sssWing = (animMode == 1) ? (float3(0.28, 0.09, 0.025) * backLit * sunLight) : float3(0.0);
        float3 dustRim = mix(skyAmb, sunLight * 0.30, 0.35) * rim * 0.08;
        col = srgbToLinear(hideCol) * (skyAmb * 1.04 + sunLight * wrapNdl * 0.98) * ao + sunLight * leatherSpec + sssWing + dustRim;
    } else {
        // MAMMALIAN FUR / COAT:
        // - Sleek short coat (`finish <= 0.04`: Red Deer Stag, Alpine Ibex): directional hair tufts + dorsal countershading.
        // - Shaggy grizzly coat (`0.04 < finish <= 0.12`: Brown Bear): adds fast 2-octave shaggy lock clumps & sunlit silver-tip highlights!
        // - Wet semi-aquatic coat (`finish > 0.12`: River Otter, Beaver, Muskrat): glossy water-sheen specular + cool sky Fresnel!
        bool isWetFur = (finish > 0.12);
        bool isShaggyBear = (finish > 0.04 && !isWetFur);
        float shagFade = isShaggyBear ? (1.0 - smoothstep(0.020, 0.075, fwL)) : 0.0;
        float furFade  = 1.0 - smoothstep(0.008, 0.032, fwL);
        float3 furP  = float3(lp.x * 18.0, lp.y * 8.5 + lp.z * 3.5, lp.z * 16.0);
        float shagClump = 0.5;
        float tuft      = (furFade > 0.02) ? vnoise3(furP) : 0.5;
        float macroCoat = fbm3(lp * 2.4 + float3(2.3, 1.1, 4.7));
        float3 gL = float3(0.0);
        if (shagFade > 0.02) {
            float3 shagP = float3(lp.x * 7.2, lp.y * 4.2 + lp.z * 2.4, lp.z * 7.2);
            shagClump = fbm3Fast2(shagP);
            float es = 0.045;
            float sx = fbm3Fast2(shagP + float3(es * 7.2, 0.0, 0.0));
            float sy = fbm3Fast2(shagP + float3(0.0, es * 4.2, 0.0));
            float sz = fbm3Fast2(shagP + float3(0.0, es * 2.4, es * 7.2));
            gL += float3(sx - shagClump, sy - shagClump, sz - shagClump) / es * (0.065 * shagFade);
        }
        if (furFade > 0.02) {
            float e = 0.022;
            float tx = vnoise3(furP + float3(e * 18.0, 0.0, 0.0));
            float ty = vnoise3(furP + float3(0.0, e * 8.5, 0.0));
            float tz = vnoise3(furP + float3(0.0, e * 3.5, e * 16.0));
            gL += float3(tx - tuft, ty - tuft, tz - tuft) / e * ((isWetFur ? 0.024 : 0.048) * furFade);
        }
        if (shagFade > 0.02 || furFade > 0.02) {
            float3 gW = float3(gL.x * cyYaw - gL.z * syYaw, gL.y, gL.x * syYaw + gL.z * cyYaw);
            n = normalize(nGeom - (gW - nGeom * dot(gW, nGeom)));
        }
        float bellyMask = smoothstep(0.15, -0.62, nGeom.y);
        float dorsalMask = smoothstep(0.05, 0.72, nGeom.y);
        float3 furCol = baseCol * mix(0.84, 1.14, macroCoat);
        if (isShaggyBear) {
            // Sunlit silver-tip guard-hair highlights along dorsal tufts + deep shaggy lock shading
            float silverTip = smoothstep(0.54, 0.78, shagClump) * dorsalMask * shagFade;
            furCol = mix(furCol, furCol * 1.22 + float3(0.05, 0.04, 0.025), silverTip * 0.42);
            furCol *= mix(1.0, 0.84 + 0.32 * shagClump, shagFade * 0.65);
        } else if (isWetFur) {
            // Sleek damp semi-aquatic guard hairs darken slightly along the wet dorsal back
            furCol *= mix(1.0, 0.82, dorsalMask * 0.40);
        } else {
            // Sleek cervids & alpine ungulates keep darker dorsal countershading
            furCol *= mix(1.0, 0.84, dorsalMask * 0.45);
        }
        furCol = mix(furCol, furCol * 1.20 + float3(0.04, 0.03, 0.02), bellyMask * 0.32);
        furCol *= mix(1.0, 0.84 + 0.32 * tuft, furFade * (isWetFur ? 0.45 : 0.75));

        // Dusty lower legs / paws (skipped for wet semi-aquatic mammals!)
        if (!isWetFur) {
            float pawDust = smoothstep(0.32, 0.02, lp.y) * (0.4 + 0.6 * macroCoat);
            furCol = mix(furCol, float3(0.32, 0.27, 0.22), pawDust * 0.28);
        }

        float rim = pow(1.0 - max(0.0, dot(n, viewDir)), 2.5);
        float3 skyAmb = evalDiffuseIBL(n, isAlpine) * skyAmbTint;
        float wrapNdl = clamp((dot(n, sunD) + 0.42) / 1.42, 0.0, 1.0) * riderShadow;
        float rimGain = isShaggyBear ? 0.34 : (isWetFur ? 0.22 : 0.28);
        float3 furRim = mix(skyAmb, sunLight * 0.38, isShaggyBear ? 0.60 : 0.50) * rim * rimGain * (0.50 + 0.50 * shadow);
        float3 wetSheen = float3(0.0);
        if (isWetFur) {
            float3 halfVec = normalize(sunD + viewDir);
            float ndv = clamp(dot(n, viewDir), 0.02, 1.0);
            float wetSpec = pow(max(0.0, dot(n, halfVec)), 46.0) * 0.38 * shadow;
            float wetFres = (0.04 + 0.26 * pow(1.0 - ndv, 3.8)) * (0.45 + 0.55 * dorsalMask);
            float3 envRefl = evalSpecularIBL(reflect(-viewDir, n), 0.24, sunD, isAlpine);
            wetSheen = sunLight * wetSpec + envRefl * wetFres;
        }
        col = srgbToLinear(furCol) * (skyAmb * (isShaggyBear ? 1.28 : 1.18) + sunLight * wrapNdl * 0.98) * ao + furRim + wetSheen;
    }

    if (style == 3) {
        col = skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, skyWeather);
    } else if (isAlpine) {
        col = alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
    } else {
        col = naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, style == 2, u.riverFloorProfile, u.cameraPos.w, in.clipPos.xy);
    }
    SceneFragOut out;
    out.color = float4(col, 1.0);
    out.waterMask = 0.0;
    return out;
}

vertex ShadowWorldOut shadowWildlifeVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device WildlifeInstance* instances [[buffer(2)]],
    const device float4x4* rigBones [[buffer(3)]],
    uint iid [[instance_id]]
) {
    WildlifeInstance inst = instances[iid];
    ShadowWorldOut out;
    int animModeInt = int(round(in.extra.w));
    float density = u.wildlifeParams.x;
    bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
    bool isSkinnedRig = (abs(u.wildlifeParams.z - 4.0) < 0.25);
    bool isDynamicGround = (u.wildlifeParams.z > 2.5 && u.wildlifeParams.z < 4.5);
    bool isPrehistoricGated = (animModeInt != 5 && animModeInt < 8) && !isDynamicGround && (inst.behaviorParams.w > 0.5 && !allowPrehistoric);
    if (inst.behaviorParams.x > density || isPrehistoricGated) {
        out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
        return out;
    }

    float3 wPos;
    float3 wNorm;
    float animYaw;
    float wingOpen = 1.0;
    if (isSkinnedRig) {
        float3 p = in.position;
        float3 n = in.normal;
        skinLandAnimalVertex(p, n, in.uv, in.extra.w, rigBones, iid);
        float scale = inst.positionAndScale.w;
        float yaw = inst.motionParams.x;
        p *= scale;
        float cy = cos(yaw), sy = sin(yaw);
        float3 rotP = float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy);
        wPos = inst.positionAndScale.xyz + rotP;
    } else {
        animateWildlifeVertex(in.position, in.normal, in.uv, in.extra.w, inst, u.cameraPos.w, isDynamicGround, u.wildlifeLegIK, u.wildlifeGaitParams, wPos, wNorm, animYaw, wingOpen);
    }
    wPos += u.modelMatrix[3].xyz;
    out.clipPos = u.lightViewProjection * float4(wPos, 1.0);
    return out;
}
