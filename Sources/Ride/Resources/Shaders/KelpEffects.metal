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
    } else if (kind == 8) {
        // Gentle Camera-Local Drifting Marine Snow / Sunlit Plankton Motes
        float2 p = in.uv * 2.0 - 1.0;
        float r2 = dot(p, p);
        if (r2 > 1.0) { discard_fragment(); }
        float softDisk = pow(1.0 - r2, 1.8);
        float edgeAlpha = clamp(flowCoord, 0.0, 1.0);
        float nearFade = smoothstep(2.0, 5.0, in.viewDist);
        float depthM = max(0.0, -in.worldPos.y);
        float sunFade = exp(-depthM * 0.018);
        float glint = 0.72 + 0.28 * sin(fmod(t * 2.2, TWO_PI) + phase);
        col = mix(float3(0.18, 0.56, 0.66), float3(0.74, 0.98, 0.96), sunFade) * glint;
        alpha = clamp(softDisk * edgeAlpha * nearFade * (0.18 + 0.30 * sunFade), 0.0, 0.45);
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

// MARK: - Pass A: Volumetric Underwater God-Rays (Half-Res Periodic-Wave Shafts + MSAA-Aware Bilateral Composite + Quiet Analytic)

struct KelpGodRayParams {
    float4x4 invViewProjection;
    float4 cameraPosAndTime; // xyz = camPos, w = visualTime
    float4 sunDirAndSteps;   // xyz = sunDir, w = raymarch steps (16 High, 10 Balanced, 0 Quiet)
    float4 resDims;          // xy = fullRes, zw = halfRes
    float4 taaAndOptics;     // x = frameIdx, y = taaEnabled, z = effort, w = visScale
};

struct KelpGodRayHalfOut {
    float4 color [[color(0)]];
    float halfDepth [[color(1)]];
};

// Fast periodic-wave directional sunlit shaft excess (ZERO Voronoi in the raymarch loop! Strictly periodic over 3200 m!)
inline float evalKelpSunShaftExcess(float3 worldPos, float3 sunD, float time) {
    float depth = max(0.0, -worldPos.y);
    float depthAtten = exp(-depth * 0.036);
    if (depthAtten < 0.015) { return 0.0; }

    float2 projXZ = worldPos.xz - sunD.xz * (depth / max(0.35, sunD.y));
    const float TWO_PI = 6.28318530718;
    const float K0 = TWO_PI / 3200.0;
    float2 a = projXZ * K0;

    float ph1 = fmod(time * 0.62, TWO_PI);
    float ph2 = fmod(time * 0.48, TWO_PI);
    float ph3 = fmod(time * 0.85, TWO_PI);

    float w1 = sin(a.x * 52.0 + a.y * 37.0 + ph1);
    float w2 = cos(a.x * 39.0 - a.y * 58.0 - ph2);
    float w3 = sin(a.x * 84.0 - a.y * 71.0 + ph3);
    float raw = clamp(0.50 + 0.28 * w1 + 0.24 * w2 + 0.16 * w3, 0.0, 1.0);
    float beam = pow(raw, 3.4);
    // Subtract uniform baseline so god-rays add ONLY directional sunlit shafts (never double-counting baseline fog!)
    return max(0.0, beam - 0.14) * depthAtten;
}

inline float evalKelpMiePhase(float cosTheta) {
    float g = 0.62;
    float g2 = g * g;
    float denom = max(0.08, 1.0 + g2 - 2.0 * g * cosTheta);
    float hg = (1.0 - g2) / (4.0 * 3.14159265 * pow(denom, 1.5));
    return clamp(0.35 + hg * 1.45, 0.25, 3.2);
}

fragment KelpGodRayHalfOut kelpGodRayHalfFragment(
    PostOut in [[stage_in]],
    depth2d<float> fullDepthTex [[texture(0)]],
    constant KelpGodRayParams& p [[buffer(0)]]
) {
    uint2 fullDim = uint2(max(1u, fullDepthTex.get_width()), max(1u, fullDepthTex.get_height()));
    uint2 halfPx = uint2(in.clipPos.xy);
    uint2 baseFull = min(halfPx * 2u, fullDim - 1u);
    uint2 p00 = baseFull;
    uint2 p10 = min(baseFull + uint2(1u, 0u), fullDim - 1u);
    uint2 p01 = min(baseFull + uint2(0u, 1u), fullDim - 1u);
    uint2 p11 = min(baseFull + uint2(1u, 1u), fullDim - 1u);

    float d00 = fullDepthTex.read(p00);
    float d10 = fullDepthTex.read(p10);
    float d01 = fullDepthTex.read(p01);
    float d11 = fullDepthTex.read(p11);

    // Checkerboard min/max 2x2 depth selection (preserves crisp silhouettes for bilateral upsample!)
    bool pickNear = (((halfPx.x + halfPx.y) & 1u) == 0u);
    float chosenD = pickNear
        ? max(max(d00, d10), max(d01, d11))   // Reversed-Z: larger depth = nearer
        : min(min(d00, d10), min(d01, d11));  // Reversed-Z: smaller depth = farther

    float3 rayRel = reconstructCamRelFromDepth(in.uv, max(chosenD, 1e-5), p.invViewProjection);
    float3 rayDir = normalize(rayRel);
    float farZ = 650.0;
    float sceneDist = chosenD > 1e-6 ? min(farZ, length(rayRel)) : farZ;

    float3 camPos = p.cameraPosAndTime.xyz;
    float time = p.cameraPosAndTime.w;
    float3 sunD = normalize(p.sunDirAndSteps.xyz);
    int steps = max(4, min(20, int(round(p.sunDirAndSteps.w))));

    float marchEnd = min(sceneDist, 165.0);
    float marchStart = 2.0;
    float marchSpan = max(0.0, marchEnd - marchStart);

    KelpGodRayHalfOut out;
    out.halfDepth = sceneDist;
    if (marchSpan < 0.5) {
        out.color = float4(0.0);
        return out;
    }

    // Spatio-temporal interleaved gradient noise jitter
    float2 jitterCoord = float2(halfPx) + float2(p.taaAndOptics.x * 5.588238, p.taaAndOptics.x * 11.176476);
    float jitter = fract(52.9829189 * fract(0.06711056 * jitterCoord.x + 0.00583715 * jitterCoord.y));

    float dt = marchSpan / float(steps);
    float mie = evalKelpMiePhase(dot(rayDir, sunD));
    float accum = 0.0;
    for (int i = 0; i < steps; i++) {
        float dist = marchStart + (float(i) + jitter) * dt;
        float3 samplePos = camPos + rayDir * dist;
        if (samplePos.y >= -0.25) { continue; }
        float shaft = evalKelpSunShaftExcess(samplePos, sunD, time);
        float distDecay = exp(-dist * 0.017);
        accum += shaft * distDecay * dt;
    }

    float camDepth = max(0.0, -camPos.y);
    float3 shaftTint = mix(float3(0.40, 0.94, 0.96), float3(0.12, 0.52, 0.80), smoothstep(8.0, 65.0, camDepth));
    float3 shaftRGB = shaftTint * (accum * mie * 0.0175);
    out.color = float4(sanitizeHDR(shaftRGB, 6.0), 0.0);
    return out;
}

fragment float4 kelpGodRayCompositeFragment(
    PostOut in [[stage_in]],
    texture2d<float> sceneHDR [[texture(0)]],
    depth2d<float> fullDepthTex [[texture(1)]],
    texture2d<float> halfShaftTex [[texture(2)]],
    texture2d<float> halfDepthTex [[texture(3)]],
    texture2d<float> floraMaskTex [[texture(4)]],
    constant KelpGodRayParams& p [[buffer(0)]]
) {
    uint2 fullDim = uint2(max(1u, fullDepthTex.get_width()), max(1u, fullDepthTex.get_height()));
    uint2 fullPx = min(uint2(in.clipPos.xy), fullDim - 1u);
    float4 scene = sceneHDR.read(fullPx);
    float dFull = fullDepthTex.read(fullPx);

    float farZ = 650.0;
    float fullDist = farZ;
    if (dFull > 1e-6) {
        float3 P = reconstructCamRelFromDepth(in.uv, dFull, p.invViewProjection);
        fullDist = min(farZ, length(P));
    }

    int2 halfDim = int2(max(1u, halfShaftTex.get_width()), max(1u, halfShaftTex.get_height()));
    int2 hCenter = clamp(int2(floor(in.uv * float2(halfDim))), int2(0), halfDim - 1);

    // Depth-aware 3x3 bilateral upsample (tighter sigma on manta rider pixels so distant shafts never halo wings!)
    bool isMantaCore = (scene.a <= 0.005);
    float depthSigma = isMantaCore ? max(1.5, fullDist * 0.06) : max(3.5, fullDist * 0.14);

    float3 sumNear = float3(0.0);
    float wNear = 0.0;
    float3 sumBg = float3(0.0);
    float wBg = 0.0;

    for (int dy = -1; dy <= 1; dy++) {
        for (int dx = -1; dx <= 1; dx++) {
            uint2 tp = uint2(clamp(hCenter + int2(dx, dy), int2(0), halfDim - 1));
            float3 sCol = halfShaftTex.read(tp).rgb;
            float sDist = halfDepthTex.read(tp).r;
            float spatialW = (dx == 0 && dy == 0) ? 2.0 : ((dx == 0 || dy == 0) ? 1.5 : 1.0);
            float wD = exp(-abs(sDist - fullDist) / depthSigma);
            sumNear += sCol * (spatialW * wD);
            wNear += spatialW * wD;

            // Background-only accumulation for mixed MSAA manta silhouette edges (`0.005 < scene.a < 0.995`)
            if (sDist > fullDist + 2.0) {
                sumBg += sCol * spatialW;
                wBg += spatialW;
            }
        }
    }

    float fallbackDist = halfDepthTex.read(uint2(hCenter)).r;
    float fallbackScale = min(1.0, fullDist / max(1.0, fallbackDist));
    float3 shaftRGB = (wNear > 1e-4) ? (sumNear / wNear) : (halfShaftTex.read(uint2(hCenter)).rgb * fallbackScale);

    // Hardware MSAA coverage restoration:
    // - Manta silhouette (`0.005 < scene.a < 0.995`): `scene.a` is exact uncovered background fraction.
    // - Flora silhouette (`0.02 < floraCov < 0.98`, encoded in `waterMaskResolveTex` at 0.20): `1 - floraCov` is exact background fraction!
    float floraCov = clamp(floraMaskTex.read(fullPx).r * 5.0, 0.0, 1.0);
    if (scene.a > 0.005 && scene.a < 0.995 && wBg > 1e-4) {
        float3 bgShaft = sumBg / wBg;
        shaftRGB = mix(shaftRGB, bgShaft, scene.a);
    } else if (scene.a >= 0.995 && floraCov > 0.02 && floraCov < 0.98 && wBg > 1e-4) {
        float3 bgShaft = sumBg / wBg;
        shaftRGB = mix(shaftRGB, bgShaft, 1.0 - floraCov);
    }

    // Preserve destination `scene.a` verbatim so TAA rider coverage mask stays bit-exact!
    return float4(sanitizeHDR(scene.rgb + shaftRGB, 32.0), scene.a);
}

// Quiet-mode zero-raymarch analytic god-rays: NEVER samples half-res textures (immune to stale Sky cloud buffers!)
fragment float4 kelpGodRayQuietFragment(
    PostOut in [[stage_in]],
    texture2d<float> sceneHDR [[texture(0)]],
    depth2d<float> fullDepthTex [[texture(1)]],
    constant KelpGodRayParams& p [[buffer(0)]]
) {
    uint2 fullDim = uint2(max(1u, fullDepthTex.get_width()), max(1u, fullDepthTex.get_height()));
    uint2 fullPx = min(uint2(in.clipPos.xy), fullDim - 1u);
    float4 scene = sceneHDR.read(fullPx);
    float dFull = fullDepthTex.read(fullPx);

    float3 rayRel = reconstructCamRelFromDepth(in.uv, max(dFull, 1e-5), p.invViewProjection);
    float3 rayDir = normalize(rayRel);
    float fullDist = dFull > 1e-6 ? min(650.0, length(rayRel)) : 650.0;

    float3 camPos = p.cameraPosAndTime.xyz;
    float time = p.cameraPosAndTime.w;
    float3 sunD = normalize(p.sunDirAndSteps.xyz);

    // Clip analytic shaft interval strictly to the submerged underwater ray segment (never sample above sea surface!)
    float span = min(fullDist, 140.0);
    if (rayDir.y > 1e-4) {
        span = min(span, max(0.0, (-0.25 - camPos.y) / rayDir.y));
    }
    if (span < 0.5) {
        return float4(sanitizeHDR(scene.rgb, 32.0), scene.a);
    }

    float s1 = evalKelpSunShaftExcess(camPos + rayDir * (span * 0.30), sunD, time);
    float s2 = evalKelpSunShaftExcess(camPos + rayDir * (span * 0.65), sunD, time);
    float mie = evalKelpMiePhase(dot(rayDir, sunD));
    float camDepth = max(0.0, -camPos.y);
    float3 shaftTint = mix(float3(0.40, 0.94, 0.96), float3(0.12, 0.52, 0.80), smoothstep(8.0, 65.0, camDepth));
    float3 shaftRGB = shaftTint * ((s1 * 0.55 + s2 * 0.45) * (span / 140.0) * mie * 0.52);

    return float4(sanitizeHDR(scene.rgb + shaftRGB, 32.0), scene.a);
}
