// MARK: - Translucent Sky Islands Atmospheric Effects & Glider Wing Sail Shader

vertex WorldOut skyEffectsVertex(VertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
    WorldOut out;
    float4 worldPos = u.modelMatrix * float4(in.position, 1.0);
    out.clipPos = u.viewProjection * worldPos;
    out.worldPos = worldPos.xyz;
    out.localPos = in.position;
    out.worldNormal = normalize((u.modelMatrix * float4(in.normal, 0.0)).xyz);
    out.localNormal = in.normal;
    out.color = in.color;
    out.uv = in.uv;
    out.extra = in.extra;
    out.viewDist = length(worldPos.xyz - u.cameraPos.xyz);
    return out;
}

// Signed surface meters run from the brook (negative) over the lip (zero)
// onto the falling sheet. Both meshes sample this same moving field.
inline float4 skySpillway(float3 surface, float across, float phase, float time, float dist,
                          float3 viewDir, float3 sunD, float cloudShadow, float3 weatherLight) {
    float s = surface.x;
    float x = surface.y;
    float bank = surface.z * saturate(min(across, 1.0 - across));
    float rush = smoothstep(-12.0, 1.0, s);
    float plunge = smoothstep(0.0, 8.0, s);
    float detail = 1.0 - smoothstep(55.0, 225.0, dist);

    // Accelerate after the lip by stretching the distance between crests.
    // Periodic noise keeps the moving coordinates small on long rides.
    float drop = max(s, 0.0);
    float travel = s - 0.52 * (drop - 5.0 * (1.0 - exp(-drop * 0.2)));
    // At 128 s the main field has moved 960 m, an integer number of
    // 32-cell periods at all three downstream scales (0.5, 1.5 and 4).
    float clock = fmod(time, 128.0);
    float2 p = float2(x + phase, travel - clock * 7.5);
    float slow = vnoise2Periodic(float2(p.x * 0.48, travel * 0.31 - clock), 128.0) - 0.5;
    float swirl = vnoise2Periodic(p * float2(0.65, 0.5), 32.0) - 0.5;
    float2 q = p + float2(slow * 1.4 + swirl * 0.65, slow * 0.65 - swirl * 0.5);
    float rolls = vnoise2Periodic(q * float2(0.86, 0.5), 32.0);
    float chop = 0.5;
    float bubbles = 0.5;
    if (detail > 0.0) {
        chop = mix(0.5, vnoise2Periodic(q * float2(2.1, 1.5), 32.0), detail);
        bubbles = mix(0.5, vnoise2Periodic(q * float2(5.5, 4.0), 32.0), detail);
    }

    // Break the foam into short curling crests, with more air entrained
    // approaching the drop and where the current shears against the banks.
    float shore = 1.0 - smoothstep(0.2, 2.3, bank);
    float crest = 1.0 - abs(rolls * 2.0 - 1.0);
    float froth = crest * 0.37 + chop * 0.38 + bubbles * 0.25 + slow * 0.26;
    float foam = smoothstep(0.62, 0.90, froth + 0.135 * rush + 0.085 * shore);
    float3 normal = normalize(float3(swirl * 0.68 + (chop - 0.5) * 0.45, 1.0, (rolls - 0.5) * 0.7 + slow * 0.35));
    float fresnel = pow(1.0 - saturate(dot(normal, viewDir)), 4.0);
    float glint = pow(saturate(dot(reflect(-viewDir, normal), sunD)), 48.0);
    float3 water = mix(float3(0.025, 0.22, 0.33), float3(0.18, 0.61, 0.70), rolls);
    water = mix(water, float3(0.48, 0.73, 0.94), fresnel * 0.68);
    water += 1.6 * glint * cloudShadow;
    float3 white = float3(1.36, 1.47, 1.52) * (0.78 + 0.39 * bubbles);
    float3 rgb = mix(water, white, saturate(foam + rush * 0.12 + plunge * 0.14));
    float alpha = mix(0.84, 0.99, max(foam, rush)) * smoothstep(0.0, clamp(surface.z * 0.12, 0.65, 4.0), bank);
    return float4(rgb * weatherLight * mix(0.52, 1.0, cloudShadow), alpha);
}

