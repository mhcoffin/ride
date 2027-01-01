// MARK: - USDZ / glTF 2.0 External PBR Asset Pass (Cook-Torrance GGX + Tangent Normal Maps + IBL + 3-Cascade CSM)

struct PBRAssetVertexIn {
    float3 position [[attribute(0)]];
    float3 normal   [[attribute(1)]];
    float4 tangent  [[attribute(2)]];
    float4 color    [[attribute(3)]];
    float2 uv       [[attribute(4)]];
};

struct PBRMaterialUniforms {
    float4 baseColorFactor;   // linear RGBA
    float4 emissiveAndAlpha;  // rgb = linear emissive, w = alphaCutoff (< 0 means opaque)
    float4 pbrParams;         // x = metallic, y = roughness, z = normalScale, w = occlusionStrength
    float4 flags;             // x = hasNormalMap, y = hasMetallicRoughnessMap, z = doubleSided, w = hueVariation
};

struct PBRAssetOut {
    float4 clipPos [[position]];
    float3 worldPos;
    float3 worldNormal;
    float3 worldTangent;
    float tangentSign;
    float4 color;
    float2 uv;
    float viewDist;
    float hueShift;
    float distFade;
};

struct ShadowPBRAssetOut {
    float4 clipPos [[position]];
    float2 uv;
    float colorAlpha;
};

