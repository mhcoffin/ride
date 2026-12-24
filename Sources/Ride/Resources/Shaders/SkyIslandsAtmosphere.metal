inline float evalSkyWorkoutEnergy(float4 skyWorkoutParams) {
    return clamp(skyWorkoutParams.x + skyWorkoutParams.y * 0.28 - skyWorkoutParams.z * 0.22, 0.0, 1.15);
}

// Evaluates spatially continuous atmospheric weather severity [0..1] across an approaching horizon front:
//   0.0 = radiant sunlit calm (Recovery)
//   0.5 = crisp high-contrast mountain wind (Tempo / Sweet Spot)
//   1.0 = brooding high-altitude storm squall (Threshold / VO2 / Anaerobic)
inline float evalSkySpatialWeather(float localEnergy, float4 weatherFront, float forwardDist) {
    float localW = clamp(localEnergy, 0.0, 1.0);
    float aheadW = clamp(weatherFront.x, 0.0, 1.0);
    if (abs(aheadW - localW) <= 1e-4) {
        return localW;
    }
    float frontDist = max(0.0, weatherFront.y);
    float frontBand = max(35.0, weatherFront.z);
    float mask = smoothstep(frontDist - frontBand, frontDist + frontBand, forwardDist);
    return mix(localW, aheadW, mask);
}

inline float evalSkyPointWeather(float localEnergy, float4 weatherFront, float3 worldPos, float3 cameraPos, float3 forwardDir) {
    float2 fwdXZ = forwardDir.xz;
    float fwdLen = length(fwdXZ);
    float2 camFwdH = (fwdLen > 1e-4) ? (fwdXZ / fwdLen) : float2(0.0, -1.0);
    float fwdDist = max(0.0, dot(worldPos.xz - cameraPos.xz, camFwdH));
    return evalSkySpatialWeather(localEnergy, weatherFront, fwdDist);
}

inline float evalSkyDomeWeather(float localEnergy, float4 weatherFront, float3 rayDir, float3 forwardDir) {
    float2 fwdXZ = forwardDir.xz;
    float fwdLen = length(fwdXZ);
    float2 camFwdH = (fwdLen > 1e-4) ? (fwdXZ / fwdLen) : float2(0.0, -1.0);
    float2 rayXZ = rayDir.xz;
    float rayLen = length(rayXZ);
    float2 rayH = (rayLen > 1e-4) ? (rayXZ / rayLen) : camFwdH;
    float fwdAlign = max(0.0, dot(rayH, camFwdH));
    float skyForwardDist = (220.0 / max(0.035, max(0.0, rayDir.y))) * (0.55 + 0.45 * fwdAlign);
    return evalSkySpatialWeather(localEnergy, weatherFront, skyForwardDist);
}

inline float3 evalSkySunLight(float weather) {
    float w = pow(clamp(weather, 0.0, 1.0), 0.92);
    return mix(float3(3.52, 3.40, 3.08), float3(1.52, 1.66, 1.96), w);
}

inline float3 evalSkyAmbientTint(float weather) {
    float w = pow(clamp(weather, 0.0, 1.0), 0.92);
    return mix(float3(1.06, 1.09, 1.13), float3(0.46, 0.56, 0.80), w);
}