inline float4 skyPondWater(float2 wp, float rShore, float phase, float t, float3 viewDir, float3 sunD,
                           float cloudShadow, float skyWeather, float weatherDim) {
    float edgeSoft = 1.0 - smoothstep(0.84, 1.0, rShore);
    float rip1 = fbm2(wp * 0.32 + float2(t * 0.18, -t * 0.14) + phase);
    float rip2 = vnoise2(wp * 1.15 - float2(t * 0.26, t * 0.21));
    float shoreFoam = smoothstep(0.74, 0.96, rShore) * (0.45 + 0.55 * rip2);

    float3 waterN = normalize(float3((rip1 - 0.5) * 0.16, 1.0, (rip2 - 0.5) * 0.16));
    float ndv = clamp(dot(waterN, viewDir), 0.0, 1.0);
    float fresnel = 0.08 + 0.88 * pow(1.0 - ndv, 4.0);
    float3 halfV = normalize(sunD + viewDir);
    float sunSparkle = pow(max(0.0, dot(waterN, halfV)), 72.0) * 3.2 * cloudShadow;

    float3 deepTeal = mix(float3(0.05, 0.28, 0.42), float3(0.025, 0.12, 0.22), skyWeather);
    float3 shallowAqua = mix(float3(0.14, 0.56, 0.64), float3(0.07, 0.26, 0.36), skyWeather);
    float3 skyReflect = mix(
        mix(float3(0.62, 0.82, 1.04), float3(0.24, 0.56, 0.98), clamp(waterN.y * 0.65, 0.0, 1.0)),
        mix(float3(0.22, 0.30, 0.44), float3(0.08, 0.14, 0.26), clamp(waterN.y * 0.65, 0.0, 1.0)),
        skyWeather
    );
    float3 waterBody = mix(deepTeal, shallowAqua, clamp(rip1 * 0.65 + rShore * 0.45, 0.0, 1.0)) * mix(0.54, 1.0, cloudShadow);
    float3 col = mix(waterBody, skyReflect, clamp(fresnel * 0.78, 0.0, 0.85)) + evalSkySunLight(skyWeather) * 0.48 * sunSparkle;
    col = mix(col, float3(1.38, 1.42, 1.46) * weatherDim * mix(0.55, 1.0, cloudShadow), shoreFoam * 0.65);
    float alpha = clamp((0.68 + 0.24 * fresnel + 0.18 * shoreFoam) * edgeSoft, 0.0, 0.92);
    return float4(col, alpha);
}

inline float4 skyIslandWater(WorldOut in, int kind, float t, float3 viewDir, float3 sunD,
                             float cloudShadow, float skyWeather, float weatherDim, float3 weatherTint) {
    float dist = in.viewDist;
    float flowCoord = in.extra.y;
    float phase = in.extra.z;
    float spanLen = max(1.0, in.extra.w);
    float across = saturate(in.uv.x);
    float farFade = smoothstep(1750.0, 2150.0, dist);
    float3 weatherLight = weatherDim * weatherTint;
    if (kind == 6) {
        if (dist >= 2150.0) return float4(0.0);
        bool brook = flowCoord >= 0.5;
        // Follow the pond fan's 1 → 0.45 → 1 shoreline coordinates across
        // the opening. Short streams still reach full whitewater before the lip.
        float rush = brook ? smoothstep(0.0, min(20.0, spanLen * 0.55), spanLen + in.color.x) : 0.0;
        float4 water = float4(0.0);
        if (rush < 1.0) {
            float shore = brook ? mix(0.45, 1.0, abs(across * 2.0 - 1.0)) : across;
            water = skyPondWater(in.localPos.xz, shore, phase, t, viewDir, sunD, cloudShadow, skyWeather, weatherDim);
        }
        if (rush > 0.0) {
            float4 rapids = skySpillway(in.color.xyz, across, phase, t, dist, viewDir, sunD, cloudShadow, weatherLight);
            water = mix(water, rapids, rush);
        }
        water.a *= 1.0 - farFade;
        return water;
    }

    float4 flow = float4(0.0);
    float blend = 1.0;
    if (in.color.w < 0.5) {
        float sheet = smoothstep(2.0, min(18.0, spanLen * 0.36), in.color.x);
        blend = mix(sheet, 1.0, farFade);
        if (blend < 1.0) {
            // A bank can be pushed many meters outward to clear a ledge.
            // Sample foam by local travel, keeping the fade tied to the center.
            float3 surface = float3(-in.color.w, in.color.yz);
            flow = skySpillway(surface, across, phase, t, dist, viewDir, sunD, cloudShadow, weatherLight);
            if (blend == 0.0) return flow;
        }
    }

    // Blend into the original braided curtain after the turn. Standalone
    // secondary cascades have no incoming stream and use it throughout.
    float edgeSoft = max(0.0, sin(clamp(across, 0.0, 1.0) * 3.14159265));
    float vFall = flowCoord * (spanLen * 0.14) - t * 2.6 + phase;
    float streamA = fbm2(float2(across * 5.2 + phase, vFall));
    float streamB = vnoise2(float2(across * 13.0 - phase, vFall * 1.85));
    float braids = smoothstep(0.22, 0.82, streamA * 0.65 + streamB * 0.35);

    float lipSolid = 1.0 - smoothstep(0.0, 0.16, flowCoord);
    float bottomDissolve = 1.0 - smoothstep(0.62, 1.0, flowCoord);
    float mistBloom = smoothstep(0.45, 0.85, flowCoord) * (1.0 - smoothstep(0.82, 1.0, flowCoord));

    float backlit = pow(max(0.0, dot(-viewDir, sunD)), 2.5);
    float3 aquaCore = float3(0.32, 0.78, 0.94);
    float3 sunlitFoam = float3(1.50, 1.54, 1.58) + float3(0.45, 0.48, 0.50) * backlit;
    float3 col = mix(aquaCore, sunlitFoam, clamp(braids * 0.78 + lipSolid * 0.35 + mistBloom * 0.45, 0.0, 1.0));
    col *= mix(0.46, 1.0, cloudShadow) * weatherLight;
    float alpha = clamp((0.26 + 0.64 * braids + lipSolid * 0.32 + mistBloom * 0.25) * pow(edgeSoft, 0.65) * bottomDissolve, 0.0, 0.88);
    return mix(flow, float4(col, alpha), blend);
}

