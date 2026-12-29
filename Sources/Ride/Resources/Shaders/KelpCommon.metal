// MARK: - Kelp World Underwater Optics, Beer-Lambert Scattering & Periodic Caustics

struct KelpUniforms {
    float4 mantaPosAndSpan;    // xyz = canonical manta world pos, w = wingspan (6.0 m)
    float4 mantaVelAndEffort;  // xyz = swim velocity, w = workoutEffort [0..1]
    float4 waterOptics;        // x = seaSurfaceY (0.0), y = visibilityScale, z = causticStrength, w = currentsProminence
    float4 deepTintAndGlow;    // xyz = abyssal scatter tint, w = transitionSwell [0..1]
};

// Exact minimum-image 2D toroidal delta over Kelp World's 3200 m periodic ocean basin.
inline float2 kelpWrapDeltaXZ(float2 d) {
    return d - round(d * (1.0 / 3200.0)) * 3200.0;
}

// Depth-stratified ambient in-scattering color (luminous turquoise shallows -> cerulean mid -> abyssal indigo trenches).
inline float3 evalKelpInScatterColor(float depthMeters, float3 rayDir, float3 sunD, float effort) {
    float d = max(0.0, depthMeters);
    float shallowT = exp(-d * 0.022);
    float midT = exp(-d * 0.011);

    float3 shallowCol = mix(float3(0.032, 0.34, 0.44), float3(0.024, 0.28, 0.48), effort * 0.55);
    float3 midCol     = mix(float3(0.014, 0.14, 0.26), float3(0.012, 0.12, 0.32), effort * 0.60);
    float3 abyssCol   = float3(0.004, 0.024, 0.068);

    float3 base = mix(abyssCol, midCol, midT);
    base = mix(base, shallowCol, shallowT * 0.85);

    // Subtle directional forward Mie glow toward the overhead sunlit cone + vertical upward luminance gradient
    float sunAlign = max(0.0, dot(rayDir, sunD));
    float upGrad = clamp(rayDir.y * 0.5 + 0.5, 0.0, 1.0);
    float3 upwardGlow = mix(float3(0.01, 0.07, 0.14), float3(0.08, 0.44, 0.54), shallowT);
    float3 mieGlow = float3(0.14, 0.52, 0.56) * pow(sunAlign, 5.0) * (0.35 + 0.65 * shallowT);
    return base * (0.72 + 0.52 * upGrad) + upwardGlow * pow(upGrad, 2.2) * 0.35 + mieGlow * 0.55;
}

// Shared ray-angle-based asymptotic scatter depth so distant terrain at transmittance -> 0 matches KelpSky bit-for-bit.
inline float evalKelpSkyDepth(float camDepth, float3 rayDir) {
    return max(0.0, camDepth - min(0.0, rayDir.y) * 170.0);
}

// Physically-inspired wavelength-dependent Beer-Lambert absorption & baseline in-scattering.
// Close reefs & fauna preserve warm reds/oranges; mid distances shift emerald-teal; far silhouettes dissolve into sapphire.
inline float3 applyKelpUnderwaterScattering(
    float3 radiance,
    float viewDist,
    float3 worldPos,
    float3 camPos,
    float3 sunD,
    float effort,
    float visScale
) {
    float d = max(0.0, viewDist);
    float camDepth = max(0.0, -camPos.y);
    float avgDepth = max(0.0, -0.5 * (camPos.y + worldPos.y));
    float depthDensity = (1.0 + smoothstep(35.0, 115.0, avgDepth) * 0.32) / max(0.35, visScale);

    // Spectral extinction coefficients (m^-1): red absorbs fastest, green moderate, blue slowest.
    // Tuned for crisp scuba visibility so warm coral/Garibaldi reds & golds stay vibrant up to ~40 m while distant ocean turns sapphire.
    float3 sigma = float3(0.022, 0.0102, 0.0068) * depthDensity;
    float3 transmittance = exp(-d * sigma);

    // Smooth far-plane extinction so terrain chunks dissolve seamlessly into KelpSky by 560 m
    float farBlend = smoothstep(340.0, 560.0, d);
    transmittance *= (1.0 - farBlend);

    float3 rayDir = normalize(worldPos - camPos);
    float skyDepth = evalKelpSkyDepth(camDepth, rayDir);
    float scatterDepth = mix(avgDepth, skyDepth, smoothstep(220.0, 520.0, d));
    float3 inScatter = evalKelpInScatterColor(scatterDepth, rayDir, sunD, effort);
    return radiance * transmittance + inScatter * (1.0 - transmittance);
}

// Periodic animated underwater sunlight caustics projected along sunDir.
// Uses crisp dual-layer periodic Voronoi within 140 m and cheap periodic wave interference farther out.
// Every time drift and phase wraps modulo its own exact period (zero 256 s animation snap!).
inline float evalKelpCaustics(float3 canonPos, float3 sunD, float depthMeters, float time, float viewDist) {
    float depthFade = exp(-max(0.0, depthMeters) * 0.030);
    if (depthFade < 0.015) { return 0.0; }

    // Project point up onto sea surface plane along sunD (strictly periodic over 3200 m!)
    float2 projXZ = canonPos.xz - sunD.xz * (max(0.0, depthMeters) / max(0.35, sunD.y));
    // Scale 0.25 -> 3200 * 0.25 = 800 exact integer period!
    float2 p = projXZ * 0.25;
    const float TWO_PI = 6.28318530718;

    float nearBlend = 1.0 - smoothstep(95.0, 145.0, viewDist);
    float caustic = 0.0;
    if (nearBlend > 0.01) {
        float2 driftA = float2(fmod(time * 0.24, 800.0), -fmod(time * 0.19, 800.0));
        float2 driftB = float2(-fmod(time * 0.17, 1200.0), fmod(time * 0.22, 1200.0));
        float4 vA = voronoi2D(p + driftA, 800.0);
        float4 vB = voronoi2D(p * 1.5 + driftB, 1200.0);
        float ridgeA = exp(-vA.y * 5.8);
        float ridgeB = exp(-vB.y * 5.2);
        caustic = (ridgeA * 0.62 + ridgeB * 0.52) * nearBlend;
    }
    if (nearBlend < 0.99) {
        float k0 = TWO_PI / 3200.0;
        float2 a = projXZ * k0;
        float ph1 = fmod(time * 1.4, TWO_PI);
        float ph2 = fmod(time * 1.1, TWO_PI);
        float ph3 = fmod(time * 1.8, TWO_PI);
        float w1 = sin(a.x * 160.0 + a.y * 120.0 + ph1) * cos(a.x * 110.0 - a.y * 150.0 - ph2);
        float w2 = sin(a.x * 230.0 - a.y * 190.0 - ph3);
        float waveC = pow(max(0.0, 0.5 + 0.35 * w1 + 0.25 * w2), 2.4);
        caustic += waveC * (1.0 - nearBlend) * 0.72;
    }
    return clamp(caustic * depthFade, 0.0, 1.35);
}
