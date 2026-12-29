// MARK: - Kelp World Seabed Terrain, Coral Arches, Volcanic Chimneys, Giant Manta Ray & Shadows

vertex WorldOut kelpTerrainVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    constant KelpUniforms& ku [[buffer(3)]]
) {
    WorldOut out;
    float4 worldPos = u.modelMatrix * float4(in.position, 1.0);
    out.clipPos = u.viewProjection * worldPos;
    out.worldPos = worldPos.xyz;
    out.localPos = in.position; // Canonical wrap-invariant position for procedural patterns
    out.worldNormal = normalize((u.modelMatrix * float4(in.normal, 0.0)).xyz);
    out.localNormal = in.normal;
    out.color = in.color;       // Seabed: biome weights (wKelp, wCoral, wVent, wPelagic); Manta: countershaded sRGB
    out.uv = in.uv;
    out.extra = in.extra;       // (matID, depthOrBiolum, fissureOrDorsal, skirtFlag)
    out.viewDist = length(worldPos.xyz - u.cameraPos.xyz);
    return out;
}

vertex float4 kelpShadowVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    constant KelpUniforms& ku [[buffer(3)]]
) {
    float4 worldPos = u.modelMatrix * float4(in.position, 1.0);
    return u.lightViewProjection * worldPos;
}

