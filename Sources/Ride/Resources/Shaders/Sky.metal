// MARK: - Fullscreen Sky Pass

vertex SkyOut skyVertex(uint vid [[vertex_id]]) {
    // Fullscreen triangle covering NDC [-1, 1]
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    SkyOut out;
    // Reversed-Z far plane sits at z = 0.0 (depth write disabled via skyDepthState)
    out.clipPos = float4(positions[vid], 0.0, 1.0);
    out.ndc = positions[vid];
    return out;
}

fragment SceneFragOut skyFragment(SkyOut in [[stage_in]], constant RideUniforms& u [[buffer(0)]]) {
    // Reconstruct world-space ray direction from NDC at the Reversed-Z far plane (z = 0.0)
    float4 farClip = float4(in.ndc.x, in.ndc.y, 0.0, 1.0);
    float4 worldFar = u.invViewProjection * farClip;
    float3 rayDir = normalize(worldFar.xyz / worldFar.w - u.cameraPos.xyz);

    int style = int(round(u.forwardDir.w));
    bool isAlpine = (style == 1);
    bool isRiverValley = (style == 2);
    bool isSkyIslands = (style == 3);
    float t = u.cameraPos.w;
    float3 sunD = normalize(u.sunDir.xyz);

    float3 col;
    if (isSkyIslands) {
        float skyEnergy = evalSkyWorkoutEnergy(u.skyWorkoutParams);
        float skyWeather = evalSkyDomeWeather(skyEnergy, u.skyWeatherFront, rayDir, u.forwardDir.xyz);
        col = evalSkyIslandsSkyWithCirrus(rayDir, u.cameraPos.xyz, sunD, t, skyWeather, u.skyWorkoutParams.w);
        float sunDot = max(0.0, dot(rayDir, sunD));
        float discScale = mix(14.0, 4.2, pow(clamp(skyWeather, 0.0, 1.0), 0.88));
        col += mix(float3(1.00, 0.98, 0.90), float3(0.86, 0.91, 1.00), skyWeather) * smoothstep(0.9988, 0.9997, sunDot) * discScale;
    } else if (isRiverValley) {
        float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
        col = evalRiverValleySkyBackdrop(rayDir, u.cameraPos.xyz, sunD, t, ign, u.riverFloorProfile);
    } else {
        // 1. Physical Rayleigh + Mie + Ozone Sky Dome
        col = evalPhysicalSkyBase(rayDir, sunD, isAlpine);

        // Crisp physical HDR solar disc (triggers restrained atmospheric bloom halo)
        float sunDot = max(0.0, dot(rayDir, sunD));
        float3 discCol = isAlpine ? float3(1.00, 0.96, 0.88) : float3(1.00, 0.92, 0.76);
        col += discCol * smoothstep(0.9991, 0.99975, sunDot) * (isAlpine ? 11.5 : 10.5);

        // 2. Raymarched 3D Volumetric Cumulus + High-Altitude Fibrous Cirrus (IGN-jittered for silky smooth TAA/MSAA!)
        float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
        col = evalVolumetricSkyClouds(col, rayDir, u.cameraPos.xyz, sunD, t, ign, isAlpine);

        // 3. True 3D Heightfield-Raymarched Multi-Kilometer Eroded Alpine Cordillera Backdrop
        col = evalDistantAlpineRanges(col, rayDir, u.cameraPos.xyz, sunD, isAlpine, isRiverValley);
    }

    SceneFragOut out;
    out.color = float4(col, 1.0);
    out.waterMask = 0.0;
    return out;
}
