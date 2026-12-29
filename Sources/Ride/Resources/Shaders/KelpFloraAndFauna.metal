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
            float centerRamp = smoothstep(0.15, 1.40, horizDist);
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
    } else if (kind == 5) {
        // Seagrass & Kelp-Understory Algae Meadow: lively rhythmic underwater surge sway + gentle manta wake!
        float2 a = canonBase.xz * K0;
        float phS = fmod(time * 1.85, TWO_PI);
        float sway = sin(phS + a.x * 54.0 + a.y * 41.0 + phase + flex * 2.4) * 0.34 * flex * flex;
        float swayZ = cos(fmod(time * 1.55, TWO_PI) - a.x * 42.0 + a.y * 58.0 + phase) * 0.24 * flex * flex;
        worldPos.x += sway;
        worldPos.z += swayZ;
    } else if (kind == 6 && extra.y > 0.01) {
        // Flowering Sea Anemone Tentacles: soft radial current wave while rock base & pedal column (`extra.y == 0`) stay anchored!
        float tFlex = clamp(extra.y, 0.0, 1.0);
        float phA = fmod(time * 2.3, TWO_PI);
        float phB = fmod(time * 1.955, TWO_PI);
        float waveA = sin(phA + phase + localPos.x * 5.0 + localPos.z * 5.0) * 0.13 * tFlex * tFlex;
        float waveB = cos(phB + phase - localPos.z * 4.5) * 0.11 * tFlex * tFlex;
        worldPos.x += waveA;
        worldPos.z += waveB;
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

    // Only flip normals on open single-sheet kelp blades, sea fans, and seagrass; NEVER invert closed 3D corals, sponges, rocks, or anemones!
    bool isOpenSheet = (kind == 3) || (kind == 5) || (kind == 1 && in.extra.y > 0.25);
    if (isOpenSheet && dot(N, V) < 0.0) {
        N = -N;
    }

    // Perforated organic lacy lattice cutout on Gorgonian Sea Fan webs (`kind == 3 && extra.z > 0.5`)!
    if (kind == 3 && in.extra.z > 0.5) {
        float laceFade = 1.0 - smoothstep(32.0, 68.0, in.viewDist);
        if (laceFade > 0.05) {
            float radialRib = abs(sin(in.uv.x * 38.0 + sin(in.uv.y * 12.0) * 0.85));
            float crossMesh = abs(sin(in.uv.y * 28.0 + cos(in.uv.x * 16.0) * 0.70));
            float pore = radialRib * crossMesh;
            // Keep solid scalloped outer rim & dense central hub; perforate lacy inner fan!
            float rimSolid = smoothstep(0.90, 0.99, in.uv.y) + (1.0 - smoothstep(0.05, 0.22, in.uv.y));
            if (pore > mix(0.99, 0.42, laceFade) && rimSolid < 0.5) {
                discard_fragment();
            }
        }
    }

    // Baked vertex cavity/underside AO (`extra.w` in [0.16..1.0]; 0.0 defaults to 1.0)
    float vAO = in.extra.w > 0.05 ? clamp(in.extra.w, 0.16, 1.0) : 1.0;

    // Rich natural per-instance reef & kelp palette diversity in linear space
    float3 baseCol = srgbToLinear(in.color.rgb);
    float hs = in.hueShift;
    float3 albedo;
    float3 microBump = float3(0.0);
    float procAO = 1.0;

    if (kind == 2) {
        int subTag = int(round(in.extra.z));
        if (subTag == 0) {
            // Stony Table / Elkhorn / Staghorn Coral: cycle authentically across warm coral-orange, rose-magenta, honey-gold, and sunlit cream-turquoise!
            float3 palA = baseCol * float3(1.15, 0.86, 0.72);                         // warm reef terracotta-amber
            float3 palB = float3(baseCol.r * 1.18, baseCol.g * 0.62, baseCol.b * 1.25); // vibrant rose-magenta acropora
            float3 palC = float3(baseCol.r * 0.88, baseCol.g * 1.12, baseCol.b * 1.18); // sunlit cream-lavender / gold-tip
            albedo = hs < 0.0 ? mix(palB, palA, clamp(hs + 1.0, 0.0, 1.0)) : mix(palA, palC, clamp(hs, 0.0, 1.0));
            // Fine corallite polyp dimpling + radial skeletal ridges!
            float2 cp = in.localPos.xz * 7.5 + float2(in.localPos.y * 5.0);
            float polyp = vnoise2(cp * 2.2);
            float ridge = 0.5 + 0.5 * sin(atan2(in.localPos.z, in.localPos.x) * 26.0 + length(in.localPos.xz) * 14.0);
            procAO = 0.76 + 0.24 * (polyp * 0.6 + ridge * 0.4);
            microBump = float3((polyp - 0.5) * 0.24, (ridge - 0.5) * 0.14, (ridge - 0.5) * 0.24);
        } else if (subTag == 1) {
            // Brain Coral Dome: authentic high-frequency winding labyrinthine meander ridges & dark valleys!
            float3 lp = in.localPos * 12.5;
            float w1 = vnoise2(lp.xz * 0.42 + float2(lp.y * 0.35, -lp.y * 0.28));
            float w2 = vnoise2(lp.xy * 0.48 + float2(-lp.z * 0.36, lp.z * 0.31));
            float meander = sin(lp.x * 1.15 + lp.z * 0.95 + w1 * 6.8 + cos(lp.y * 1.45 + w2 * 5.6) * 2.1);
            float ridgeCrest = smoothstep(-0.28, 0.42, meander);
            float valleyTrough = 1.0 - smoothstep(-0.62, 0.05, meander);
            // Warm ochre-gold, chartreuse-gold, or warm coral-ochre brain coral palette (like Belize/Caribbean Diploria!)
            float3 warmBrain = mix(baseCol * float3(1.12, 0.92, 0.68), baseCol * float3(0.95, 1.12, 0.72), clamp(hs * 0.5 + 0.5, 0.0, 1.0));
            float3 valleyCol = warmBrain * float3(0.28, 0.26, 0.20);
            float3 crestCol = warmBrain * float3(1.22, 1.16, 0.92);
            albedo = mix(valleyCol, crestCol, ridgeCrest);
            procAO = mix(0.42, 1.05, ridgeCrest) * (1.0 - valleyTrough * 0.28);
            float dm = cos(lp.x * 1.15 + lp.z * 0.95 + w1 * 6.8 + cos(lp.y * 1.45 + w2 * 5.6) * 2.1);
            microBump = float3(dm * 0.38, 0.0, -dm * 0.34);
        } else if (subTag == 2) {
            // Hollow Organ-Pipe / Stove-Pipe Tube Sponges: vibrant reef hues (violet-rose, fiery orange, golden-yellow, sea-slate) + porous sponge flutes!
            float3 spViolet = baseCol;
            float3 spOrange = srgbToLinear(float3(0.94, 0.40, 0.14));
            float3 spGold   = srgbToLinear(float3(0.90, 0.72, 0.18));
            float3 spTeal   = srgbToLinear(float3(0.24, 0.54, 0.66));
            float3 spTint = hs < -0.33 ? mix(spTeal, spViolet, clamp((hs + 1.0) * 1.5, 0.0, 1.0))
                          : (hs < 0.33 ? mix(spViolet, spOrange, clamp((hs + 0.33) * 1.5, 0.0, 1.0))
                                       : mix(spOrange, spGold, clamp((hs - 0.33) * 1.5, 0.0, 1.0)));
            // Keep shadowed inner throat dark (`vAO < 0.35`)
            albedo = mix(baseCol, spTint, smoothstep(0.22, 0.45, vAO));
            float pores = vnoise2(float2(in.uv.x * 22.0, in.uv.y * 18.0));
            float flutes = 0.5 + 0.5 * sin(in.uv.x * 38.0 + pores * 2.5);
            procAO = 0.74 + 0.26 * (pores * 0.55 + flutes * 0.45);
            microBump = float3((flutes - 0.5) * 0.26, (pores - 0.5) * 0.14, (pores - 0.5) * 0.24);
        } else {
            // Craggy Reef Bommie / Encrusted Limestone Boulder: limestone + pink/magenta coralline algae + olive turf!
            float cor = smoothstep(0.42, 0.76, vnoise2(in.localPos.xz * 1.8 + float2(in.localPos.y * 1.4, hs * 3.0)));
            float grain = vnoise2(in.localPos.xz * 5.2 + float2(in.localPos.y * 4.0));
            float3 corCol = srgbToLinear(mix(float3(0.72, 0.26, 0.48), float3(0.86, 0.48, 0.24), clamp(hs * 0.5 + 0.5, 0.0, 1.0)));
            albedo = mix(baseCol * (0.85 + 0.30 * grain), corCol, cor * (0.42 + 0.45 * max(0.0, N.y)));
            procAO = 0.76 + 0.24 * grain;
            microBump = float3((grain - 0.5) * 0.34, 0.0, (cor - 0.5) * 0.28);
        }
    } else if (kind == 3) {
        // Gorgonian Sea Fan: vivid sunlit coral-crimson, vibrant magenta-rose, sunset orange, and warm reef gold (no dark navy!)
        float3 fanShift = hs < 0.0
            ? mix(srgbToLinear(float3(0.94, 0.24, 0.64)), baseCol, clamp(hs + 1.0, 0.0, 1.0))
            : mix(baseCol, srgbToLinear(float3(1.00, 0.58, 0.16)), clamp(hs, 0.0, 1.0));
        albedo = fanShift;
    } else if (kind == 6) {
        // Flowering Sea Anemones: diverse reef tints (strawberry red-orange, coral pink, luminous turquoise, sunlit gold)
        float3 shiftMul = float3(1.0 + hs * 0.24, 1.0 + hs * 0.10, 1.0 - hs * 0.22);
        albedo = clamp(baseCol * shiftMul, float3(0.01), float3(1.3));
    } else {
        float3 shiftMul = float3(1.0 + hs * 0.16, 1.0 + hs * 0.08, 1.0 - hs * 0.14);
        albedo = clamp(baseCol * shiftMul, float3(0.01), float3(1.2));
    }

    if (kind == 1 && in.extra.y > 0.25) {
        // Giant Kelp corrugated blade ribbing & central midrib detail!
        float rib = sin(in.uv.x * 18.84955 + in.localPos.y * 4.2);
        float midrib = exp(-pow((in.uv.x - 0.5) / 0.09, 2.0));
        albedo *= (0.90 + 0.14 * rib + 0.10 * midrib);
        microBump = float3(rib * 0.16, 0.0, rib * 0.14);
    }

    float3 nShaded = normalize(N + microBump);
    float shadow = sampleShadow(in.worldPos, N, sunD, in.viewDist, u, shadowMap, 0.045);
    float3 downwellTrans = exp(-depthM * float3(0.024, 0.010, 0.0064));
    float sunAtten = exp(-depthM * 0.020);
    float ndl = max(0.0, dot(nShaded, sunD));

    // Cheap analytic periodic wave caustics on flora (zero Voronoi inside overlapping kelp canopies!)
    const float TWO_PI = 6.28318530718;
    float2 projXZ = in.canonPos.xz - sunD.xz * (depthM / max(0.35, sunD.y));
    float2 ca = projXZ * (TWO_PI / 3200.0);
    float cPh1 = fmod(time * 1.4, TWO_PI);
    float cPh2 = fmod(time * 1.1, TWO_PI);
    float waveC = pow(max(0.0, 0.5 + 0.45 * sin(ca.x * 160.0 + ca.y * 120.0 + cPh1) * cos(ca.x * 110.0 - ca.y * 150.0 - cPh2)), 2.2);
    float caustics = waveC * exp(-depthM * 0.028) * max(0.0, nShaded.y * 0.65 + 0.35);

    float3 sunColor = float3(2.95, 2.85, 2.62) * downwellTrans;
    float3 topAmb = mix(float3(0.02, 0.12, 0.22), float3(0.11, 0.45, 0.58), sunAtten);
    float3 botAmb = float3(0.008, 0.028, 0.055);
    float3 ambient = mix(botAmb, topAmb, 0.5 + 0.5 * nShaded.y);

    float totalAO = vAO * procAO;
    float3 lit = albedo * totalAO * (ambient + sunColor * ndl * (0.22 + 0.78 * shadow));
    lit += albedo * totalAO * float3(0.95, 1.40, 1.34) * downwellTrans * caustics * (0.20 + 0.80 * shadow) * 0.78;

    if (kind == 1) {
        // Giant Kelp & Bull Kelp: stained-glass backlit golden-amber & emerald subsurface translucency!
        float backSun = pow(max(0.0, dot(-V, sunD)), 2.2) * (0.40 + 0.60 * clamp(in.uv.y, 0.0, 1.0));
        float3 sssTint = mix(float3(0.45, 0.66, 0.14), float3(1.05, 0.74, 0.16), clamp(in.uv.y, 0.0, 1.0));
        lit += sssTint * backSun * sunAtten * (0.35 + 0.65 * shadow) * 0.88;
        if (in.extra.z > 0.5) {
            float3 H = normalize(sunD + V);
            float spec = pow(max(0.0, dot(nShaded, H)), 26.0) * sunAtten;
            lit += float3(1.02, 0.84, 0.34) * spec * 0.55;
        }
    } else if (kind == 2) {
        // Reef corals & sponges: crisp wet calcareous rim specular + soft edge bounce
        float3 H = normalize(sunD + V);
        float spec = pow(max(0.0, dot(nShaded, H)), 20.0) * sunAtten * (0.3 + 0.7 * shadow);
        float fresnel = pow(1.0 - max(0.0, dot(nShaded, V)), 3.0);
        lit += float3(0.42, 0.54, 0.58) * spec * 0.22 * vAO;
        lit += albedo * fresnel * sunAtten * 0.16 * vAO;
    } else if (kind == 3) {
        // Gorgonian Sea Fan: luminous backlit lacy crimson-magenta glow
        float backSun = pow(max(0.0, dot(-V, sunD)), 2.0);
        lit += albedo * (0.18 + backSun * 0.75) * sunAtten;
    } else if (kind == 4 && in.extra.z > 0.5) {
        // Hydrothermal Tube Worm crimson plumes catch subtle volcanic warmth in deep trenches
        float glowPulse = 0.80 + 0.20 * sin(fmod(time * 2.2, TWO_PI) + in.canonPos.x * (TWO_PI / 3200.0) * 60.0);
        lit += float3(0.55, 0.08, 0.05) * glowPulse * smoothstep(50.0, 85.0, depthM);
    } else if (kind == 5) {
        // Seagrass & Kelp-Understory Algae: crisp sunlit backlit translucent blades
        float backSun = pow(max(0.0, dot(-V, sunD)), 2.2) * (0.35 + 0.65 * clamp(in.uv.y, 0.0, 1.0));
        lit += albedo * backSun * sunAtten * 0.65;
    } else if (kind == 6) {
        // Flowering Sea Anemones: velvety subsurface glow + luminous pale/neon tentacle tips!
        float tipMask = clamp(in.extra.z, 0.0, 1.0);
        float fresnel = pow(1.0 - max(0.0, dot(nShaded, V)), 2.4);
        lit += albedo * (fresnel * 0.35 + tipMask * 0.38) * (0.35 + 0.65 * sunAtten);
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

    if (species == 1) {
        // Reef / Leopard Shark subtle organic dorsal mottling
        float mott = smoothstep(0.55, 0.82, vnoise2(in.canonXZ * 2.8 + float2(in.extra.z * 6.0, hs * 4.0)));
        albedo = mix(albedo, albedo * 0.68, mott * clamp(in.extra.w, 0.0, 1.0) * 0.45);
    } else if (species == 2) {
        // Vibrant real-world scuba & kelp-forest reef fish palettes keyed by school `hueShift`!
        bool isFin = (in.extra.y > 0.5);
        float dorsalT = clamp(in.extra.w, 0.0, 1.0);
        float3 bodySRGB;
        float3 finSRGB;
        if (hs > 0.60) {
            // Iconic California Garibaldi — brilliant electric orange!
            bodySRGB = mix(float3(1.00, 0.48, 0.06), float3(0.96, 0.26, 0.02), dorsalT);
            finSRGB  = float3(1.00, 0.60, 0.10);
        } else if (hs > 0.20) {
            // Golden Butterflyfish / Yellow Tang — luminous lemon-gold with dark dorsal band!
            float band = smoothstep(0.62, 0.84, dorsalT);
            bodySRGB = mix(float3(1.00, 0.90, 0.20), float3(0.16, 0.18, 0.26), band * 0.65);
            finSRGB  = float3(1.00, 0.84, 0.14);
        } else if (hs > -0.20) {
            // Shimmering Silver-Turquoise Reef Jacks / Senoritas
            bodySRGB = mix(float3(0.90, 0.96, 0.98), float3(0.12, 0.58, 0.76), dorsalT);
            finSRGB  = float3(0.96, 0.82, 0.28);
        } else if (hs > -0.60) {
            // Coral-Pink & Gold Reef Anthias!
            bodySRGB = mix(float3(1.00, 0.68, 0.34), float3(0.96, 0.22, 0.44), dorsalT);
            finSRGB  = float3(1.00, 0.42, 0.56);
        } else {
            // Electric Cobalt Reef Chromis / Blue Tang with vivid yellow tail!
            bodySRGB = mix(float3(0.14, 0.76, 1.00), float3(0.05, 0.30, 0.92), dorsalT);
            finSRGB  = float3(0.98, 0.88, 0.14);
        }
        albedo = srgbToLinear(isFin ? finSRGB : bodySRGB);
    } else if (species == 3) {
        // Octopus subtle chromatophore living skin shimmer
        float3 chromCol = srgbToLinear(float3(0.86, 0.42, 0.18));
        albedo = mix(albedo, chromCol, in.biolum * 0.28);
    }

    float shadow = sampleShadow(in.worldPos, N, sunD, in.viewDist, u, shadowMap, 0.045);
    float3 downwellTrans = exp(-depthM * float3(0.024, 0.010, 0.0064));
    float sunAtten = exp(-depthM * 0.020);
    float ndl = max(0.0, dot(N, sunD)) * (0.28 + 0.72 * shadow);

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
               + topAmb * fresnel * (species == 2 ? 0.62 : 0.25);

    if (species == 2) {
        // Subtle sunlit iridescent scale sheen so colorful Garibaldi, Chromis & Butterflyfish shimmer visibly through the water column!
        lit += albedo * (0.20 + 0.30 * fresnel) * sunAtten;
    }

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