fragment SceneFragOut kelpTerrainFragment(
    WorldOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    constant KelpUniforms& ku [[buffer(1)]],
    depth2d_array<float> shadowMap [[texture(0)]]
) {
    float3 n = normalize(in.worldNormal);
    float3 sunD = normalize(u.sunDir.xyz);
    float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
    float t = u.cameraPos.w;
    int matID = int(round(in.extra.x));

    float depthM = max(0.0, -in.worldPos.y);
    float fissure = clamp(in.extra.z, 0.0, 1.0);

    // Strictly periodic procedural micro-detail over 3200 m canonical coordinates (zero seam across ±1600 m!)
    float k0 = (3.14159265 * 2.0) / 3200.0;
    float2 a = in.localPos.xz * k0;
    float rippleWave = 0.5 + 0.5 * sin(a.x * 480.0 + a.y * 220.0 + sin(a.y * 90.0) * 1.8);
    float microGrain = vnoise2Periodic(in.localPos.xz * 0.5, 1600.0);
    float strataNoise = vnoise2Periodic(float2(in.localPos.x * 0.125 + in.localPos.z * 0.125, in.localPos.y * 0.45), 400.0);

    float3 albedo;
    float3 bump;
    float specPower = 24.0;
    float specScale = 0.14;

    if (matID == 7) {
        // Freestanding Coral / Limestone Swim-Through Arch: stratified sunlit carbonate rock + coral encrustation
        float band = 0.5 + 0.5 * sin(in.localPos.y * 1.35 + strataNoise * 3.8);
        float coralPatch = smoothstep(0.45, 0.78, vnoise2Periodic(in.localPos.xz * 0.25 + float2(in.localPos.y * 0.25), 800.0));
        float3 paleLime = srgbToLinear(mix(float3(0.60, 0.54, 0.44), float3(0.80, 0.74, 0.60), band));
        float3 coralCrust = srgbToLinear(mix(float3(0.76, 0.36, 0.28), float3(0.86, 0.62, 0.26), microGrain));
        albedo = mix(paleLime, coralCrust, coralPatch * (0.35 + 0.45 * max(0.0, n.y)));
        bump = float3((strataNoise - 0.5) * 0.22, (band - 0.5) * 0.10, (microGrain - 0.5) * 0.22);
        specPower = 18.0;
        specScale = 0.10;
    } else if (matID == 2) {
        // Volcanic Hydrothermal Black-Smoker Chimney: dark fluted mineral basalt + warm sulfurous mineral crust
        float shelf = 0.5 + 0.5 * sin(in.localPos.y * 2.1 + strataNoise * 4.5);
        float sulfur = smoothstep(0.58, 0.88, strataNoise) * smoothstep(0.35, 0.95, in.uv.y);
        float3 darkBasalt = srgbToLinear(mix(float3(0.055, 0.058, 0.072), float3(0.14, 0.13, 0.15), shelf));
        float3 mineralCrust = srgbToLinear(float3(0.46, 0.34, 0.18));
        albedo = mix(darkBasalt, mineralCrust, sulfur * 0.55);
        bump = float3((microGrain - 0.5) * 0.26, (shelf - 0.5) * 0.16, (strataNoise - 0.5) * 0.26);
        specPower = 32.0;
        specScale = 0.18;
    } else {
        // 4-Biome Underwater Seabed
        float wKelp    = in.color.r;
        float wCoral   = in.color.g;
        float wVent    = in.color.b;
        float wPelagic = in.color.a;
        float sandMask = clamp(in.uv.x, 0.0, 1.0);
        float rockMask = clamp(in.uv.y, 0.0, 1.0);

        float3 kelpSand   = srgbToLinear(mix(float3(0.42, 0.44, 0.34), float3(0.56, 0.54, 0.40), rippleWave * 0.7 + microGrain * 0.3));
        float3 kelpRock   = srgbToLinear(mix(float3(0.14, 0.18, 0.14), float3(0.24, 0.28, 0.20), strataNoise));
        float3 coralSand  = srgbToLinear(mix(float3(0.76, 0.72, 0.58), float3(0.88, 0.84, 0.70), rippleWave * 0.65 + microGrain * 0.35));
        float3 coralRock  = srgbToLinear(mix(float3(0.52, 0.38, 0.32), float3(0.74, 0.56, 0.42), strataNoise));
        float3 ventBasalt = srgbToLinear(mix(float3(0.06, 0.065, 0.08), float3(0.14, 0.13, 0.15), strataNoise));
        float3 ventSilt   = srgbToLinear(mix(float3(0.10, 0.10, 0.12), float3(0.18, 0.16, 0.15), microGrain));
        float3 pelSand    = srgbToLinear(mix(float3(0.24, 0.30, 0.36), float3(0.34, 0.40, 0.44), rippleWave));
        float3 pelRock    = srgbToLinear(mix(float3(0.12, 0.15, 0.20), float3(0.20, 0.24, 0.29), strataNoise));

        float3 sandCol = kelpSand * wKelp + coralSand * wCoral + ventSilt * wVent + pelSand * wPelagic;
        float3 rockCol = kelpRock * wKelp + coralRock * wCoral + ventBasalt * wVent + pelRock * wPelagic;
        float slopeRock = smoothstep(0.92, 0.68, n.y);
        albedo = mix(sandCol, rockCol, clamp(rockMask * 0.75 + slopeRock * 0.75, 0.0, 1.0));
        bump = float3((rippleWave - 0.5) * 0.14 * sandMask, 0.0, (microGrain - 0.5) * 0.12);
    }

    float3 nShaded = normalize(n + bump);

    // Directional underwater sunlight filtered by depth (Beer-Lambert downwelling attenuation)
    float3 downwellTrans = exp(-depthM * float3(0.030, 0.011, 0.0068));
    float shadow = sampleShadow(in.worldPos, n, sunD, in.viewDist, u, shadowMap, 0.045);
    float ndl = max(0.0, dot(nShaded, sunD)) * shadow;

    float3 sunCol = float3(3.15, 3.05, 2.85) * downwellTrans;
    float3 ambTop = mix(float3(0.02, 0.12, 0.22), float3(0.10, 0.44, 0.56), exp(-depthM * 0.022));
    float3 ambBot = float3(0.008, 0.028, 0.055);
    float3 ambient = mix(ambBot, ambTop, clamp(nShaded.y * 0.5 + 0.5, 0.0, 1.0));

    // Animated sunlight caustics modulated strictly by directional shadow & surface orientation
    float caustics = evalKelpCaustics(in.localPos, sunD, depthM, t, in.viewDist)
                   * ku.waterOptics.z
                   * max(0.0, dot(n, sunD))
                   * shadow;
    float3 causticLight = float3(0.92, 1.38, 1.32) * downwellTrans * caustics * 1.45;

    float3 H = normalize(sunD + viewDir);
    float spec = pow(max(0.0, dot(nShaded, H)), specPower) * specScale * ndl;

    float3 col = albedo * (ambient + sunCol * ndl + causticLight) + sunCol * spec;

    // Volcanic hydrothermal magma fissures & active chimney throat glow (exact 3200 m integer harmonics + 2π-wrapped phase)
    if (fissure > 0.01) {
        float magmaPhase = fmod(t * 1.8, 6.28318530718);
        float pulse = 0.82 + 0.18 * sin(magmaPhase + a.x * 76.0 - a.y * 61.0);
        float3 magma = float3(3.8, 1.15, 0.18) * fissure * fissure * pulse;
        col += magma;
    }

    float effort = clamp(ku.mantaVelAndEffort.w, 0.0, 1.0);
    col = applyKelpUnderwaterScattering(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, effort, ku.waterOptics.y);

    SceneFragOut out;
    out.color = float4(col, 1.0);
    out.waterMask = 0.0;
    return out;
}