inline bool evalSkyEffectsRaw(
    WorldOut in,
    constant RideUniforms& u,
    bool applyCloudShadow,
    texture3d<float> skyCloudDeckLightTex,
    texture3d<float> skyCloudPuffLightTex,
    thread float3& outCol,
    thread float& outAlpha
) {
    int kind = int(round(in.extra.x));
    float flowCoord = in.extra.y;
    float phase = in.extra.z;
    float spanLen = max(1.0, in.extra.w);
    float t = u.cameraPos.w;
    float3 sunD = normalize(u.sunDir.xyz);
    float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
    float3 n = normalize(in.worldNormal);

    float3 col = float3(1.0);
    float alpha = 0.0;
    float currentProminence = clamp(u.shadowCascadeParams.w > 0.0 ? u.shadowCascadeParams.w : 1.0, 0.5, 2.5);
    float currentBoost = clamp((currentProminence - 1.0) / 1.5, 0.0, 1.0);
    float cloudShadow = applyCloudShadow ? evalSkyIslandsCloudShadow(in.worldPos, t, skyCloudDeckLightTex, skyCloudPuffLightTex) : 1.0;
    float skyWeather = evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz);
    float weatherDim = mix(1.0, 0.56, pow(clamp(skyWeather, 0.0, 1.0), 0.90));
    float3 weatherTint = mix(float3(1.0), float3(0.76, 0.84, 1.02), clamp(skyWeather, 0.0, 1.0));

    if (kind == 0 || kind == 6) {
        float4 water = skyIslandWater(in, kind, t, viewDir, sunD, cloudShadow, skyWeather, weatherDim, weatherTint);
        col = water.rgb;
        alpha = water.a;
    } else if (kind == 1) {
        // Warm Rising Updraft Thermal Column: rich radiant solar amber-gold wisps contrasting crisply against bright blue sky & white clouds!
        float across = in.uv.x;
        float edgeFade = pow(max(0.0, sin(clamp(across, 0.0, 1.0) * 3.14159265)), mix(1.30, 0.78, currentBoost));
        float endFade = smoothstep(0.0, 0.14, flowCoord) * (1.0 - smoothstep(0.84, 1.0, flowCoord));
        float riseScroll = flowCoord * 7.5 - t * 1.45 + phase;
        float bandWave = 0.5 + 0.5 * sin(riseScroll * 3.14159265);
        float wisps = fbm2(float2(across * 3.2, riseScroll * 0.65));

        float moteNoise = vnoise2(float2(across * 14.0 + phase, riseScroll * 3.2));
        float motes = smoothstep(0.82, 0.95, moteNoise) * 1.8;

        float3 amberCore = mix(float3(1.92, 0.96, 0.14), float3(2.38, 0.68, 0.03), currentBoost);
        float3 sunGold   = mix(float3(2.45, 1.46, 0.28), float3(2.85, 1.20, 0.08), currentBoost);
        float3 moteTint  = mix(float3(1.85, 1.24, 0.34), float3(2.25, 1.08, 0.12), currentBoost);
        col = mix(amberCore, sunGold, clamp(bandWave * 0.62 + wisps * 0.38, 0.0, 1.0)) + moteTint * motes;
        float camNearFade = smoothstep(10.0, 26.0, in.viewDist);
        float distSoft = (1.0 - smoothstep(850.0, 1550.0, in.viewDist)) * camNearFade;
        float maxAlpha = mix(0.54, 0.88, currentBoost);
        alpha = clamp((0.15 + 0.27 * bandWave * wisps + motes * 0.26) * currentProminence * edgeFade * endFade * distSoft, 0.0, maxAlpha);
    } else if (kind == 2) {
        // Cool Sinking Downdraft Column: rich royal-indigo & deep violet descending mist curtains reading crisply against daylight sky & clouds!
        float across = in.uv.x;
        float edgeFade = pow(max(0.0, sin(clamp(across, 0.0, 1.0) * 3.14159265)), mix(1.30, 0.78, currentBoost));
        float endFade = smoothstep(0.0, 0.14, flowCoord) * (1.0 - smoothstep(0.84, 1.0, flowCoord));
        float sinkScroll = flowCoord * 6.8 + t * 1.35 + phase;
        float bandWave = 0.5 + 0.5 * sin(sinkScroll * 3.14159265);
        float veil = fbm2(float2(across * 3.6, sinkScroll * 0.7));

        float3 deepIndigo = mix(float3(0.18, 0.26, 1.36), float3(0.08, 0.12, 1.78), currentBoost);
        float3 royalViolet = mix(float3(0.42, 0.34, 1.62), float3(0.28, 0.16, 2.08), currentBoost);
        col = mix(deepIndigo, royalViolet, clamp(bandWave * 0.55 + veil * 0.45, 0.0, 1.0));
        float camNearFade = smoothstep(10.0, 26.0, in.viewDist);
        float distSoft = (1.0 - smoothstep(850.0, 1550.0, in.viewDist)) * camNearFade;
        float maxAlpha = mix(0.50, 0.86, currentBoost);
        alpha = clamp((0.15 + 0.27 * bandWave * veil) * currentProminence * edgeFade * endFade * distSoft, 0.0, maxAlpha);
    } else if (kind == 3) {
        // Luminous Horizontal Jet Stream Slipstream Ribbon: vivid emerald-teal & electric aqua wind-shear streamlines!
        float across = in.uv.x;
        float edgeFade = pow(max(0.0, sin(clamp(across, 0.0, 1.0) * 3.14159265)), mix(1.50, 0.88, currentBoost));
        float endFade = smoothstep(0.0, 0.12, flowCoord) * (1.0 - smoothstep(0.88, 1.0, flowCoord));
        float chevron = abs(across - 0.5) * 0.26;
        float streamScroll = (flowCoord * (spanLen * 0.085) - chevron) - t * 2.9 + phase;
        float pulse = pow(0.5 + 0.5 * sin(streamScroll * 3.14159265), 2.4);
        float streak = fbm2(float2(across * 4.5, streamScroll * 0.55));

        float3 tealWind = mix(float3(0.02, 0.72, 0.68), float3(0.005, 0.94, 0.76), currentBoost);
        float3 aquaCore = mix(float3(0.10, 1.18, 1.06), float3(0.015, 1.38, 1.12), currentBoost);
        col = mix(tealWind, aquaCore, clamp(pulse * 0.72 + streak * 0.28, 0.0, 1.0));
        float camNearFade = smoothstep(11.0, 28.0, in.viewDist);
        float distSoft = (1.0 - smoothstep(950.0, 1680.0, in.viewDist)) * camNearFade;
        float maxAlpha = mix(0.54, 0.88, currentBoost);
        float baseBody = mix(0.13, 0.20, currentBoost);
        alpha = clamp((baseBody + 0.30 * pulse + 0.12 * streak) * currentProminence * edgeFade * endFade * distSoft, 0.0, maxAlpha);
    } else if (kind == 4) {
        // Translucent Sunlit Gossamer Mylar Airplane Membrane under crisp daylight sunshine (+ real 3D cloud shadows!)
        float spanU = clamp(in.uv.x, 0.0, 1.0);
        float chordV = clamp(in.uv.y, 0.0, 1.0);
        float isCanopy = smoothstep(0.65, 0.95, flowCoord);
        float isTail = smoothstep(0.15, 0.45, flowCoord) * (1.0 - isCanopy);
        float ribFreq = mix(8.5, 4.0, isTail);
        float ribWave = pow(0.5 + 0.5 * cos(spanU * ribFreq * 3.14159265 * 2.0), 16.0) * (1.0 - isCanopy);
        float microGrid = 0.95 + 0.05 * sin(spanU * 180.0) * sin(chordV * 110.0);
        float backlit = pow(max(0.0, dot(-viewDir, sunD)), 2.0);
        float topLit = max(0.0, abs(dot(n, sunD)));

        float3 baseTint = srgbToLinear(in.color.rgb);
        float effortLoad = clamp(u.skyWorkoutParams.x, 0.0, 1.0);
        float aeroRipple = sin(spanU * 26.0 + chordV * 14.0 - (t * 10.0 + u.skyWorkoutParams.w * 21.5)) * 0.5 + 0.5;
        float tautSheen = smoothstep(0.32, 0.95, chordV) * aeroRipple * effortLoad * (1.0 - isCanopy);
        float3 sailSun = evalSkySunLight(skyWeather) * 0.54;
        float3 sailAmb = mix(float3(0.54, 0.64, 0.78), float3(0.28, 0.36, 0.52), skyWeather);
        float3 dayTrans = mix(float3(1.48, 1.46, 1.38), float3(0.92, 1.02, 1.18), skyWeather) * (0.46 + 0.82 * backlit) * cloudShadow;
        float3 specSheen = mix(float3(1.26, 1.24, 1.18), float3(1.38, 1.44, 1.56), skyWeather) * (pow(max(0.0, abs(dot(n, normalize(sunD + viewDir)))), 28.0) * 0.44 + tautSheen * 0.26) * cloudShadow;
        col = baseTint * (sailAmb + sailSun * (0.42 + 0.58 * topLit) * cloudShadow) * microGrid
            + dayTrans * 0.44 * (1.0 - ribWave * 0.45)
            + specSheen;
        col *= (1.0 - ribWave * 0.22);
        float leadBoost = (1.0 - smoothstep(0.0, 0.14, chordV)) * 0.18 * (1.0 - isCanopy);
        float trailSoft = 1.0 - smoothstep(0.84, 1.0, chordV) * 0.22;
        float wingAlpha = clamp((0.50 + ribWave * 0.22 + leadBoost) * trailSoft, 0.34, 0.82);
        float canopyAlpha = clamp(0.14 + 0.16 * pow(1.0 - abs(dot(n, viewDir)), 1.6), 0.12, 0.32);
        alpha = mix(wingAlpha, canopyAlpha, isCanopy);
    } else if (kind == 5) {
        // Subtle Pedal-Driven Spinning Pusher-Propeller Motion-Blur Halo Disc
        float2 d = (in.uv - float2(0.5)) * 2.0;
        float r = length(d);
        if (r > 1.0 || r < 0.08) { return false; }
        float ang = atan2(d.y, d.x);
        float bladeArc = pow(abs(cos(ang - phase)), 2.4);
        float radialEnv = smoothstep(0.08, 0.24, r) * (1.0 - smoothstep(0.78, 1.0, r));
        float tipRing = exp(-pow((r - 0.90) / 0.08, 2.0)) * 0.55;
        float sunGlint = pow(max(0.0, abs(dot(normalize(float3(d.x, d.y, 0.35)), sunD))), 5.0) * cloudShadow;

        float3 dayBlur = mix(float3(0.38, 0.40, 0.42), float3(1.36, 1.36, 1.32) * mix(0.55, 1.0, cloudShadow), clamp(bladeArc * 0.72 + sunGlint * 0.55, 0.0, 1.0));
        col = dayBlur + float3(0.72, 0.70, 0.64) * sunGlint * 0.62;
        alpha = clamp((0.08 + 0.24 * bladeArc + tipRing * (0.40 + 0.60 * bladeArc)) * radialEnv * clamp(flowCoord, 0.0, 1.0), 0.0, 0.36);
    } else if (kind == 7) {
        // Organic Diegetic Ahead-of-Nose Forecast Wind-Stream (kind == 7):
        // dual flanking silky airflow ribbons curving along the live flight arc, time-mapped over 0..25 s
        // with an approaching atmospheric wavefront gliding steadily toward the wings on interval transitions!
        float across = clamp(in.uv.x, 0.0, 1.0);
        float uArc = clamp(in.uv.y, 0.0, 1.0);
        float prom = clamp(in.extra.y, 0.0, 1.25);
        float waveSigned = clamp(in.extra.w, -1.0, 1.0);
        float localEffort = clamp(in.color.a, 0.0, 1.0);

        // Monotonic flow scroll streaming from horizon (u = 1) back toward the wings (u = 0)
        float flowClock = t * 2.0 + u.skyWorkoutParams.w * 1.45;
        float streamPos = uArc * 10.5 + flowClock;

        // Layered silky laminar filaments inside a softly feathered atmospheric envelope
        float w1 = sin(uArc * 14.0 + flowClock * 0.85) * 0.12;
        float w2 = cos(uArc * 21.0 + flowClock * 1.15 + 1.4) * 0.10;
        float coreA = exp(-pow((across - (0.50 + w1)) / mix(0.20, 0.14, localEffort), 2.0));
        float coreB = exp(-pow((across - (0.28 + w2)) / 0.11, 2.0)) * 0.56;
        float coreC = exp(-pow((across - (0.72 - w2)) / 0.11, 2.0)) * 0.56;
        float threads = clamp(coreA * 0.86 + max(coreB, coreC) * 0.60, 0.0, 1.20);
        float vapor = fbm2(float2(across * 3.8, streamPos * 0.70));
        float crestWave = pow(0.5 + 0.5 * sin(streamPos * 3.14159265), mix(1.6, 2.8, localEffort));

        float edgeSoft = pow(max(0.0, sin(across * 3.14159265)), mix(1.38, 0.86, currentBoost));
        float headTailFade = smoothstep(0.0, 0.07, uArc) * (1.0 - smoothstep(0.76, 1.0, uArc));

        // Keep pure sunlit chromatic pigment (no white washout) so streamlines read crisply over bright white cloud decks
        // AND cobalt azure skies, with a slender sunlit spine glint along the center filament!
        float3 baseLin = srgbToLinear(in.color.rgb);
        float spineGlint = pow(coreA, 2.8) * (0.28 + 0.44 * crestWave);
        float3 glintCol = mix(float3(0.75, 1.45, 1.85), float3(2.25, 1.32, 0.48), localEffort);
        float3 windCol = baseLin * (1.36 + 0.80 * crestWave * mix(0.35, 1.0, localEffort) + 0.30 * vapor)
                       + glintCol * spineGlint * 0.40;

        // Smooth multi-transition atmospheric wavefront crests (entry & exit C1-enveloped on CPU per vertex)
        float waveMask = abs(waveSigned);
        if (waveMask > 0.001) {
            float3 waveCol = (waveSigned > 0.0)
                ? float3(2.45, 1.24, 0.20)
                : float3(0.16, 1.42, 1.98);
            windCol = mix(windCol, waveCol, clamp(waveMask * 0.82, 0.0, 0.86));
        }

        // Subtle companion flanking forecast ribbons (`kind == 7`): keep clean & refined alongside the world-scale weather front
        col = windCol * mix(0.68, 1.0, cloudShadow);
        float bodyAlpha = (0.11 + 0.28 * threads * (0.42 + 0.58 * vapor) + 0.16 * crestWave * mix(0.28, 1.0, localEffort)) * prom;
        float waveAlpha = waveMask * (0.34 + 0.22 * coreA);
        float maxAlpha = mix(0.54, 0.78, currentBoost);
        alpha = clamp((bodyAlpha + waveAlpha) * currentProminence * edgeSoft * headTailFade, 0.0, maxAlpha);
    } else if (kind == 8) {
        // Crisp Aerodynamic Gossamer Wingtip Condensation Ribbons (kind == 8):
        // sleek luminous silver-white vortex trails with sunlit outer rim contrasting boldly against storm clouds & sky!
        float across = clamp(in.uv.x, 0.0, 1.0);
        float uTail = clamp(in.uv.y, 0.0, 1.0);
        float strength = clamp(in.extra.y, 0.0, 1.0);
        float edgeSoft = pow(max(0.0, sin(across * 3.14159265)), 1.55);
        float tipAttach = smoothstep(0.0, 0.020, uTail);
        float tailDissolve = pow(1.0 - smoothstep(0.16, 1.0, uTail), 1.18);

        float wakeScroll = uTail * 10.5 - (t * 5.2 + u.skyWorkoutParams.w * 2.6) + phase;
        float wisp = 0.55 + 0.45 * fbm2(float2(across * 3.6 + phase, wakeScroll * 0.85));
        float coreThread = exp(-pow((across - 0.50) / 0.16, 2.0));

        float3 mistOuter = mix(float3(0.68, 0.80, 0.96), float3(0.84, 0.90, 1.02), strength);
        float3 crispCore = mix(float3(1.16, 1.26, 1.40), float3(1.58, 1.64, 1.74), strength);
        col = mix(mistOuter, crispCore, clamp(coreThread * 0.68 + wisp * 0.24, 0.0, 1.0)) * mix(0.72, 1.0, cloudShadow);
        float maxAlpha = mix(0.48, 0.70, currentBoost);
        alpha = clamp((0.16 + 0.40 * (0.60 * coreThread + 0.40 * wisp)) * strength * currentProminence * edgeSoft * tipAttach * tailDissolve, 0.0, maxAlpha);
    } else if (kind == 9) {
        // Wide Horizon-Spanning Atmospheric Weather-Front Curtain (`kind == 9`):
        //   frontDir > 0: approaching brooding storm squall wall with diagonal wind-sheared rain/mist shafts
        //   frontDir < 0: approaching radiant golden-azure sunlit clearing break ("cresting the pass")!
        float uArc = clamp(in.uv.x, 0.0, 1.0);
        float vH   = clamp(in.uv.y, 0.0, 1.0);
        float frontStrength = clamp(in.extra.y, 0.0, 1.0);
        bool isStormWall = (in.extra.z > 0.0);

        float sideFade = pow(max(0.0, sin(uArc * 3.14159265)), 0.75);
        float vertFade = smoothstep(0.0, 0.16, vH) * (1.0 - smoothstep(0.68, 1.0, vH));
        float camNearFade = smoothstep(8.0, 34.0, in.viewDist);

        if (isStormWall) {
            // Wind-sheared diagonal squall curtains & dramatic silver-slate anvil veil
            float slantU = uArc * 7.5 + vH * 2.2 - t * 0.22;
            float shaftsA = fbm2(float2(slantU, vH * 2.4 + t * 0.38));
            float shaftsB = vnoise2(float2(slantU * 2.4 + 3.1, vH * 5.2 + t * 0.85));
            float curtain = smoothstep(0.24, 0.82, shaftsA * 0.65 + shaftsB * 0.35);
            float upperAnvil = smoothstep(0.36, 0.82, vH) * (0.45 + 0.55 * shaftsA);
            float rimGlint = smoothstep(0.45, 0.76, vH) * (1.0 - smoothstep(0.76, 0.96, vH)) * pow(curtain, 1.6);

            float3 squallBase = float3(0.09, 0.14, 0.24);
            float3 squallMist = float3(0.24, 0.31, 0.44);
            float3 shearRim   = float3(0.95, 0.86, 0.74);
            col = mix(squallBase, squallMist, clamp(curtain * 0.72 + upperAnvil * 0.35, 0.0, 1.0)) + shearRim * rimGlint * 0.55;
            alpha = clamp((0.20 + 0.44 * curtain + 0.18 * upperAnvil) * frontStrength * sideFade * vertFade * camNearFade, 0.0, 0.66);
        } else {
            // Radiant warm golden-azure sunlit clearing break pouring through the storm edge!
            float rayU = uArc * 6.0 - vH * 1.6 + t * 0.12;
            float raysA = fbm2(float2(rayU, vH * 1.8 - t * 0.16));
            float raysB = 0.5 + 0.5 * sin(rayU * 5.2 + raysA * 2.6);
            float godRays = smoothstep(0.25, 0.86, raysA * 0.55 + raysB * 0.45);
            float horizonBloom = (1.0 - smoothstep(0.10, 0.65, vH)) * 0.65 + 0.35;

            float3 clearAzure = float3(0.68, 1.06, 1.48);
            float3 sunGold    = float3(1.88, 1.56, 0.96);
            col = mix(clearAzure, sunGold, clamp(godRays * 0.65 + horizonBloom * 0.35, 0.0, 1.0));
            alpha = clamp((0.16 + 0.38 * godRays) * horizonBloom * frontStrength * sideFade * vertFade * camNearFade, 0.0, 0.56);
        }
    } else if (kind == 10) {
        // Crisp Full-Viewport 3D Headwind / Wind-Shear Streaks (`kind == 10`):
        // taut aerodynamic mist filaments whipping past the Gossamer wings during active effort intervals!
        float across = clamp(in.uv.x, 0.0, 1.0);
        float along  = clamp(in.uv.y, 0.0, 1.0);
        float windStr = clamp(in.extra.y, 0.0, 1.0);
        float streakAlpha = clamp(in.color.a, 0.0, 1.0);

        float crossCore = exp(-pow((across - 0.5) / 0.28, 2.0));
        float tipTaper = smoothstep(0.0, 0.28, along) * (1.0 - smoothstep(0.55, 1.0, along));
        float mistNoise = 0.70 + 0.30 * vnoise2(float2(across * 3.0 + phase * 7.0, along * 5.0 - t * 6.0));
        float camNearFade = smoothstep(2.6, 7.5, in.viewDist);
        float distFade = 1.0 - smoothstep(38.0, 68.0, in.viewDist);

        float3 mistCool = float3(0.74, 0.84, 0.98);
        float3 glintTip = float3(1.24, 1.32, 1.44);
        col = mix(mistCool, glintTip, clamp(crossCore * 0.60 + along * 0.25, 0.0, 1.0));
        alpha = clamp(crossCore * tipTaper * mistNoise * streakAlpha * mix(0.24, 0.48, windStr) * camNearFade * distFade, 0.0, 0.46);
    } else if (kind == 11) {
        // Classic Glider Kingpost Aviation-Silk Tell-Tale Streamer (`kind == 11`):
        // vivid vermilion-coral pennant fluttering gently in recovery -> whipping razor-taut in VO2!
        float across = clamp(in.uv.x, 0.0, 1.0);
        float along  = clamp(in.uv.y, 0.0, 1.0);
        float effortLoad = clamp(in.extra.y, 0.0, 1.0);
        float edgeSoft = smoothstep(0.0, 0.14, across) * (1.0 - smoothstep(0.86, 1.0, across));
        float tipFade = 1.0 - smoothstep(0.88, 1.0, along) * 0.35;
        float weave = 0.88 + 0.12 * sin(along * 22.0 - (t * 6.0 + u.skyWorkoutParams.w * 21.5));
        float backlit = pow(max(0.0, dot(-viewDir, sunD)), 2.0);

        float3 silkBase = srgbToLinear(mix(float3(0.92, 0.22, 0.12), float3(1.00, 0.36, 0.10), effortLoad * along));
        float3 silkLit = silkBase * (evalSkyAmbientTint(skyWeather) * 0.65 + evalSkySunLight(skyWeather) * (0.42 + 0.40 * backlit) * cloudShadow) * weave;
        col = silkLit + float3(0.28, 0.10, 0.04) * effortLoad;
        alpha = clamp(0.92 * edgeSoft * tipFade, 0.0, 0.95);
    }

    if (alpha <= 0.004) { return false; }
    if (kind != 4 && kind != 5 && kind != 10 && kind != 11) {
        col = skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, skyWeather);
    }
    outCol = col;
    outAlpha = alpha;
    return true;
}

