// MARK: - Compact Roadside Section Sign Pass (High-DPI Mipmapped Typography + Reflective Metal)

vertex ShadowWorldOut shadowSignVertex(VertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
    ShadowWorldOut out;
    out.clipPos = u.lightViewProjection * float4(in.position, 1.0);
    return out;
}

vertex WorldOut sectionSignVertex(VertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
    WorldOut out;
    float4 worldPos = float4(in.position, 1.0);
    out.worldPos = worldPos.xyz;
    out.localPos = in.position;
    out.worldNormal = normalize(in.normal);
    out.localNormal = normalize(in.normal);
    out.clipPos = u.viewProjection * worldPos;
    out.color = in.color;
    out.uv = in.uv;
    out.extra = in.extra;
    out.viewDist = length(worldPos.xyz - u.cameraPos.xyz);
    return out;
}

fragment SceneFragOut sectionSignFragment(
    WorldOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    depth2d_array<float> shadowMap [[texture(0)]],
    texture2d_array<float> signTextures [[texture(1)]]
) {
    constexpr sampler signSampler(
        coord::normalized,
        filter::linear,
        mip_filter::linear,
        max_anisotropy(8),
        address::clamp_to_edge
    );

    int style = int(round(u.forwardDir.w));
    uint sliceIdx = uint(max(0, int(round(in.extra.x))));
    bool isFace = (in.extra.y > 0.5);

    float3 n = normalize(in.worldNormal);
    float3 sunD = normalize(u.sunDir.xyz);
    float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
    float3 halfVec = normalize(sunD + viewDir);
    // Sign texture array uses .rgba8Unorm_srgb (linear GPU mipmaps + hardware sRGB->linear decode)
    float3 baseLin = isFace
        ? signTextures.sample(signSampler, in.uv, sliceIdx).rgb
        : srgbToLinear(in.color.rgb);

    bool isAlpine = (style == 1);
    float3 sunLight = isAlpine ? float3(3.35, 3.18, 2.82) : float3(3.25, 2.92, 2.24);
    float3 skyAmb = evalDiffuseIBL(n, isAlpine);
    // Offset shadow lookup 32cm toward the sun so the thin 7.2cm sign plate & 5.2cm post never
    // self-shadow across coarse shadow texels while still receiving real tree & mountain shadows!
    float shadow = sampleShadow(in.worldPos + sunD * 0.32, n, sunD, in.viewDist, u, shadowMap, 0.025);

    float3 col;
    if (isFace) {
        // Retro-reflective highway enamel stays crisp and easily readable without distant HDR bloom flicker
        float closeFactor = smoothstep(240.0, 35.0, in.viewDist);
        float wrapNdl = clamp((dot(n, sunD) + 0.55) / 1.55, 0.0, 1.0) * mix(0.55, 1.0, shadow);
        float retroGlow = pow(max(0.0, dot(n, viewDir)), 1.6) * (0.10 + 0.18 * closeFactor);
        float spec = pow(max(0.0, dot(n, halfVec)), 42.0) * 0.14 * shadow * closeFactor;
        col = baseLin * (skyAmb * 1.15 + sunLight * wrapNdl * 0.76 + retroGlow) + sunLight * spec;
    } else {
        // Brushed galvanized steel post & anodized aluminum backing (attenuate thin-post subpixel spec at range)
        float postSpecFade = smoothstep(110.0, 20.0, in.viewDist);
        float ndl = max(0.0, dot(n, sunD)) * mix(0.38, 1.0, shadow);
        float ndv = clamp(dot(n, viewDir), 0.04, 1.0);
        float fres = 0.22 + 0.45 * pow(1.0 - ndv, 3.8);
        float3 envRefl = evalSpecularIBL(reflect(-viewDir, n), 0.28, sunD, isAlpine);
        float spec = pow(max(0.0, dot(n, halfVec)), 36.0) * 0.55 * shadow * postSpecFade;
        col = baseLin * (skyAmb * 0.85 + sunLight * ndl * 0.88) + envRefl * (baseLin * fres * mix(0.5, 1.0, shadow)) + sunLight * spec;
    }

    if (style == 3) {
        float signWeather = evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz);
        col = skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, signWeather);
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
