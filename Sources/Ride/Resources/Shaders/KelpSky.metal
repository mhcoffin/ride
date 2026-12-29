// MARK: - Kelp World Fullscreen Underwater Backdrop & Overhead Snell's Window

vertex SkyOut kelpSkyVertex(uint vid [[vertex_id]]) {
    float2 positions[3] = {
        float2(-1.0, -1.0),
        float2( 3.0, -1.0),
        float2(-1.0,  3.0)
    };
    SkyOut out;
    out.clipPos = float4(positions[vid], 0.0, 1.0);
    out.ndc = positions[vid];
    return out;
}

fragment SceneFragOut kelpSkyFragment(
    SkyOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    constant KelpUniforms& ku [[buffer(1)]]
) {
    float4 farClip = float4(in.ndc.x, in.ndc.y, 0.0, 1.0);
    float4 worldFar = u.invViewProjection * farClip;
    float3 rayDir = normalize(worldFar.xyz / worldFar.w - u.cameraPos.xyz);

    float t = u.cameraPos.w;
    float3 sunD = normalize(u.sunDir.xyz);
    float effort = clamp(ku.mantaVelAndEffort.w, 0.0, 1.0);
    float visScale = max(0.35, ku.waterOptics.y);
    float surfaceY = ku.waterOptics.x;
    float camDepth = max(0.1, surfaceY - u.cameraPos.y);

    // Baseline pelagic water column background (matches Beer-Lambert far asymptote bit-for-bit via evalKelpSkyDepth)
    float skyDepth = evalKelpSkyDepth(camDepth, rayDir);
    float3 col = evalKelpInScatterColor(skyDepth, rayDir, sunD, effort);

    // Overhead Snell's window & rippling ocean surface when looking upward
    if (rayDir.y > 0.004) {
        float tHit = (surfaceY - u.cameraPos.y) / rayDir.y;
        float2 hitXZ = u.cameraPos.xz + rayDir.xz * min(tHit, 620.0);

        // Strictly periodic wave normal over 3200 m ocean surface with exact 2π-wrapped phase per harmonic (zero 256 s snap!)
        const float TWO_PI = 6.28318530718;
        float k0 = TWO_PI / 3200.0;
        float2 a = hitXZ * k0;
        float phX1 = fmod(t * 1.15, TWO_PI);
        float phX2 = fmod(t * 1.75, TWO_PI);
        float phX3 = fmod(t * 2.40, TWO_PI);
        float phZ1 = fmod(t * 1.05, TWO_PI);
        float phZ2 = fmod(t * 1.65, TWO_PI);
        float phZ3 = fmod(t * 2.25, TWO_PI);
        float dx = cos(a.x * 48.0 + a.y * 32.0 + phX1) * 0.095
                 + sin(a.x * 112.0 - a.y * 84.0 - phX2) * 0.055
                 + cos(a.x * 210.0 + a.y * 170.0 + phX3) * 0.032;
        float dz = sin(a.x * 40.0 - a.y * 56.0 - phZ1) * 0.095
                 + cos(a.x * 96.0 + a.y * 124.0 + phZ2) * 0.055
                 + sin(a.x * 190.0 - a.y * 230.0 - phZ3) * 0.032;
        float3 surfN = normalize(float3(dx, -1.0, dz)); // downward-facing underside normal

        // Snell's critical angle from water (n=1.333) to air (n=1.0): cos(theta_c) = sqrt(1 - (1/1.333)^2) ≈ 0.661
        float cosTheta = max(0.0, dot(rayDir, -surfN));
        float snellWindow = smoothstep(0.60, 0.74, cosTheta);
        float fresnelTIR = 1.0 - snellWindow;

        // Bright sunlit sky refracted through Snell's window + shimmering solar disc glints
        float3 refractedDir = normalize(float3(rayDir.x * 1.333, sqrt(max(0.02, 1.0 - min(0.98, dot(rayDir.xz, rayDir.xz) * 1.777))), rayDir.z * 1.333));
        float sunSpec = pow(max(0.0, dot(refractedDir, sunD)), 36.0);
        float sunSparkle = pow(max(0.0, dot(normalize(rayDir + float3(dx * 1.6, 0.0, dz * 1.6)), sunD)), 96.0);
        float3 windowSky = mix(float3(0.32, 0.86, 0.96), float3(1.18, 1.42, 1.48), clamp(cosTheta * 0.72 + sunSpec * 0.65, 0.0, 1.0));
        windowSky += float3(2.2, 2.35, 2.15) * (sunSpec * 0.65 + sunSparkle * 1.45);

        // Total internal reflection outside Snell's window reflects the deep sapphire/emerald ocean floor below
        float rippleSheen = 0.5 + 0.5 * (dx * 5.0 - dz * 4.0);
        float3 tirReflect = mix(float3(0.008, 0.065, 0.145), float3(0.032, 0.19, 0.28), rippleSheen * exp(-camDepth * 0.020));

        float3 surfaceCol = mix(tirReflect, windowSky, snellWindow) + float3(0.18, 0.55, 0.68) * fresnelTIR * rippleSheen * 0.18;

        // Attenuate surface radiance through the intervening water column using Beer-Lambert law
        float avgD = camDepth * 0.5;
        float depthDensity = (1.0 + smoothstep(35.0, 115.0, avgD) * 0.32) / visScale;
        float3 sigma = float3(0.028, 0.0115, 0.0072) * depthDensity;
        float3 trans = exp(-min(tHit, 560.0) * sigma) * (1.0 - smoothstep(260.0, 520.0, tHit));
        col = surfaceCol * trans + col * (1.0 - trans);
    }

    SceneFragOut out;
    out.color = float4(col, 1.0);
    out.waterMask = 0.0;
    return out;
}