inline void evalPBRWildlifeRigidPose(
    WildlifeInstance inst,
    int pbrAnimKind,
    float t,
    thread float3& outCenter,
    thread float& outYaw,
    thread float& outRoll,
    thread float& outPitch
) {
    const float TWO_PI = 6.283185307;
    float baseYaw = inst.motionParams.x;
    float orbitOrWalk = inst.motionParams.y;
    float phase = inst.motionParams.z;
    float speed = inst.behaviorParams.z;

    outCenter = inst.positionAndScale.xyz;
    outYaw = baseYaw;
    outRoll = 0.0;
    outPitch = 0.0;

    if (pbrAnimKind == 1) {
        // Dynamic CPU-simulated flocking corvid (crow / jay): live position, pitch & bankRoll already computed on CPU!
        outPitch = orbitOrWalk;
        outRoll = speed;
    } else if (pbrAnimKind == 3 || pbrAnimKind == 4) {
        // Dynamic CPU-simulated terrain-walking/running ground animal (Brachiosaurus, Triceratops, Stag, Bear, Ibex, Grouse):
        // live grounded 3D position, heading & terrain slope pitch already computed on CPU!
        outPitch = orbitOrWalk;
        float gaitBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
        float runBlend  = clamp(inst.poseParams.z, 0.0, 1.0);
        if (gaitBlend > 0.01) {
            outCenter.y += abs(sin(phase)) * (0.035 + 0.085 * runBlend) * gaitBlend;
            outPitch += sin(phase) * 0.07 * runBlend;
        }
    } else if (pbrAnimKind == 2) {
        // Small songbird (bluebird / wren): perched hops + periodic undulating flit-arcs (never walks ovals in mid-air!)
        float flitAmp = max(0.0, orbitOrWalk);
        float cycleT = fract(t * (0.14 * max(0.3, speed)) + phase * 0.159155);
        float flitU = clamp((cycleT - 0.62) / 0.38, 0.0, 1.0);
        float inFlight = (flitAmp > 0.3) ? (smoothstep(0.0, 0.07, flitU) * (1.0 - smoothstep(0.93, 1.0, flitU))) : 0.0;
        if (inFlight > 0.001) {
            float ang = flitU * TWO_PI;
            float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
            float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
            outCenter.xz += fwdBase * ((1.0 - cos(ang)) * 0.50 * flitAmp) + rightBase * (sin(ang) * 0.42 * flitAmp);
            outCenter.y += sin(flitU * 3.14159265) * (0.95 + 0.24 * flitAmp) + sin(flitU * 18.84955) * 0.12 * inFlight;
            float2 velXZ = fwdBase * (sin(ang) * 0.50 * flitAmp) + rightBase * (cos(ang) * 0.42 * flitAmp);
            float horizSpd = length(velXZ);
            if (horizSpd > 0.05) {
                outYaw = atan2(velXZ.x, -velXZ.y);
            }
            float dy = cos(flitU * 3.14159265) * (0.48 + 0.12 * flitAmp);
            outPitch = clamp(atan2(dy, max(0.4, horizSpd)), -0.45, 0.50) * inFlight;
            outRoll = -0.26 * inFlight;
        } else {
            outCenter.y += pow(max(0.0, sin(fmod(t * 2.1 * max(0.3, speed) + phase, TWO_PI))), 10.0) * 0.042;
        }
    } else if (pbrAnimKind == 5) {
        // Shore & wading birds (Heron / Ibis): stationary stalking/probing at verified shallow water edge
    } else if (pbrAnimKind == 6) {
        // Water swimmers & bank-resting wildlife (Goose / Otter / Beaver / Muskrat)
        bool inWater = (inst.poseParams.y > 0.5);
        if (inWater) {
            int sKind = int(round(inst.poseParams.x));
            float spd = max(0.45, speed);
            if (orbitOrWalk > 0.15) {
                float a = orbitOrWalk;
                float b = max(0.35, (inst.poseParams.w > 0.10) ? inst.poseParams.w : (a * 0.42));
                float swimSpd = ((sKind == 1) ? 1.30 : ((sKind == 0) ? 0.50 : ((sKind == 2) ? 0.60 : 0.56))) * spd;
                float perim = max(2.0, 3.14159265 * (a + b));
                float ang = fmod(t * (swimSpd * TWO_PI / perim) + phase, TWO_PI);
                float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
                float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
                float fwdOff = cos(ang) * a;
                outCenter.xz += fwdBase * fwdOff + rightBase * (sin(ang) * b);
                outCenter.y -= fwdOff * inst.behaviorParams.w;
                float dfwd = -sin(ang) * a;
                float2 velXZ = fwdBase * dfwd + rightBase * (cos(ang) * b);
                float horizLen = max(0.05, length(velXZ));
                outYaw = atan2(velXZ.x, -velXZ.y);
                outPitch = clamp(atan2(-dfwd * inst.behaviorParams.w, horizLen), -0.22, 0.22);
            }
            outCenter.y += sin(fmod(t * 2.3 * spd + phase, TWO_PI)) * ((sKind == 0) ? 0.015 : 0.011);
        }
    } else if (orbitOrWalk > 12.0) {
        // Soaring thermal flyer (eagle / pterodactyl / vulture)
        float ang = fmod(t * 0.34 * speed + phase, TWO_PI);
        outCenter.x += cos(ang) * orbitOrWalk;
        outCenter.z += sin(ang) * orbitOrWalk;
        outCenter.y += sin(fmod(ang * 2.0 + phase, TWO_PI)) * 1.4;
        outYaw = atan2(-sin(ang), -cos(ang));
        outRoll = 0.24;
    } else if (orbitOrWalk > 0.15) {
        // Walking animal strolling along its smooth contour oval
        float L = orbitOrWalk;
        float W = orbitOrWalk * 0.28;
        float walkSpeed = 1.05 * speed;
        float loopOmega = walkSpeed / max(1.2, L);
        float ang = fmod(t * loopOmega + phase, TWO_PI);
        float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
        float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
        outCenter.xz += fwdBase * (cos(ang) * L) + rightBase * (sin(ang) * W);
        float2 velXZ = fwdBase * (-sin(ang) * L) + rightBase * (cos(ang) * W);
        outYaw = atan2(velXZ.x, -velXZ.y);
        outCenter.y += abs(sin(fmod(t * 2.6 * speed + phase, TWO_PI))) * 0.035;
    }
}

vertex PBRAssetOut pbrStaticVertex(PBRAssetVertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
    PBRAssetOut out;
    float4 wp = u.modelMatrix * float4(in.position, 1.0);
    float3x3 m3 = float3x3(u.modelMatrix[0].xyz, u.modelMatrix[1].xyz, u.modelMatrix[2].xyz);
    out.worldPos = wp.xyz;
    out.worldNormal = normalize(m3 * in.normal);
    out.worldTangent = normalize(m3 * in.tangent.xyz);
    out.tangentSign = in.tangent.w;
    out.clipPos = u.viewProjection * wp;
    out.color = in.color;
    out.uv = in.uv;
    out.viewDist = length(wp.xyz - u.cameraPos.xyz);
    out.hueShift = 0.0;
    out.distFade = 1.0;
    return out;
}