// Dynamic high-altitude Sky Islands sky dome:
// radiant warm summer cerulean in Recovery (0) -> dramatic brooding thunderhead slate-indigo in Threshold/VO2 (1)!
float3 evalSkyIslandsSkyBase(float3 rayDir, float3 sunD, float skyWeather = 0.0) {
    float h = clamp(rayDir.y, -0.45, 1.0);
    float sinE = max(0.0, h);
    float cosTheta = dot(rayDir, sunD);
    float sunDot = max(0.0, cosTheta);
    float w = pow(clamp(skyWeather, 0.0, 1.0), 0.88);

    float3 zenithCol   = mix(float3(0.014, 0.108, 0.585), float3(0.010, 0.022, 0.088), w);
    float3 midSkyCol   = mix(float3(0.062, 0.305, 0.875), float3(0.034, 0.068, 0.162), w);
    float3 paleHoriz   = mix(float3(0.505, 0.735, 0.985), float3(0.135, 0.195, 0.295), w);
    float3 sunAureole  = mix(float3(0.980, 0.950, 0.840), float3(0.620, 0.680, 0.780), w);

    float3 col = mix(paleHoriz, midSkyCol, smoothstep(0.008, 0.20, pow(sinE, 0.72)));
    col = mix(col, zenithCol, smoothstep(0.16, 0.74, sinE));

    // Radiant warm solar aureole in recovery -> muted storm-break silver glare in hard intervals
    float horizonGlow = exp(-sinE * 5.0);
    col += sunAureole * pow(sunDot, 7.0) * (0.15 + 0.24 * horizonGlow) * mix(1.05, 0.45, w);
    col += mix(float3(1.62, 1.52, 1.32), float3(0.82, 0.86, 0.94), w) * pow(sunDot, 44.0) * mix(0.76, 0.36, w);

    // Bright sunlit azure-white horizon haze -> deep brooding storm chasm below rifts during hard efforts
    if (h < 0.0) {
        float3 lowerTop = mix(float3(0.49, 0.71, 0.96), float3(0.12, 0.18, 0.28), w);
        float3 lowerBot = mix(float3(0.08, 0.23, 0.56), float3(0.02, 0.04, 0.10), w);
        float3 lowerCloudMist = mix(lowerTop, lowerBot, smoothstep(0.0, -0.38, h));
        lowerCloudMist += mix(float3(0.24, 0.25, 0.26), float3(0.08, 0.10, 0.14), w) * pow(sunDot, 4.0) * 0.30;
        col = mix(col, lowerCloudMist, smoothstep(0.0, -0.18, h));
    }
    return max(col, float3(0.0));
}

// Dynamic aerial perspective for Sky Islands: crystal-clear sunlit azure haze in Recovery -> moody slate storm mist in VO2,
// dissolving seamlessly into exact physical sky before 4200 m maxDist / 4500 m farZ -> ZERO pop-in!
float3 skyIslandsAtmosphericFog(float3 col, float viewDist, float3 worldPos, float3 cameraPos, float3 sunDir, float skyWeather = 0.0) {
    float3 rayDir = normalize(worldPos - cameraPos);
    float sunAmt = max(0.0, dot(rayDir, sunDir));
    float w = pow(clamp(skyWeather, 0.0, 1.0), 0.88);
    float3 coolHaze = mix(float3(0.490, 0.720, 0.975), float3(0.130, 0.188, 0.288), w);
    float3 sunHaze  = mix(float3(0.880, 0.940, 1.000), float3(0.320, 0.380, 0.480), w);
    float3 fogColor = mix(coolHaze, sunHaze, 0.34 + pow(sunAmt, 3.0) * mix(0.56, 0.32, w));

    float fogDensity = mix(0.00038, 0.00058, w);
    float fog = 1.0 - exp(-pow(viewDist * fogDensity, 1.28));
    float3 fogged = mix(col, fogColor, clamp(fog, 0.0, 0.82));

    float horizonDissolve = smoothstep(2950.0, 4150.0, viewDist);
    if (horizonDissolve > 0.001) {
        float3 exactSky = evalSkyIslandsSkyBase(rayDir, sunDir, skyWeather);
        return mix(fogged, exactSky, horizonDissolve);
    }
    return fogged;
}

// Fast 2-octave 2D FBM helper for smooth macro weather & cirrus envelopes (2x faster than 4-octave fbm2).
inline float fbm2Fast2(float2 p) {
    return 0.64 * vnoise2(p) + 0.36 * vnoise2(p * 2.06 + float2(17.1, 31.7));
}

