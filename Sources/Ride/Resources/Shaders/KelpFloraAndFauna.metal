// MARK: - Kelp World Instanced Underwater Flora (Giant Kelp, Bull Kelp, Corals, Sea Fans & Tube Worms)
// Shares exact toroidal swell & manta-wake frond parting between main scene and depth-only shadow passes!

inline float3 evalKelpFloraDeformedWorldPos(
    float3 localPos,
    float2 uv,
    float4 extra,
    NatureInstance inst,
    float4x4 chunkShiftModel,
    float time,
    constant KelpUniforms& ku,
    thread float3& outWorldNormal,
    float3 localNormal
) {
    float radScale = max(0.2, inst.positionAndScale.w);
    float yScale = inst.params.w > 0.01 ? inst.params.w : radScale;
    float yaw = inst.params.x;
    float phase = inst.params.z;
    int kind = int(round(extra.x));

    float cY = cos(yaw), sY = sin(yaw);
    float3 scaled = float3(localPos.x * radScale, localPos.y * yScale, localPos.z * radScale);
    float3 rotPos = float3(scaled.x * cY + scaled.z * sY, scaled.y, -scaled.x * sY + scaled.z * cY);
    float3 rotN = normalize(float3(localNormal.x * cY + localNormal.z * sY, localNormal.y, -localNormal.x * sY + localNormal.z * cY));

    float3 canonBase = inst.positionAndScale.xyz;
    float3 chunkShift = chunkShiftModel[3].xyz;
    float3 worldPos = canonBase + chunkShift + rotPos;

    const float TWO_PI = 6.28318530718;
    const float K0 = TWO_PI / 3200.0;
    float flex = clamp(uv.y, 0.0, 1.0);

    if (kind == 1) {
        // Giant Kelp & Bull Kelp: strictly periodic ocean swell on `canonBase` (zero ±1600 m seam jump, zero 256 s snap!)
        float2 a = canonBase.xz * K0;
        float ph1 = fmod(time * 0.92, TWO_PI);
        float ph1z = fmod(time * 0.78, TWO_PI);
        float ph2 = fmod(time * 1.48, TWO_PI);
        float swellX = sin(ph1 + a.x * 28.0 + a.y * 19.0 + phase + flex * 2.2) * 1.15
                     + sin(ph2 - a.x * 46.0 + a.y * 31.0 + flex * 4.4) * 0.34;
        float swellZ = cos(ph1z - a.x * 22.0 + a.y * 34.0 + phase + flex * 1.9) * 0.95
                     + cos(ph2 + a.x * 38.0 - a.y * 41.0 + flex * 3.8) * 0.28;
        float bend = flex * flex;
        float bladeFlutter = extra.y * 0.16 * sin(fmod(time * 2.6, TWO_PI) + phase + flex * 8.0);
        worldPos.x += (swellX + bladeFlutter) * bend;
        worldPos.z += (swellZ - bladeFlutter * 0.7) * bend;

        // Toroidal manta-wake frond parting via minimum-image `kelpWrapDeltaXZ` (C1-continuous through center, zero 8 cm snap!)
        float2 toFrondXZ = kelpWrapDeltaXZ(canonBase.xz - ku.mantaPosAndSpan.xz);
        float horizDist = length(toFrondXZ);
        float vertDiff = abs(worldPos.y - ku.mantaPosAndSpan.y);
        if (horizDist < 8.0 && vertDiff < 6.0) {
            float hWeight = smoothstep(8.0, 1.2, horizDist);
            float vWeight = smoothstep(6.0, 0.8, vertDiff);
            float centerRamp = smoothstep(0.0, 0.55, horizDist);
            float2 pushDir = horizDist > 1e-4 ? (toFrondXZ / horizDist) : float2(0.0);
            float pushAmp = hWeight * vWeight * centerRamp * (0.28 + 0.72 * bend) * 2.4;
            worldPos.xz += pushDir * pushAmp;
        }

        // Keep swaying upper canopy fronds strictly below sea surface waves
        worldPos.y = min(worldPos.y, ku.waterOptics.x - 1.2);
    } else if (kind == 3) {
        // Gorgonian Sea Fan: gentle current flutter
        float phF = fmod(time * 1.9, TWO_PI);
        float flutter = sin(phF + phase + flex * 3.0) * 0.16 * flex * flex;
        worldPos.x += flutter * cY;
        worldPos.z -= flutter * sY;
    } else if (kind == 4) {
        // Hydrothermal Vent Tube Worms: subtle warm-plume shimmer
        float phW = fmod(time * 2.4, TWO_PI);
        float shim = sin(phW + phase + flex * 4.0) * 0.09 * flex;
        worldPos.x += shim;
        worldPos.z += cos(phW + phase) * 0.07 * flex;
    }

    outWorldNormal = rotN;
    return worldPos;
}