vertex ShadowPBRAssetOut shadowPBRStaticVertex(PBRAssetVertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
    ShadowPBRAssetOut out;
    float4 wp = u.modelMatrix * float4(in.position, 1.0);
    out.clipPos = u.lightViewProjection * wp;
    out.uv = in.uv;
    out.colorAlpha = in.color.a;
    return out;
}

vertex PBRAssetOut pbrNatureVertex(
    PBRAssetVertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device NatureInstance* instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    NatureInstance inst = instances[iid];
    float3 instPos = inst.positionAndScale.xyz;
    float scale = inst.positionAndScale.w;
    float yaw = inst.params.x;
    float hueShift = inst.params.y;
    float phase = inst.params.z;

    float c = cos(yaw);
    float s = sin(yaw);
    float3 p = in.position * scale;
    float3 rotPos = float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c);
    float3 worldPos = instPos + rotPos + u.modelMatrix[3].xyz;

    // Subtle wind breeze sway proportional to height above root (uses canonical instPos for seamless wrap!)
    float t = u.cameraPos.w;
    float swayH = clamp(in.position.y * 0.08, 0.0, 1.0);
    float breeze = sin(t * 1.15 + instPos.x * 0.09 + instPos.z * 0.07 + phase) * 0.07 * scale * swayH * swayH;
    worldPos.x += breeze;
    worldPos.z += breeze * 0.55;

    float3 rn = float3(in.normal.x * c - in.normal.z * s, in.normal.y, in.normal.x * s + in.normal.z * c);
    float3 rt = float3(in.tangent.x * c - in.tangent.z * s, in.tangent.y, in.tangent.x * s + in.tangent.z * c);

    float vDist = length(worldPos - u.cameraPos.xyz);
    bool isSkyPBR = (int(round(u.forwardDir.w)) == 3);
    float skyFadeStart = (u.wildlifeGaitParams.x > 1.0) ? u.wildlifeGaitParams.x : 1800.0;
    float skyFadeEnd   = (u.wildlifeGaitParams.y > skyFadeStart) ? u.wildlifeGaitParams.y : 2150.0;
    float distFade = isSkyPBR
        ? (1.0 - smoothstep(skyFadeStart, skyFadeEnd, vDist))
        : (1.0 - smoothstep(540.0, 680.0, vDist));

    PBRAssetOut out;
    out.clipPos = u.viewProjection * float4(worldPos, 1.0);
    out.worldPos = worldPos;
    out.worldNormal = normalize(rn);
    out.worldTangent = normalize(rt);
    out.tangentSign = in.tangent.w;
    out.color = in.color;
    out.uv = in.uv;
    out.viewDist = vDist;
    out.hueShift = hueShift;
    out.distFade = distFade;
    return out;
}

vertex ShadowPBRAssetOut shadowPBRNatureVertex(
    PBRAssetVertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device NatureInstance* instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    NatureInstance inst = instances[iid];
    float3 instPos = inst.positionAndScale.xyz;
    float scale = inst.positionAndScale.w;
    float yaw = inst.params.x;
    float phase = inst.params.z;

    float c = cos(yaw);
    float s = sin(yaw);
    float3 p = in.position * scale;
    float3 worldPos = instPos + float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c) + u.modelMatrix[3].xyz;

    float t = u.cameraPos.w;
    float swayH = clamp(in.position.y * 0.08, 0.0, 1.0);
    float breeze = sin(t * 1.15 + instPos.x * 0.09 + instPos.z * 0.07 + phase) * 0.07 * scale * swayH * swayH;
    worldPos.x += breeze;
    worldPos.z += breeze * 0.55;

    ShadowPBRAssetOut out;
    out.clipPos = u.lightViewProjection * float4(worldPos, 1.0);
    out.uv = in.uv;
    out.colorAlpha = in.color.a;
    return out;
}