// Direct test entrypoint for the underlying effect color and opacity before cloud compositing.
fragment SceneFragOut skyEffectsFragment(
    WorldOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    texture3d<float> skyCloudDeckLightTex [[texture(8)]],
    texture3d<float> skyCloudPuffLightTex [[texture(9)]]
) {
    float3 col = float3(0.0);
    float alpha = 0.0;
    int kind = int(round(in.extra.x));
    if (!evalSkyEffectsRaw(in, u, kind == 6, skyCloudDeckLightTex, skyCloudPuffLightTex, col, alpha)) {
        discard_fragment();
    }
    SceneFragOut out;
    out.color = float4(col, alpha);
    out.waterMask = 0.0;
    return out;
}

// Post-far-cloud translucent shader for Sky Islands ponds and brooks (6), waterfalls (0), thermals (1, 2), jet streams (3),
// Gossamer Mylar wing sails / prop blur (4, 5), forecast wind-stream (7), and wingtip slipstreams (8):
// - Clouds BEHIND wings/waterfalls/thermals/wind-streams are already composited -> ZERO distant cloud bleed!
// - Clouds IN FRONT OF distant effects (between nearSplit=18m and in.viewDist) naturally obscure them
//   using fine adaptive steps through the shared 3D macro volume LUTs so even mid-distance puffs fully occlude distant effects!
fragment float4 skyEffectsVolumetricFragment(
    WorldOut in [[stage_in]],
    texture3d<float> deckTowerVolTex [[texture(0)]],
    texture3d<float> puffVolTex [[texture(1)]],
    constant RideUniforms& u [[buffer(0)]],
    texture3d<float> skyCloudDeckLightTex [[texture(8)]],
    texture3d<float> skyCloudPuffLightTex [[texture(9)]]
) {
    float3 col = float3(0.0);
    float alpha = 0.0;
    if (!evalSkyEffectsRaw(in, u, true, skyCloudDeckLightTex, skyCloudPuffLightTex, col, alpha)) {
        discard_fragment();
    }

    int kind = int(round(in.extra.x));
    const float nearSplit = 18.0;
    bool isVolumetricRibbon = (kind == 7 || kind == 8 || kind == 9 || kind == 10);
    if (isVolumetricRibbon) {
        // Dissolve seamlessly inside dense volumetric cloud whiteout cores (zero neon glow bleeding inside clouds!)
        float tLocal = u.cameraPos.w;
        SkyCloudMacroResult mHere = evalSkyCloudMacroVol(in.worldPos, tLocal, deckTowerVolTex, puffVolTex);
        alpha *= (1.0 - smoothstep(0.16, 0.72, mHere.density) * 0.88);
        if (alpha <= 0.004) { discard_fragment(); }
    }
    if ((kind <= 3 || kind == 6 || kind == 7 || kind == 8 || kind == 9 || kind == 10) && in.viewDist > nearSplit + 1.0) {
        float3 camPos = u.cameraPos.xyz;
        float3 rayDir = (in.worldPos - camPos) / max(in.viewDist, 1e-4);
        float3 sunD = normalize(u.sunDir.xyz);
        float t = u.cameraPos.w;
        float s = nearSplit;
        float fgT = 1.0;
        float3 fgL = float3(0.0);
        float sunAmt = max(0.0, dot(rayDir, sunD));
        float localEnergy = evalSkyWorkoutEnergy(u.skyWorkoutParams);
        float2 fwdXZ = u.forwardDir.xz;
        float fwdLen = length(fwdXZ);
        float2 camFwdH = (fwdLen > 1e-4) ? (fwdXZ / fwdLen) : float2(0.0, -1.0);
        float rayFwdScale = max(0.0, dot(rayDir.xz, camFwdH));
        bool isWideCurtain = (kind == 9);
        bool isNearStreak = (kind == 10);
        int maxSteps = isNearStreak ? 6 : (isWideCurtain ? 12 : 64);
        for (int i = 0; i < maxSteps && s < in.viewDist; i++) {
            float rawStep = isNearStreak
                ? 10.0
                : (isWideCurtain ? clamp(52.0 + s * 0.16, 52.0, 185.0) : clamp(16.0 + s * 0.045, 16.0, 82.0));
            float stepDt = min(rawStep, in.viewDist - s);
            float sampleDist = s + 0.5 * stepDt;
            float3 sp = camPos + rayDir * sampleDist;
            SkyCloudMacroResult m = evalSkyCloudMacroVol(sp, t, deckTowerVolTex, puffVolTex);
            if (m.density > 0.015) {
                float stepTau = m.density * stepDt * 0.056;
                float stepT = exp(-stepTau);
                float cw = pow(evalSkySpatialWeather(localEnergy, u.skyWeatherFront, sampleDist * rayFwdScale), 0.90);
                float3 cDark  = mix(float3(0.42, 0.58, 0.84), float3(0.10, 0.14, 0.24), cw);
                float3 cLight = mix(float3(1.52, 1.54, 1.56), float3(0.66, 0.72, 0.84), cw);
                float3 approxCloud = mix(cDark, cLight, clamp(m.hNorm * 0.72 + sunAmt * 0.28, 0.0, 1.0));
                fgL += fgT * approxCloud * (1.0 - stepT);
                fgT *= stepT;
                if (fgT < 0.02) {
                    fgT = 0.0;
                    break;
                }
            }
            s += stepDt;
        }
        // Exact radiative-transfer blend identity with foreground cloud already in framebuffer:
        // (1 - A) * (fgL + fgT * bg) + A * (fgL + fgT * col) == fgL + fgT * ((1 - A) * bg + A * col)!
        col = fgL + fgT * col;
        alpha *= smoothstep(0.02, 0.22, fgT);
        if (alpha <= 0.004) { discard_fragment(); }
    }

    return float4(sanitizeHDR(col, 32.0), alpha);
}