vertex NatureOut kelpFloraVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device NatureInstance* instances [[buffer(2)]],
    constant KelpUniforms& ku [[buffer(3)]],
    uint iid [[instance_id]]
) {
    NatureInstance inst = instances[iid];
    float3 worldNormal;
    float3 worldPos = evalKelpFloraDeformedWorldPos(
        in.position, in.uv, in.extra, inst, u.modelMatrix, u.cameraPos.w, ku, worldNormal, in.normal
    );

    NatureOut out;
    out.clipPos = u.viewProjection * float4(worldPos, 1.0);
    out.worldPos = worldPos;
    out.canonPos = worldPos - u.modelMatrix[3].xyz;
    out.localPos = in.position;
    out.worldNormal = worldNormal;
    out.color = in.color;
    out.uv = in.uv;
    out.extra = in.extra;
    out.viewDist = length(worldPos - u.cameraPos.xyz);
    out.hueShift = inst.params.y;
    out.distFade = 1.0 - smoothstep(205.0, 248.0, out.viewDist);
    return out;
}

vertex float4 kelpFloraShadowVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device NatureInstance* instances [[buffer(2)]],
    constant KelpUniforms& ku [[buffer(3)]],
    uint iid [[instance_id]]
) {
    NatureInstance inst = instances[iid];
    float3 unusedN;
    float3 worldPos = evalKelpFloraDeformedWorldPos(
        in.position, in.uv, in.extra, inst, u.modelMatrix, u.cameraPos.w, ku, unusedN, in.normal
    );
    return u.lightViewProjection * float4(worldPos, 1.0);
}

