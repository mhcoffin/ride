// Linear HDR atmospheric perspective & seamless dissolve into physical sky + multi-km alpine backdrop (Forest & River Valley)
float3 naturalAtmosphericFog(float3 col, float viewDist, float3 worldPos, float3 cameraPos, float3 sunDir, bool isRiverValley, constant RiverValleyFloorProfile& profile, float visualTime = 0.0, float2 pixel = float2(0.0)) {
    float3 rayDir = normalize(worldPos - cameraPos);
    float sunAmt = max(0.0, dot(rayDir, sunDir));
    float3 coolMist = float3(0.410, 0.575, 0.755);
    float3 warmMist = float3(0.920, 0.740, 0.490);
    float3 fogColor = mix(coolMist, warmMist, pow(sunAmt, 3.0) * 0.58);

    // Gentle valley height fog + crisp aerial perspective
    float heightFade = exp(-max(0.0, worldPos.y - cameraPos.y + 8.0) * 0.013);
    float fogDensity = (isRiverValley ? 0.00065 : 0.00165) * (0.72 + 0.40 * heightFade);
    float fog = 1.0 - exp(-pow(viewDist * fogDensity, 1.38));
    float3 fogged = mix(col, fogColor, clamp(fog, 0.0, 0.84));

    // Smoothly dissolve into exact physical sky + distant multi-km alpine ranges before farZ (1150m) -> ZERO pop-in!
    float horizonDissolve = smoothstep(isRiverValley ? 900.0 : 760.0, 1110.0, viewDist);
    if (horizonDissolve > 0.001) {
        float ign = fract(52.9829189 * fract(dot(pixel, float2(0.06711056, 0.00583715))));
        float3 exactSky = evalForestSkyBase(rayDir, sunDir);
        float3 backdrop = isRiverValley
            ? evalRiverValleySkyBackdrop(rayDir, cameraPos, sunDir, visualTime, ign, profile)
            : evalDistantAlpineRanges(exactSky, rayDir, cameraPos, sunDir, false, false);
        return mix(fogged, backdrop, horizonDissolve);
    }
    return fogged;
}

// Linear HDR atmospheric perspective & seamless dissolve into physical sky + multi-km alpine backdrop (Alpine High)
float3 alpineAtmosphericFog(float3 col, float viewDist, float3 worldPos, float3 cameraPos, float3 sunDir) {
    float3 rayDir = normalize(worldPos - cameraPos);
    float sunAmt = max(0.0, dot(rayDir, sunDir));
    float3 crispBlue = float3(0.450, 0.665, 0.905);
    float3 warmSun   = float3(0.950, 0.845, 0.660);
    float3 fogColor  = mix(crispBlue, warmSun, pow(sunAmt, 4.0) * 0.48);

    // High-altitude crisp air: clear foreground/midground depth with smooth atmospheric veil
    float heightFade = exp(-max(0.0, worldPos.y - cameraPos.y + 12.0) * 0.015);
    float fogDensity = 0.00125 * (0.74 + 0.34 * heightFade);
    float fog = 1.0 - exp(-pow(viewDist * fogDensity, 1.45));
    float3 fogged = mix(col, fogColor, clamp(fog, 0.0, 0.80));

    // Smoothly dissolve into exact physical alpine sky + distant multi-km ranges before farZ (1150m) -> ZERO pop-in!
    float horizonDissolve = smoothstep(780.0, 1115.0, viewDist);
    if (horizonDissolve > 0.001) {
        float3 exactSky = evalAlpineSkyBase(rayDir, sunDir);
        float3 backdrop = evalDistantAlpineRanges(exactSky, rayDir, cameraPos, sunDir, true, false);
        return mix(fogged, backdrop, horizonDissolve);
    }
    return fogged;
}
