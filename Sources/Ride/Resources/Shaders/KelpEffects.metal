// MARK: - Kelp World Translucent Underwater Currents, Hydrothermal Plumes, Wingtip Bubbles & Forecast Streamlines

vertex WorldOut kelpEffectsVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    constant KelpUniforms& ku [[buffer(3)]]
) {
    WorldOut out;
    float4 worldPos = u.modelMatrix * float4(in.position, 1.0);
    out.clipPos = u.viewProjection * worldPos;
    out.worldPos = worldPos.xyz;
    out.localPos = in.position;
    out.worldNormal = normalize((u.modelMatrix * float4(in.normal, 0.0)).xyz);
    out.localNormal = in.normal;
    out.color = in.color;
    out.uv = in.uv;
    out.extra = in.extra; // x = kind (1=vent, 2=downwelling, 3=jetCurrent, 4=wingtipBubbles, 7=forecast), y = flow/prom, z = phase, w = span/wavefront
    out.viewDist = length(worldPos.xyz - u.cameraPos.xyz);
    return out;
}

fragment float4 kelpEffectsFragment(
    WorldOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    constant KelpUniforms& ku [[buffer(1)]]
) {
    int kind = int(round(in.extra.x));
    float flowCoord = in.extra.y;
    float phase = in.extra.z;
    float spanOrWave = in.extra.w;
    float t = u.cameraPos.w;
    float3 sunD = normalize(u.sunDir.xyz);
    float effort = clamp(ku.mantaVelAndEffort.w, 0.0, 1.0);
    float prom = clamp(ku.waterOptics.w > 0.0 ? ku.waterOptics.w : 1.0, 0.5, 2.5);
    float boost = clamp((prom - 1.0) / 1.5, 0.0, 1.0);
    const float TWO_PI = 6.28318530718;

    float3 col = float3(0.0);
    float alpha = 0.0;

    if (kind == 1) {
        // Hydrothermal Rising Mineral-Amber & Sparkling Bubble Updraft Plume
        float across = clamp(in.uv.x, 0.0, 1.0);
        float edgeFade = pow(max(0.0, sin(across * 3.14159265)), mix(1.35, 0.85, boost));
        float endFade = smoothstep(0.0, 0.14, flowCoord) * (1.0 - smoothstep(0.82, 1.0, flowCoord));
        float scrollPh = fmod(t * 2.8, TWO_PI);
        float bandWave = 0.5 + 0.5 * sin(flowCoord * 18.0 - scrollPh + phase);
        float bubbleY = fmod(flowCoord * 12.0 - t * 1.45, 64.0);
        if (bubbleY < 0.0) bubbleY += 64.0;
        float bubbles = smoothstep(0.76, 0.94, vnoise2Periodic(float2(across * 8.0 + phase, bubbleY), 64.0));
        float shimmer = vnoise2Periodic(float2(across * 4.0, fmod(flowCoord * 6.0 - t * 0.9, 64.0) + 64.0), 64.0);

        float3 warmMineral = mix(float3(1.15, 0.56, 0.14), float3(1.55, 0.82, 0.24), clamp(bandWave * 0.6 + shimmer * 0.4, 0.0, 1.0));
        float3 bubbleGlint = float3(1.45, 1.38, 1.12) * bubbles;
        col = warmMineral + bubbleGlint * 1.25;
        float distFade = smoothstep(4.0, 14.0, in.viewDist) * (1.0 - smoothstep(260.0, 440.0, in.viewDist));
        alpha = clamp((0.14 + 0.24 * bandWave * shimmer + bubbles * 0.34) * prom * edgeFade * endFade * distFade, 0.0, 0.72);
    } else if (kind == 2) {
        // Cool Sapphire Descending Downwelling Curtain
        float across = clamp(in.uv.x, 0.0, 1.0);
        float edgeFade = pow(max(0.0, sin(across * 3.14159265)), mix(1.35, 0.85, boost));
        float endFade = smoothstep(0.0, 0.14, flowCoord) * (1.0 - smoothstep(0.82, 1.0, flowCoord));
        float scrollPh = fmod(t * 2.4, TWO_PI);
        float bandWave = 0.5 + 0.5 * sin(flowCoord * 16.0 + scrollPh + phase);
        float veilY = fmod(flowCoord * 8.0 + t * 1.15, 64.0);
        float veil = vnoise2Periodic(float2(across * 4.0 + phase, veilY), 64.0);

        col = mix(float3(0.08, 0.26, 0.96), float3(0.24, 0.52, 1.28), clamp(bandWave * 0.55 + veil * 0.45, 0.0, 1.0));
        float distFade = smoothstep(4.0, 14.0, in.viewDist) * (1.0 - smoothstep(260.0, 440.0, in.viewDist));
        alpha = clamp((0.12 + 0.24 * bandWave * veil) * prom * edgeFade * endFade * distFade, 0.0, 0.68);
    } else if (kind == 3) {
        // Sweeping Ocean Jet Current: Sparkling Turquoise-Silver Bubble & Plankton Streamlines
        float across = clamp(in.uv.x, 0.0, 1.0);
        float edgeFade = pow(max(0.0, sin(across * 3.14159265)), mix(1.45, 0.90, boost));
        float endFade = smoothstep(0.0, 0.12, flowCoord) * (1.0 - smoothstep(0.88, 1.0, flowCoord));
        float chevron = abs(across - 0.5) * 0.35;
        float pulsePh = fmod(t * 4.8, TWO_PI);
        float pulse = pow(0.5 + 0.5 * sin((flowCoord * max(12.0, spanOrWave * 0.14) - chevron) * 3.14159265 - pulsePh + phase), 2.4);
        float moteY = fmod(flowCoord * 36.0 - t * 3.2, 64.0);
        if (moteY < 0.0) moteY += 64.0;
        float motes = smoothstep(0.78, 0.95, vnoise2Periodic(float2(across * 10.0 + phase, moteY), 64.0));

        float3 aquaBody = mix(float3(0.06, 0.62, 0.72), float3(0.26, 1.05, 1.08), pulse);
        col = aquaBody + float3(1.15, 1.45, 1.48) * motes * 0.95;
        float distFade = smoothstep(5.0, 16.0, in.viewDist) * (1.0 - smoothstep(280.0, 460.0, in.viewDist));
        alpha = clamp((0.10 + 0.24 * pulse + 0.26 * motes) * prom * edgeFade * endFade * distFade, 0.0, 0.70);
    } else if (kind == 4) {
        // Manta Wingtip Hydrodynamic Vortex Bubble Trails
        float across = clamp(in.uv.x, 0.0, 1.0);
        float uTrail = clamp(in.uv.y, 0.0, 1.0);
        float strength = clamp(in.color.a, 0.0, 1.0);
        float core = exp(-pow((across - 0.5) / 0.24, 2.0));
        float tailFade = smoothstep(0.0, 0.08, uTrail) * pow(1.0 - uTrail, 1.35);
        float bubY = fmod(uTrail * 22.0 - t * 4.5, 64.0);
        if (bubY < 0.0) bubY += 64.0;
        float bubbles = smoothstep(0.68, 0.92, vnoise2Periodic(float2(across * 6.0 + phase, bubY), 64.0));
        col = mix(float3(0.24, 0.78, 0.92), float3(1.15, 1.42, 1.48), bubbles * 0.75 + (1.0 - uTrail) * 0.25);
        alpha = clamp((0.16 + 0.42 * bubbles) * core * tailFade * strength, 0.0, 0.58);
    } else if (kind == 7) {
        // Organic Ahead-of-Nose 0..25 s Workout Forecast Current Ribbon
        float across = clamp(in.uv.x, 0.0, 1.0);
        float uArc = clamp(in.uv.y, 0.0, 1.0);
        float ribProm = clamp(flowCoord, 0.0, 1.25);
        float waveSigned = clamp(spanOrWave, -1.0, 1.0);
        float localEffort = clamp(in.color.a, 0.0, 1.0);

        float flowPh = fmod(t * 3.4, TWO_PI);
        float crestPh = fmod(t * 5.1, TWO_PI);
        float w1 = sin(uArc * 12.0 + flowPh + phase) * 0.12;
        float filament = exp(-pow((across - (0.50 + w1)) / mix(0.22, 0.15, localEffort), 2.0));
        float edgeSoft = pow(max(0.0, sin(across * 3.14159265)), 1.25);
        float headTailFade = smoothstep(0.0, 0.08, uArc) * (1.0 - smoothstep(0.75, 1.0, uArc));
        float crest = pow(0.5 + 0.5 * sin(uArc * 24.0 + crestPh), 2.0);

        float3 baseLin = srgbToLinear(in.color.rgb);
        float waveBoost = abs(waveSigned);
        float3 waveTint = waveSigned > 0.0 ? float3(1.45, 0.72, 0.22) : float3(0.22, 0.96, 1.12);
        col = mix(baseLin * (0.85 + 0.55 * crest), waveTint, waveBoost * 0.65);
        alpha = clamp((0.14 + 0.30 * filament + 0.24 * waveBoost) * edgeSoft * headTailFade * ribProm * prom, 0.0, 0.66);
    }

    if (alpha < 0.004) {
        discard_fragment();
    }

    // Apply full underwater Beer-Lambert scattering (transmittance + matched in-scatter) BEFORE alpha blending,
    // so distant currents fade cleanly into the ocean water instead of darkening the background!
    col = applyKelpUnderwaterScattering(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, effort, ku.waterOptics.y);

    // Blending pipeline preserves destination alpha coverage (`sourceAlpha = .zero, destAlpha = .one`)!
    return float4(col, alpha);
}