fragment SceneFragOut kelpFloraFragment(
    NatureOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    constant KelpUniforms& ku [[buffer(1)]],
    depth2d_array<float> shadowMap [[texture(0)]]
) {
    if (in.distFade < 0.01) {
        discard_fragment();
    }
    // IGN stochastic dither fade across 205..248 m (eliminates flat sky-color silhouette cutouts over background reefs!)
    if (in.distFade < 0.995) {
        float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
        if (in.distFade < ign) {
            discard_fragment();
        }
    }

    float3 N = normalize(in.worldNormal);
    float3 sunD = normalize(u.sunDir.xyz);
    float3 V = normalize(u.cameraPos.xyz - in.worldPos);
    float depthM = max(0.0, -in.worldPos.y);
    float time = u.cameraPos.w;
    float effort = clamp(ku.mantaVelAndEffort.w, 0.0, 1.0);
    int kind = int(round(in.extra.x));

    // Only flip normals on open single-sheet kelp blades and sea fans; NEVER invert closed 3D corals, sponges, or tube worms!
    bool isOpenSheet = (kind == 3) || (kind == 1 && in.extra.y > 0.25);
    if (isOpenSheet && dot(N, V) < 0.0) {
        N = -N;
    }

    // Apply subtle per-instance hue/warmth shift in linear space
    float3 baseCol = srgbToLinear(in.color.rgb);
    float hs = in.hueShift;
    float3 shiftMul = float3(1.0 + hs * 0.16, 1.0 + hs * 0.06, 1.0 - hs * 0.14);
    float3 albedo = clamp(baseCol * shiftMul, float3(0.01), float3(1.2));

    float shadow = sampleShadow(in.worldPos, N, sunD, in.viewDist, u, shadowMap, 0.045);
    float3 downwellTrans = exp(-depthM * float3(0.030, 0.011, 0.0068));
    float sunAtten = exp(-depthM * 0.022);
    float ndl = max(0.0, dot(N, sunD));

    // Cheap analytic periodic wave caustics on flora (zero Voronoi inside overlapping kelp canopies!)
    const float TWO_PI = 6.28318530718;
    float2 projXZ = in.canonPos.xz - sunD.xz * (depthM / max(0.35, sunD.y));
    float2 ca = projXZ * (TWO_PI / 3200.0);
    float cPh1 = fmod(time * 1.4, TWO_PI);
    float cPh2 = fmod(time * 1.1, TWO_PI);
    float waveC = pow(max(0.0, 0.5 + 0.45 * sin(ca.x * 160.0 + ca.y * 120.0 + cPh1) * cos(ca.x * 110.0 - ca.y * 150.0 - cPh2)), 2.2);
    float caustics = waveC * exp(-depthM * 0.030) * max(0.0, N.y * 0.65 + 0.35);

    float3 sunColor = float3(2.85, 2.75, 2.55) * downwellTrans;
    float3 topAmb = mix(float3(0.02, 0.12, 0.22), float3(0.10, 0.44, 0.56), sunAtten);
    float3 botAmb = float3(0.008, 0.028, 0.055);
    float3 ambient = mix(botAmb, topAmb, 0.5 + 0.5 * N.y);

    float3 lit = albedo * (ambient + sunColor * ndl * (0.20 + 0.80 * shadow));
    lit += albedo * float3(0.92, 1.38, 1.32) * downwellTrans * caustics * (0.20 + 0.80 * shadow) * 0.72;

    if (kind == 1) {
        // Giant Kelp & Bull Kelp: luminous backlit golden-amber subsurface translucency!
        float backSun = pow(max(0.0, dot(-V, sunD)), 2.8) * (0.35 + 0.65 * clamp(in.uv.y, 0.0, 1.0));
        float3 sssTint = float3(0.95, 0.64, 0.14);
        lit += sssTint * backSun * sunAtten * (0.35 + 0.65 * shadow) * 0.68;
        // Glossy gas-bladder pneumatocyst highlight
        if (in.extra.z > 0.5) {
            float3 H = normalize(sunD + V);
            float spec = pow(max(0.0, dot(N, H)), 24.0) * sunAtten;
            lit += float3(0.92, 0.78, 0.32) * spec * 0.45;
        }
    } else if (kind == 2) {
        // Reef corals: crisp carbonate rim specular + subtle upward bounce
        float3 H = normalize(sunD + V);
        float spec = pow(max(0.0, dot(N, H)), 18.0) * sunAtten * (0.3 + 0.7 * shadow);
        lit += float3(0.36, 0.48, 0.54) * spec * 0.16;
    } else if (kind == 3) {
        // Sea Fan: delicate crimson-magenta backlit glow
        float backSun = pow(max(0.0, dot(-V, sunD)), 2.2);
        lit += albedo * backSun * sunAtten * 0.55;
    } else if (kind == 4 && in.extra.z > 0.5) {
        // Hydrothermal Tube Worm crimson plumes catch subtle volcanic warmth in deep trenches
        float glowPulse = 0.80 + 0.20 * sin(fmod(time * 2.2, TWO_PI) + in.canonPos.x * (TWO_PI / 3200.0) * 60.0);
        lit += float3(0.55, 0.08, 0.05) * glowPulse * smoothstep(50.0, 85.0, depthM);
    }

    float3 scattered = applyKelpUnderwaterScattering(lit, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, effort, ku.waterOptics.y);

    SceneFragOut out;
    // Strictly alpha = 1.0 (never misclassified as manta rider pixel by TAA!).
    // Write 0.20 into unused Kelp `waterMask` attachment (< 0.25 SSR/test threshold) so MSAA resolves exact flora coverage for god-rays!
    out.color = float4(sanitizeHDR(scattered, 16.0), 1.0);
    out.waterMask = 0.20;
    return out;
}

// MARK: - Instanced Marine Fauna (Whales, Sharks, Schooling Fish, Octopuses & Bioluminescent Squid)
// Shares exact GPU species deformation between main scene and shadow passes!