// Sweeping, wind-combed fibrous high-altitude cirrus (serene white sunlit wisps -> brooding wind-sheared storm anvil!).
float3 evalSkyIslandsSkyWithCirrus(float3 rayDir, float3 camPos, float3 sunD, float t, float skyWeather = 0.0, float wispOffset = 0.0) {
    float3 col = evalSkyIslandsSkyBase(rayDir, sunD, skyWeather);
    float h = rayDir.y;
    if (h <= 0.010) { return col; }

    float cosTheta = dot(rayDir, sunD);
    float sunDot = max(0.0, cosTheta);
    float w = pow(clamp(skyWeather, 0.0, 1.0), 0.88);

    // Curved-atmosphere projection onto high-altitude cirrus deck (~9.5 km); omits camPos.xz so ±3200 m wrap has zero jump!
    float cDist = 9500.0 / (h + 0.072);
    const float2 windDir  = float2(0.80, -0.60);
    const float2 windPerp = float2(0.60,  0.80);
    float2 worldXZ = rayDir.xz * cDist + windDir * (t * 24.0 + wispOffset * 28.0);
    float2 pBase = worldXZ * 0.000105;

    // Wind-aligned basis with gentle sweeping jet-stream curvature
    float2 pWind = float2(dot(pBase, windDir), dot(pBase, windPerp));
    float2 sweepWarp = float2(
        fbm2Fast2(pBase * 0.72 + float2(3.7, -5.2)) - 0.5,
        fbm2Fast2(pBase * 0.72 + float2(-6.1, 4.4)) - 0.5
    );
    float2 pFlow = pWind + float2(sweepWarp.x * 0.62, sweepWarp.y * 0.44);

    // Broad broken cirrus patch envelope leaving open cobalt-azure sky windows between sweeping fibrous plumes
    float plumePatchA = smoothstep(0.28, 0.74, fbm2Fast2(float2(pFlow.x * 0.36, pFlow.y * 0.68) + float2(-4.2, 9.1)));
    float plumePatchB = smoothstep(0.26, 0.76, fbm2Fast2(float2(pFlow.x * 0.58 + 7.3, pFlow.y * 1.05 - 3.8)));

    // Layer A: Primary windswept feathery cirrus fibratus plumes (anisotropic multi-octave fibrous strands)
    float2 pFibA = float2(pFlow.x * 0.58, pFlow.y * 2.15);
    float2 combWarpA = float2(
        vnoise2(float2(pFlow.x * 1.4, pFlow.y * 3.8) + float2(8.3, -2.7)) - 0.5,
        vnoise2(float2(pFlow.x * 1.4, pFlow.y * 3.8) + float2(-5.4, 6.1)) - 0.5
    );
    float2 pFibAWarped = pFibA + float2(combWarpA.x * 0.42, combWarpA.y * 0.52);
    float strandA = fbm2(pFibAWarped);
    float hairA   = fbm2Fast2(float2(pFlow.x * 1.25, pFlow.y * 6.8) + combWarpA * 0.95);
    // Band-limit high-frequency cirrus strands near the horizon (h < 0.16) to prevent sub-pixel yaw shimmer
    float fineCirrusFade = smoothstep(0.06, 0.16, h);
    float tuftA   = mix(0.5, vnoise2(float2(pFlow.x * 2.8, pFlow.y * 13.5) + float2(3.1, -9.4)), fineCirrusFade);
    float fibA    = strandA * 0.50 + hairA * 0.34 + tuftA * 0.16;
    float coreA   = smoothstep(0.43, 0.78, fibA);
    float veilA   = smoothstep(0.30, 0.68, strandA) * 0.42;
    float cirrusA = max(coreA, veilA) * plumePatchA * (0.45 + 0.55 * plumePatchB);

    // Layer B: Secondary sheared feathery mare's-tail cross-wisps (~18 deg rotated for natural layered altitude)
    float2 pRotB = float2(pFlow.x * 0.951 - pFlow.y * 0.309, pFlow.x * 0.309 + pFlow.y * 0.951);
    float2 pFibB = float2(pRotB.x * 0.82 + 5.1, pRotB.y * 3.35 - 3.4);
    float strandB = fbm2Fast2(pFibB + float2(sweepWarp.y * 0.38, -sweepWarp.x * 0.45));
    float hairB   = mix(0.5, fbm2Fast2(float2(pRotB.x * 1.95, pRotB.y * 9.8) + float2(11.4, -7.2)), fineCirrusFade);
    float bandEnvB = smoothstep(0.32, 0.74, vnoise2(float2(pRotB.x * 0.45, pRotB.y * 0.88) + float2(6.8, 2.3)));
    float cirrusB = smoothstep(0.42, 0.82, strandB * 0.56 + hairB * 0.44) * bandEnvB * 0.86;

    // 1-tap directional sun-side offset carves crisp sunlit white leading rims vs cool pale-azure undersides
    float2 sunWindOff = float2(dot(sunD.xz, windDir), dot(sunD.xz, windPerp)) * 0.20;
    float sunSampleA = fbm2Fast2(pFibAWarped + float2(sunWindOff.x * 0.58, sunWindOff.y * 2.15));
    float selfLit = clamp(0.58 + (strandA - sunSampleA) * 2.25, 0.12, 1.0);

    // Stratified distant misty veil compressing upper clouds smoothly into the pale-blue horizon
    float horizVeil = smoothstep(0.42, 0.82, fbm2Fast2(float2(pFlow.x * 0.48, pFlow.y * 4.4)))
                    * smoothstep(0.010, 0.058, h) * (1.0 - smoothstep(0.085, 0.22, h)) * 0.32;

    float elevFade = smoothstep(0.016, 0.11, h) * (1.0 - smoothstep(0.76, 0.99, h) * 0.20);
    float stormAnvil = smoothstep(0.20, 0.85, fbm2Fast2(float2(pFlow.x * 0.42, pFlow.y * 0.92) + float2(2.1, -3.7))) * w * 0.36;
    float cirrusDens = clamp(((cirrusA + cirrusB * (1.0 - cirrusA * 0.38)) * (1.0 + 0.32 * w) + stormAnvil) * elevFade + horizVeil * (1.0 + 0.55 * w), 0.0, 1.0);

    if (cirrusDens > 0.002) {
        float fwdGlow   = pow(sunDot, 2.8);
        float silverRim = pow(sunDot, 8.0);
        float3 calmShadow  = mix(float3(0.58, 0.72, 0.92), float3(0.80, 0.88, 0.98), smoothstep(0.05, 0.55, fwdGlow));
        float3 stormShadow = mix(float3(0.11, 0.14, 0.22), float3(0.22, 0.27, 0.37), smoothstep(0.05, 0.55, fwdGlow));
        float3 shadowTone  = mix(calmShadow, stormShadow, w);

        float3 calmLit     = mix(float3(1.26, 1.32, 1.40), float3(1.66, 1.66, 1.64), fwdGlow);
        float3 stormLit    = mix(float3(0.46, 0.54, 0.66), float3(0.88, 0.92, 0.98), fwdGlow);
        float3 brightLit   = mix(calmLit, stormLit, w);
        float3 whiteTip    = mix(float3(1.74, 1.76, 1.78), float3(0.96, 1.02, 1.12), w);

        float thinFeather = 1.0 - smoothstep(0.20, 0.82, cirrusDens);
        float3 cCol = mix(shadowTone, brightLit, clamp(selfLit * 0.74 + fwdGlow * 0.34 + thinFeather * 0.24, 0.0, 1.0));
        cCol = mix(cCol, whiteTip, clamp(coreA * 0.46 + cirrusB * 0.48 + thinFeather * 0.20, 0.0, 0.70) * (0.45 + 0.55 * selfLit));
        cCol += mix(float3(0.95, 0.97, 1.00), float3(1.12, 1.16, 1.24), w) * silverRim * (0.35 + 0.65 * thinFeather) * (0.42 + 0.36 * w);

        float horizMix = smoothstep(0.014, 0.12, h);
        col = mix(col, cCol, cirrusDens * mix(0.38, mix(0.72, 0.86, w), horizMix));
    }
    return col;
}