vertex PBRAssetOut pbrWildlifeVertex(
    PBRAssetVertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device WildlifeInstance* instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    WildlifeInstance inst = instances[iid];
    PBRAssetOut out;
    float density = u.wildlifeParams.x;
    bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
    int pbrAnimKind = int(round(u.wildlifeParams.z));
    bool isPrehistoricGated = (pbrAnimKind != 1) && (pbrAnimKind != 3) && (pbrAnimKind != 4) && (pbrAnimKind != 5) && (pbrAnimKind != 6) && (inst.behaviorParams.w > 0.5 && !allowPrehistoric);
    if (inst.behaviorParams.x > density || isPrehistoricGated) {
        out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
        out.worldPos = float3(0);
        out.worldNormal = float3(0, 1, 0);
        out.worldTangent = float3(1, 0, 0);
        out.tangentSign = 1.0;
        out.color = float4(1);
        out.uv = float2(0);
        out.viewDist = 1e6;
        out.hueShift = 0.0;
        out.distFade = 0.0;
        return out;
    }

    float3 center;
    float yaw;
    float roll;
    float pitch;
    evalPBRWildlifeRigidPose(inst, pbrAnimKind, u.cameraPos.w, center, yaw, roll, pitch);
    float scale = inst.positionAndScale.w;

    float cr = cos(roll), sr = sin(roll);
    float3 p = in.position * scale;
    p = float3(p.x * cr - p.y * sr, p.x * sr + p.y * cr, p.z);
    float3 nL = float3(in.normal.x * cr - in.normal.y * sr, in.normal.x * sr + in.normal.y * cr, in.normal.z);
    float3 tL = float3(in.tangent.x * cr - in.tangent.y * sr, in.tangent.x * sr + in.tangent.y * cr, in.tangent.z);

    if (abs(pitch) > 1e-4) {
        float cp = cos(pitch), sp = sin(pitch);
        p  = float3(p.x,  p.y  * cp - p.z  * sp, p.y  * sp + p.z  * cp);
        nL = float3(nL.x, nL.y * cp - nL.z * sp, nL.y * sp + nL.z * cp);
        tL = float3(tL.x, tL.y * cp - tL.z * sp, tL.y * sp + tL.z * cp);
    }

    float cy = cos(yaw), sy = sin(yaw);
    float3 worldPos = center + float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy) + u.modelMatrix[3].xyz;
    float3 wn = float3(nL.x * cy - nL.z * sy, nL.y, nL.x * sy + nL.z * cy);
    float3 wt = float3(tL.x * cy - tL.z * sy, tL.y, tL.x * sy + tL.z * cy);

    float vDist = length(worldPos - u.cameraPos.xyz);
    bool isSkyPBRW = (int(round(u.forwardDir.w)) == 3);
    float distFade = isSkyPBRW
        ? (1.0 - smoothstep(720.0, 960.0, vDist))
        : (1.0 - smoothstep(460.0, 620.0, vDist));

    out.clipPos = u.viewProjection * float4(worldPos, 1.0);
    out.worldPos = worldPos;
    out.worldNormal = normalize(wn);
    out.worldTangent = normalize(wt);
    out.tangentSign = in.tangent.w;
    out.color = in.color;
    out.uv = in.uv;
    out.viewDist = vDist;
    out.hueShift = inst.behaviorParams.y;
    out.distFade = distFade;
    return out;
}

vertex ShadowPBRAssetOut shadowPBRWildlifeVertex(
    PBRAssetVertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device WildlifeInstance* instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    WildlifeInstance inst = instances[iid];
    ShadowPBRAssetOut out;
    float density = u.wildlifeParams.x;
    bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
    int pbrAnimKind = int(round(u.wildlifeParams.z));
    bool isPrehistoricGated = (pbrAnimKind != 1) && (pbrAnimKind != 3) && (pbrAnimKind != 4) && (pbrAnimKind != 5) && (pbrAnimKind != 6) && (inst.behaviorParams.w > 0.5 && !allowPrehistoric);
    if (inst.behaviorParams.x > density || isPrehistoricGated) {
        out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
        out.uv = float2(0);
        out.colorAlpha = 1.0;
        return out;
    }
    float3 center;
    float yaw;
    float roll;
    float pitch;
    evalPBRWildlifeRigidPose(inst, pbrAnimKind, u.cameraPos.w, center, yaw, roll, pitch);
    float scale = inst.positionAndScale.w;
    float cr = cos(roll), sr = sin(roll);
    float3 p = in.position * scale;
    p = float3(p.x * cr - p.y * sr, p.x * sr + p.y * cr, p.z);
    if (abs(pitch) > 1e-4) {
        float cp = cos(pitch), sp = sin(pitch);
        p = float3(p.x, p.y * cp - p.z * sp, p.y * sp + p.z * cp);
    }
    float cy = cos(yaw), sy = sin(yaw);
    float3 worldPos = center + float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy) + u.modelMatrix[3].xyz;
    out.clipPos = u.lightViewProjection * float4(worldPos, 1.0);
    out.uv = in.uv;
    out.colorAlpha = in.color.a;
    return out;
}