struct KelpFaunaInstance {
    float4 posAndScale;      // xyz = camera-shifted world pos, w = uniform scale
    float4 orientAndPhase;   // x = yaw, y = pitch, z = roll, w = periodic anim phase [0..2pi)
    float4 speciesAndParams; // x = species (0..4), y = hueShift, z = animRateMul, w = distFadeAlpha (0..1)
    float4 extraAndCanonXZ;  // x = perchedBlend / jetSurge, y = chrom/biolum, zw = canonical XZ
};

struct KelpFaunaOut {
    float4 clipPos [[position]];
    float3 worldPos;
    float3 worldNormal;
    float4 color;
    float2 canonXZ;
    float4 extra;     // (species, part/arm, spineT, countershade/photophore)
    float viewDist;
    float hueShift;
    float distFade;
    float biolum;
};

inline float3 evalKelpFaunaDeformedWorldPos(
    float3 localPos,
    float3 localNormal,
    float4 extra,
    KelpFaunaInstance inst,
    thread float3& outWorldNormal
) {
    int species = int(round(inst.speciesAndParams.x));
    float phase = inst.orientAndPhase.w;
    float scale = max(0.05, inst.posAndScale.w);
    float3 p = localPos;
    float3 n = localNormal;

    if (species == 0) {
        // Humpback Whale: majestic vertical body & fluke undulation + inverse-transpose normal Jacobian (`dw/dz`)
        float spineT = clamp(extra.z, 0.0, 1.0);
        float arg = phase - spineT * 3.8;
        float sVal = sin(arg);
        float cVal = cos(arg);
        float w = sVal * (spineT * spineT) * 0.92;
        float dw_dt = (2.0 * spineT * sVal - 3.8 * spineT * spineT * cVal) * 0.92;
        float dw_dz = dw_dt * (1.0 / 15.0);
        p.y += w;
        if (extra.y < 0.5) {
            n = normalize(float3(n.x, n.y, n.z - dw_dz * n.y));
        }
    } else if (species == 1) {
        // Reef/Pelagic Shark: powerful lateral S-curve tail sweep + inverse-transpose normal Jacobian (`dsway/dz`)
        float spineT = clamp(extra.z, 0.0, 1.0);
        float arg = phase - spineT * 5.2;
        float sVal = sin(arg);
        float cVal = cos(arg);
        float sway = sVal * (spineT * spineT) * 0.42;
        float dsway_dt = (2.0 * spineT * sVal - 5.2 * spineT * spineT * cVal) * 0.42;
        float dsway_dz = dsway_dt * (1.0 / 3.12);
        p.x += sway;
        if (extra.y < 0.5) {
            n = normalize(float3(n.x, n.y, n.z - dsway_dz * n.x));
        }
    } else if (species == 2) {
        // Schooling Fish: crisp tail flicker + inverse-transpose normal Jacobian (`dsway/dz`)
        float spineT = clamp(extra.z, 0.0, 1.0);
        float rateMul = clamp(inst.speciesAndParams.z, 0.5, 3.0);
        float amp = 0.075 * min(1.8, rateMul);
        float arg = phase - spineT * 5.8;
        float sVal = sin(arg);
        float cVal = cos(arg);
        float sway = sVal * (spineT * spineT) * amp;
        float dsway_dt = (2.0 * spineT * sVal - 5.8 * spineT * spineT * cVal) * amp;
        float dsway_dz = dsway_dt * (1.0 / 0.35);
        p.x += sway;
        if (extra.y < 0.5) {
            n = normalize(float3(n.x, n.y, n.z - dsway_dz * n.x));
        }
    } else if (species == 3) {
        // 8-Armed Octopus: organic arm undulation (strictly >= 0 lift while perched so arms never dip into rock!)
        float perched = clamp(inst.extraAndCanonXZ.x, 0.0, 1.0);
        if (extra.w > 0.5) {
            float armIdx = extra.y;
            float u = clamp(extra.z, 0.0, 1.0);
            float armPh = phase + armIdx * 0.85;
            float waveY = sin(armPh - u * 4.5) * 0.09 * u * u;
            float waveLat = cos(armPh - u * 3.6) * 0.11 * u * u;
            p.y += mix(-0.34 * u + waveY * 1.4, max(0.0, waveY), perched);
            p.x += waveLat;
            p.z += sin(armPh + u * 3.0 + 1.1) * 0.06 * u;
        } else {
            // Subtle mantle breathing pulse + inverse-transpose normal scaling
            float breath = 1.0 + sin(phase) * (0.04 + (1.0 - perched) * 0.08);
            p.xz *= breath;
            n = normalize(float3(n.x / breath, n.y, n.z / breath));
        }
    } else if (species == 4) {
        // Bioluminescent Squid: rhythmic jet-propulsion mantle contraction + inverse-transpose normal scaling
        float surge = clamp(inst.extraAndCanonXZ.x, 0.0, 1.0);
        int part = int(round(extra.y));
        if (part == 0) {
            float squeeze = 1.0 - surge * 0.16;
            float zStretch = 1.0 + surge * 0.08;
            p.xy *= squeeze;
            p.z *= zStretch;
            n = normalize(float3(n.x / squeeze, n.y / squeeze, n.z / zStretch));
        } else if (part == 1) {
            float u = clamp(extra.z, 0.0, 1.0);
            p.y += sin(phase * 2.0 - u * 3.2) * 0.06 * u;
        } else {
            float u = clamp(extra.z, 0.0, 1.0);
            p.x += sin(phase - u * 5.0) * 0.07 * u * u;
            p.y += cos(phase - u * 4.2) * 0.05 * u * u;
        }
    }

    p *= scale;

    // Build orientation matrix from (yaw, pitch, roll) matching local forward = `-Z`
    float yaw = inst.orientAndPhase.x;
    float pitch = inst.orientAndPhase.y;
    float roll = inst.orientAndPhase.z;

    float cp = cos(pitch), sp = sin(pitch);
    float cy = cos(yaw), sy = sin(yaw);
    float cr = cos(roll), sr = sin(roll);

    float3 fwd = normalize(float3(sy * cp, sp, -cy * cp));
    float3 worldUp = float3(0.0, 1.0, 0.0);
    float3 baseR = normalize(cross(fwd, worldUp));
    float3 baseU = cross(baseR, fwd);
    float3 rAxis = baseR * cr - baseU * sr;
    float3 uAxis = baseR * sr + baseU * cr;
    float3 backAxis = -fwd;

    float3 worldPos = inst.posAndScale.xyz + rAxis * p.x + uAxis * p.y + backAxis * p.z;
    outWorldNormal = normalize(rAxis * n.x + uAxis * n.y + backAxis * n.z);
    return worldPos;
}

