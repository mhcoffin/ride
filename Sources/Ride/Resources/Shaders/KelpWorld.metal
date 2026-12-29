// MARK: - Kelp World Seabed Terrain, Magma Fissures & Shadow Vertex Shader

vertex WorldOut kelpTerrainVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    constant KelpUniforms& ku [[buffer(3)]]
) {
    WorldOut out;
    float4 worldPos = u.modelMatrix * float4(in.position, 1.0);
    out.clipPos = u.viewProjection * worldPos;
    out.worldPos = worldPos.xyz;
    out.localPos = in.position; // Canonical wrap-invariant seabed position for procedural patterns
    out.worldNormal = normalize((u.modelMatrix * float4(in.normal, 0.0)).xyz);
    out.localNormal = in.normal;
    out.color = in.color;       // Biome weights: (wKelp, wCoral, wVent, wPelagic)
    out.uv = in.uv;             // (sandMask, rockMask)
    out.extra = in.extra;       // (matID, depthMeters, fissureGlow, skirtFlag)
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

    float wKelp    = in.color.r;
    float wCoral   = in.color.g;
    float wVent    = in.color.b;
    float wPelagic = in.color.a;
    float sandMask = clamp(in.uv.x, 0.0, 1.0);
    float rockMask = clamp(in.uv.y, 0.0, 1.0);
    float depthM   = max(0.0, -in.worldPos.y);
    float fissure  = clamp(in.extra.z, 0.0, 1.0);

    // Strictly periodic procedural micro-detail over 3200 m canonical coordinates (zero seam across ±1600 m!)
    float k0 = (3.14159265 * 2.0) / 3200.0;
    float2 a = in.localPos.xz * k0;
    float rippleWave = 0.5 + 0.5 * sin(a.x * 480.0 + a.y * 220.0 + sin(a.y * 90.0) * 1.8);
    float microGrain = vnoise2Periodic(in.localPos.xz * 0.5, 1600.0);
    float strataNoise = vnoise2Periodic(float2(in.localPos.x * 0.125 + in.localPos.z * 0.125, in.localPos.y * 0.45), 400.0);

    // Biome-stratified linear seabed albedo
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
    float3 albedo = mix(sandCol, rockCol, clamp(rockMask * 0.75 + slopeRock * 0.75, 0.0, 1.0));

    // Perturb sand/rock normal subtly for crisp sunlit caustic & grazing relief
    float3 bump = float3((rippleWave - 0.5) * 0.14 * sandMask, 0.0, (microGrain - 0.5) * 0.12);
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

    // Subtle specular wet sheen on wet reef/basalt rock
    float3 H = normalize(sunD + viewDir);
    float spec = pow(max(0.0, dot(nShaded, H)), 24.0) * 0.14 * ndl;

    float3 col = albedo * (ambient + sunCol * ndl + causticLight) + sunCol * spec;

    // Volcanic hydrothermal magma fissures in deep trenches (exact 3200 m integer harmonics + 2π-wrapped phase)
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