// Giant Oceanic Manta Ray Rider Fragment Shader:
// - Writes HDR alpha = 0.0 so TAA identifies manta pixels with `deformingRiderClip = 1.0`
// - Hydrodynamic velvet skin sheen, oceanic countershading, dancing dorsal caustics, backlit rim & subtle zone bioluminescence
fragment SceneFragOut kelpMantaFragment(
    WorldOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    constant KelpUniforms& ku [[buffer(1)]],
    depth2d_array<float> shadowMap [[texture(0)]]
) {
    float3 n = normalize(in.worldNormal);
    float3 sunD = normalize(u.sunDir.xyz);
    float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
    float t = u.cameraPos.w;
    float depthM = max(0.0, -in.worldPos.y);

    float biolumMask = clamp(in.extra.y, 0.0, 1.0);
    float dorsalMask = clamp(in.extra.z, 0.0, 1.0);

    // Subtle organic manta skin mottling & micro-velvet texture locked to rider-local space
    float skinMottle = vnoise2(in.localPos.xz * 2.4 + float2(3.7, 1.9));
    float spotNoise = smoothstep(0.72, 0.86, vnoise2(in.localPos.xz * 4.8 - float2(2.1, 5.4))) * dorsalMask;
    float3 baseSRGB = in.color.rgb * (0.94 + 0.12 * skinMottle);
    baseSRGB = mix(baseSRGB, float3(0.46, 0.56, 0.64), spotNoise * 0.24 * smoothstep(0.25, 0.85, in.uv.x));
    float3 albedo = srgbToLinear(baseSRGB);

    // Wet hydrodynamic skin specular + soft backlit subsurface scattering rim
    float3 downwellTrans = exp(-depthM * float3(0.026, 0.010, 0.0062));
    float shadow = mix(0.42, 1.0, sampleShadow(in.worldPos, n, sunD, in.viewDist, u, shadowMap, 0.035));
    float ndlRaw = dot(n, sunD);
    float wrapNdl = clamp((ndlRaw + 0.30) / 1.30, 0.0, 1.0) * shadow;
    float ndv = clamp(dot(n, viewDir), 0.02, 1.0);

    float3 sunCol = float3(3.05, 3.00, 2.85) * downwellTrans;
    float3 ambTop = mix(float3(0.04, 0.18, 0.30), float3(0.14, 0.52, 0.64), exp(-depthM * 0.020));
    float3 ambBot = float3(0.015, 0.06, 0.10);
    float3 ambient = mix(ambBot, ambTop, clamp(n.y * 0.5 + 0.5, 0.0, 1.0));

    // Dancing caustics across the manta's broad dorsal wings (using world position wrapped canonically!)
    float2 mantaWrappedXZ = kelpWrapDeltaXZ(in.worldPos.xz);
    float3 causticPos = float3(mantaWrappedXZ.x, in.worldPos.y, mantaWrappedXZ.y);
    float caustics = evalKelpCaustics(causticPos, sunD, depthM, t, in.viewDist) * ku.waterOptics.z * max(0.0, ndlRaw) * shadow;
    float3 causticLight = float3(0.95, 1.40, 1.35) * downwellTrans * caustics * 1.25;

    // Silky wet specular lobe + grazing underwater Fresnel sheen
    float3 H = normalize(sunD + viewDir);
    float ndh = max(0.0, dot(n, H));
    float wetSpec = pow(ndh, 42.0) * 0.42 * max(0.0, ndlRaw) * shadow;
    float fresnelRim = pow(1.0 - ndv, 3.4);
    float3 rimTint = mix(float3(0.14, 0.62, 0.72), float3(0.36, 0.92, 0.96), exp(-depthM * 0.024));

    float3 col = albedo * (ambient + sunCol * wrapNdl * 0.92 + causticLight)
               + sunCol * wetSpec
               + rimTint * fresnelRim * 0.32;

    // Subtle natural marine bioluminescent rim along trailing wing edges tinted gently by active PowerZone
    if (biolumMask > 0.01) {
        float bioPhase = fmod(t * 2.4, 6.28318530718);
        float bioWave = 0.72 + 0.28 * sin(bioPhase - in.uv.x * 5.0);
        float3 zoneTint = mix(float3(0.18, 0.88, 0.94), srgbToLinear(u.zoneColor.rgb), 0.55);
        col += zoneTint * biolumMask * bioWave * (0.28 + 0.68 * clamp(ku.mantaVelAndEffort.w, 0.0, 1.0));
    }

    float effort = clamp(ku.mantaVelAndEffort.w, 0.0, 1.0);
    col = applyKelpUnderwaterScattering(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, effort, ku.waterOptics.y);

    SceneFragOut out;
    // HDR alpha = 0.0 flags manta ray pixels for TAA rider reprojection + deformingRiderClip!
    out.color = float4(col, 0.0);
    out.waterMask = 0.0;
    return out;
}