vertex KelpFaunaOut kelpFaunaVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device KelpFaunaInstance* instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    KelpFaunaInstance inst = instances[iid];
    float3 worldN;
    float3 worldPos = evalKelpFaunaDeformedWorldPos(in.position, in.normal, in.extra, inst, worldN);

    KelpFaunaOut out;
    out.clipPos = u.viewProjection * float4(worldPos, 1.0);
    out.worldPos = worldPos;
    out.worldNormal = worldN;
    out.color = in.color;
    // Per-fragment canonical XZ (instance center + local world offset) restores dappled caustics across 18 m whales & sharks!
    out.canonXZ = inst.extraAndCanonXZ.zw + (worldPos.xz - inst.posAndScale.xz);
    out.extra = in.extra;
    out.viewDist = length(worldPos - u.cameraPos.xyz);
    out.hueShift = inst.speciesAndParams.y;
    out.distFade = inst.speciesAndParams.w;
    out.biolum = inst.extraAndCanonXZ.y;
    return out;
}

vertex float4 kelpFaunaShadowVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device KelpFaunaInstance* instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    KelpFaunaInstance inst = instances[iid];
    float3 unusedN;
    float3 worldPos = evalKelpFaunaDeformedWorldPos(in.position, in.normal, in.extra, inst, unusedN);
    return u.lightViewProjection * float4(worldPos, 1.0);
}