fragment void shadowPBRAssetMaskFragment(
    ShadowPBRAssetOut in [[stage_in]],
    constant PBRMaterialUniforms& mat [[buffer(1)]],
    texture2d<float> baseColorTex [[texture(1)]]
) {
    constexpr sampler maskSamp(coord::normalized, filter::linear, mip_filter::linear, address::repeat);
    float alpha = baseColorTex.sample(maskSamp, in.uv).a * mat.baseColorFactor.a * in.colorAlpha;
    if (mat.emissiveAndAlpha.w >= 0.0 && alpha < mat.emissiveAndAlpha.w) {
        discard_fragment();
    }
}

// Physical Linear HDR Cook-Torrance GGX PBR Fragment Shader (matches Ride's HDR + 3-Cascade CSM + IBL exposure!)
fragment SceneFragOut pbrAssetFragment(
    PBRAssetOut in [[stage_in]],
    bool isFrontFacing [[front_facing]],
    constant RideUniforms& u [[buffer(0)]],
    constant PBRMaterialUniforms& mat [[buffer(1)]],
    depth2d_array<float> shadowMap [[texture(0)]],
    texture2d<float> baseColorTex [[texture(1)]],
    texture2d<float> normalTex [[texture(2)]],
    texture2d<float> metallicRoughnessTex [[texture(3)]],
    texture2d<float> occlusionTex [[texture(4)]],
    texture2d<float> emissiveTex [[texture(5)]],
    texture3d<float> skyCloudDeckLightTex [[texture(8)]],
    texture3d<float> skyCloudPuffLightTex [[texture(9)]]
) {
    float fade = clamp(in.distFade, 0.0, 1.0);
    if (fade <= 0.004) { discard_fragment(); }
    if (fade < 0.995) {
        float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
        if (fade < ign * 0.86 + 0.06) { discard_fragment(); }
    }

    constexpr sampler pbrSamp(
        coord::normalized,
        filter::linear,
        mip_filter::linear,
        max_anisotropy(8),
        address::repeat
    );

    float4 baseSample = baseColorTex.sample(pbrSamp, in.uv) * mat.baseColorFactor * in.color;
    if (mat.emissiveAndAlpha.w >= 0.0 && baseSample.a < mat.emissiveAndAlpha.w) {
        discard_fragment();
    }

    float3 albedo = max(baseSample.rgb, float3(0.0));
    // Subtle per-instance natural hue variation so repeated USDZ/glTF trees or wildlife look organic
    float hueAmt = mat.flags.w * in.hueShift;
    if (abs(hueAmt) > 0.001) {
        albedo *= max(float3(0.65), float3(1.0 + hueAmt * 0.55, 1.0 + hueAmt * 0.25, 1.0 - hueAmt * 0.45));
    }

    float faceSign = (!isFrontFacing && mat.flags.z > 0.5) ? -1.0 : 1.0;
    float3 N = normalize(in.worldNormal) * faceSign;
    float3 geomN = N;

    // Tangent-space normal mapping (Gram-Schmidt orthonormalized TBN with handedness sign; flip T & N on backfaces)
    if (mat.flags.x > 0.5) {
        float3 T = (in.worldTangent * faceSign) - N * dot(in.worldTangent * faceSign, N);
        float tLenSq = dot(T, T);
        if (tLenSq > 1e-6) {
            T *= rsqrt(tLenSq);
            float3 B = cross(N, T) * (in.tangentSign >= 0.0 ? 1.0 : -1.0) * faceSign;
            float3 tsN = normalTex.sample(pbrSamp, in.uv).xyz * 2.0 - 1.0;
            tsN.xy *= mat.pbrParams.z;
            N = normalize(T * tsN.x + B * tsN.y + N * tsN.z);
        }
    }

    float4 mrSample = metallicRoughnessTex.sample(pbrSamp, in.uv);
    float metallic  = clamp(mat.pbrParams.x * (mat.flags.y > 0.5 ? mrSample.b : 1.0), 0.0, 1.0);
    float roughness = clamp(mat.pbrParams.y * (mat.flags.y > 0.5 ? mrSample.g : 1.0), 0.045, 1.0);
    float ao = mix(1.0, occlusionTex.sample(pbrSamp, in.uv).r, mat.pbrParams.w);
    float3 emissive = emissiveTex.sample(pbrSamp, in.uv).rgb * mat.emissiveAndAlpha.rgb;

    int style = int(round(u.forwardDir.w));
    bool isSkyIslands = (style == 3);
    bool isAlpine = (style == 1) || isSkyIslands;
    float3 sunD = normalize(u.sunDir.xyz);
    float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
    float skyWeather = isSkyIslands
        ? evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz)
        : 0.0;
    float3 sunLight = isSkyIslands ? evalSkySunLight(skyWeather) : (isAlpine ? float3(3.35, 3.18, 2.82) : float3(3.25, 2.92, 2.24));
    float3 skyAmbTint = isSkyIslands ? evalSkyAmbientTint(skyWeather) : float3(1.0);
    float shadow = sampleShadow(in.worldPos, geomN, sunD, in.viewDist, u, shadowMap, 0.052);
    if (isSkyIslands) {
        shadow *= evalSkyIslandsCloudShadow(in.worldPos, u.cameraPos.w, skyCloudDeckLightTex, skyCloudPuffLightTex);
    }

    // Cook-Torrance GGX Direct Sun BRDF (calibrated to match Ride's linear HDR irradiance scale!)
    float ndl = max(0.0, dot(N, sunD));
    float ndv = clamp(dot(N, viewDir), 0.004, 1.0);
    float3 H = sunD + viewDir;
    float hLenSq = dot(H, H);
    H = (hLenSq > 1e-6) ? (H * rsqrt(hLenSq)) : N;
    float ndh = max(0.0, dot(N, H));
    float vdh = clamp(dot(viewDir, H), 0.0, 1.0);

    float3 F0 = mix(float3(0.04), albedo, metallic);
    float a = roughness * roughness;
    float a2 = a * a;
    float dDenom = ndh * ndh * (a2 - 1.0) + 1.0;
    float D = a2 / max(3.14159265 * dDenom * dDenom, 1e-4);

    float k = (roughness + 1.0);
    k = (k * k) * 0.125;
    float gV = ndv / (ndv * (1.0 - k) + k);
    float gL = ndl / (ndl * (1.0 - k) + k);
    float G = gV * gL;

    float3 F = F0 + (1.0 - F0) * pow(max(0.0, 1.0 - vdh), 5.0);
    float3 specDirect = (D * G * F) / max(4.0 * ndv * ndl, 1e-4);
    float3 kD = (1.0 - F) * (1.0 - metallic);
    float3 direct = (kD * albedo + specDirect * 3.14159265) * sunLight * ndl * shadow;

    // Analytical Linear Hemispherical Diffuse & Roughness-Filtered Specular Sky/Mountain IBL
    float3 F_ibl = F0 + (max(float3(1.0 - roughness), F0) - F0) * pow(max(0.0, 1.0 - ndv), 5.0);
    float3 kD_ibl = (1.0 - F_ibl) * (1.0 - metallic);
    float3 diffuseIBL = kD_ibl * albedo * (evalDiffuseIBL(N, isAlpine) * skyAmbTint) * ao;
    float3 reflDir = reflect(-viewDir, N);
    float3 specIBL = evalSpecularIBL(reflDir, roughness, sunD, isAlpine) * F_ibl * mix(0.45, 1.0, ao) * mix(0.55, 1.0, shadow);

    float3 col = diffuseIBL + specIBL + direct + emissive;
    col = (style == 3)
        ? skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, skyWeather)
        : (isAlpine
            ? alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD)
            : naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, style == 2, u.riverFloorProfile, u.cameraPos.w, in.clipPos.xy));

    SceneFragOut out;
    out.color = float4(col, (mat.emissiveAndAlpha.w >= 0.0) ? baseSample.a : 1.0);
    out.waterMask = 0.0;
    return out;
}