fragment SceneFragOut kelpFaunaFragment(
    KelpFaunaOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    constant KelpUniforms& ku [[buffer(1)]],
    depth2d_array<float> shadowMap [[texture(0)]]
) {
    if (in.distFade < 0.01) {
        discard_fragment();
    }
    if (in.distFade < 0.995) {
        float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
        if (in.distFade < ign) {
            discard_fragment();
        }
    }

    // All fauna meshes are closed 3D volumes with strict outward normals (never invert via isFront!)
    float3 N = normalize(in.worldNormal);
    float3 sunD = normalize(u.sunDir.xyz);
    float3 V = normalize(u.cameraPos.xyz - in.worldPos);
    float depthM = max(0.0, -in.worldPos.y);
    float time = u.cameraPos.w;
    float effort = clamp(ku.mantaVelAndEffort.w, 0.0, 1.0);
    int species = int(round(in.extra.x));

    float3 baseCol = srgbToLinear(in.color.rgb);
    float hs = in.hueShift;
    float3 albedo = clamp(baseCol * float3(1.0 + hs * 0.22, 1.0 + hs * 0.08, 1.0 - hs * 0.18), float3(0.01), float3(1.3));

    if (species == 3) {
        // Octopus subtle chromatophore living skin shimmer
        float3 chromCol = srgbToLinear(float3(0.86, 0.42, 0.18));
        albedo = mix(albedo, chromCol, in.biolum * 0.28);
    }

    float shadow = sampleShadow(in.worldPos, N, sunD, in.viewDist, u, shadowMap, 0.045);
    float3 downwellTrans = exp(-depthM * float3(0.030, 0.011, 0.0068));
    float sunAtten = exp(-depthM * 0.022);
    float ndl = max(0.0, dot(N, sunD)) * (0.25 + 0.75 * shadow);

    // Periodic analytic caustics dappled across whale backs, sharks & schooling fish using exact canonical XZ!
    const float TWO_PI = 6.28318530718;
    float2 projXZ = in.canonXZ - sunD.xz * (depthM / max(0.35, sunD.y));
    float2 ca = projXZ * (TWO_PI / 3200.0);
    float cPh1 = fmod(time * 1.4, TWO_PI);
    float cPh2 = fmod(time * 1.1, TWO_PI);
    float waveC = pow(max(0.0, 0.5 + 0.45 * sin(ca.x * 160.0 + ca.y * 120.0 + cPh1) * cos(ca.x * 110.0 - ca.y * 150.0 - cPh2)), 2.2);
    float caustics = waveC * exp(-depthM * 0.030) * max(0.0, N.y * 0.7 + 0.3) * (0.25 + 0.75 * shadow);

    float3 sunColor = float3(2.95, 2.85, 2.65) * downwellTrans;
    float3 topAmb = mix(float3(0.02, 0.12, 0.22), float3(0.11, 0.46, 0.58), sunAtten);
    float3 botAmb = float3(0.010, 0.034, 0.062);
    float3 ambient = mix(botAmb, topAmb, clamp(0.5 + 0.5 * N.y, 0.0, 1.0));

    float3 H = normalize(sunD + V);
    float specPow = (species == 2) ? 48.0 : 28.0;
    float specAmt = (species == 2) ? 0.52 : 0.24;
    float spec = pow(max(0.0, dot(N, H)), specPow) * specAmt * ndl;
    float fresnel = pow(1.0 - max(0.0, dot(N, V)), 3.2);

    float3 lit = albedo * (ambient + sunColor * ndl)
               + albedo * float3(0.92, 1.38, 1.32) * downwellTrans * caustics * 0.85
               + sunColor * spec
               + topAmb * fresnel * (species == 2 ? 0.55 : 0.25);

    if (species == 4 && in.extra.w > 0.3) {
        // Bioluminescent trench squid photophores glow cyan-magenta in deeper water!
        float deepBoost = smoothstep(22.0, 68.0, depthM);
        float3 photoCol = mix(float3(0.18, 0.88, 1.05), float3(0.92, 0.28, 0.88), in.biolum);
        lit += photoCol * in.extra.w * (0.25 + 0.95 * deepBoost) * in.biolum;
    }

    float3 scattered = applyKelpUnderwaterScattering(lit, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, effort, ku.waterOptics.y);

    SceneFragOut out;
    out.color = float4(sanitizeHDR(scattered, 16.0), 1.0);
    out.waterMask = 0.0;
    return out;
}
