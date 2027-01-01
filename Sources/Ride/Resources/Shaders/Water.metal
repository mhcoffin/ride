// Multi-colored water-worn granite/slate river cobble & gravel bed (fwidth-filtered, exact periodic tiling).
// Shared between dry/wet riverbanks, shallow refracted streambeds, and glacial tarn pebble beaches!
float3 evalRiverCobbleBed(float2 wp, float fwWP, bool isAlpine) {
    float2 wpTile32 = wp - floor(wp / 32.0) * 32.0;
    float cobbleFade = 1.0 - smoothstep(0.24, 0.70, fwWP * 3.5);
    float fineFade   = 1.0 - smoothstep(0.24, 0.68, fwWP * 9.0);
    float macroStone = fbm2(wp * 0.45);

    float3 baseGranite = isAlpine ? float3(0.49, 0.50, 0.49) : float3(0.44, 0.43, 0.39);
    float3 col = baseGranite * (0.84 + 0.32 * macroStone);

    if (cobbleFade > 0.01) {
        // 32m * 3.5 = 112 exact integer period -> water-worn rounded ~28cm river cobbles!
        float4 vor = voronoi2D(wpTile32 * 3.5, 112.0);
        float h = vor.z;
        float h2 = vor.w;
        float gap = 1.0 - smoothstep(0.02, 0.16, vor.y);
        float3 stoneCol;
        if (h < 0.28) {
            stoneCol = float3(0.29, 0.31, 0.34); // dark river slate
        } else if (h < 0.58) {
            stoneCol = isAlpine ? float3(0.55, 0.56, 0.54) : float3(0.49, 0.47, 0.42); // weathered granite
        } else if (h < 0.82) {
            stoneCol = float3(0.57, 0.50, 0.40); // warm ochre-tan river stone
        } else {
            stoneCol = float3(0.68, 0.67, 0.63); // pale quartz cobble
        }
        stoneCol *= (0.86 + 0.26 * h2);
        stoneCol *= (1.0 - gap * 0.42);
        col = mix(col, stoneCol, cobbleFade * 0.88);
    }
    if (fineFade > 0.01) {
        // 32m * 9.0 = 288 exact integer period -> fine river sand & pea gravel between cobbles
        float gravel = vnoise2Periodic(wpTile32 * 9.0, 288.0);
        col *= mix(1.0, 0.88 + 0.24 * gravel, fineFade * 0.55);
    }
    return col;
}

// Photorealistic Turbulent Mountain Stream & River Shader:
// - Dual-phase curl-warped flow advection (kills flat laminar conveyor-belt stripes!)
// - Steep-slope step-pool cascade plunges, aerated turquoise boils & lacy multi-scale whitewater foam
// - Physical 3D step-pool waterfall curtains (vertical plunging filaments), hydraulic-jump boils & calm swirling plunge pools
// - Real 3D boulder obstacle interaction: potential-flow streamline deflection, upstream bow-wave collars & trailing V-wakes
// - Crystal-clear shallow refracted river cobbles + animated sunlight caustics + Beer-Lambert depth absorption
// - Schlick Fresnel sky/forest/peak reflections + fwidth-attenuated specular sun sparkles
float3 evalMountainStreamWater(
    float3 worldPos,
    float3 baseN,
    float roadU,
    float streamD,
    float energy,
    float halfW,
    float fallIn,
    float boilIn,
    float meanVelocity,
    float fwW,
    float t,
    float3 viewDir,
    float3 sunD,
    float3 sunLight,
    float shadow,
    float sunVis,
    bool isAlpine,
    const device float4* waterObstacles,
    uint obsStart,
    uint obsCount,
    const device float4* dynamicWaders,
    uint waderCount
) {
    float2 wp = worldPos.xz;
    float rawBankU = abs(roadU);
    float bankU = clamp(rawBankU, 0.0, 1.0);
    float uM = roadU * halfW;

    // Screen-space Nyquist pre-filters keep near ripples & filaments crisp while eliminating distant shimmer
    float chopFade    = 1.0 - smoothstep(0.04, 0.14, fwW);
    float foamWebFade = 1.0 - smoothstep(0.06, 0.24, fwW);
    float rippleFade  = 1.0 - smoothstep(0.08, 0.34, fwW);

    // Exact horizontal downstream basis directly from the downhill-tilted mesh normal
    float2 horizN = baseN.xz;
    float hLen = length(horizN);
    float2 flowFwd = (hLen > 1e-4) ? (horizN / hLen) : float2(0.0, 1.0);
    float2 flowRight = float2(-flowFwd.y, flowFwd.x);

    // 0. Real 3D River & Cascade Boulder Obstacle Interaction (continuous potential-flow deflection + bow waves + V-wakes!)
    float flowWarpU = 0.0;
    float flowWarpS = 0.0;
    float rockBowWave = 0.0;
    float rockWakeFoam = 0.0;
    float rockEddyMask = 0.0;
    float2 rockNormalPush = float2(0.0);

    uint maxObs = min(obsCount, 24u);
    for (uint k = 0; k < maxObs; k++) {
        float4 obs = waterObstacles[obsStart + k];
        float r = obs.w;
        float2 toFrag = wp - obs.xz;
        float maxRange = r * 4.8;
        float distSq = dot(toFrag, toFrag);
        if (distSq > maxRange * maxRange) { continue; }
        if (abs(worldPos.y - obs.y) > r * 2.8 + 1.8) { continue; }

        float radDist = sqrt(max(1e-5, distSq));
        float invR = 1.0 / max(0.28, r);
        float normDist = radDist * invR;
        float along = dot(toFrag, flowFwd);
        float across = dot(toFrag, flowRight);
        float acrossNorm = across * invR;

        // Continuous dipole-like streamline deflection (smoothly 0 along centerline -> zero seam; bends around flanks!)
        float deflectW = smoothstep(3.2, 0.85, normDist);
        float invR2 = 1.0 / max(0.36, normDist * normDist);
        flowWarpU -= clamp(acrossNorm, -1.4, 1.4) * deflectW * invR2 * 0.72;
        flowWarpS += clamp(-along * invR, -1.1, 1.1) * deflectW * 0.42;

        // Upstream bow-wave hydraulic pillow & bright white splash collar where rushing water slams into the rock!
        float upstreamFace = smoothstep(0.40, -0.75, along * invR);
        float collarArg = max(0.0, normDist - 0.90) / 0.40;
        float collar = exp(-(collarArg * collarArg));
        rockBowWave = max(rockBowWave, collar * (0.48 + 0.52 * upstreamFace));
        float2 radDir = toFrag / radDist;
        rockNormalPush += radDir * (collar * (0.45 + 0.55 * upstreamFace));

        // Downstream V-shaped churning shear wakes + turbulent lee eddy pocket directly behind the rock!
        if (along > -0.25 * r && along < 4.5 * r) {
            float wakeT = clamp((along + 0.15 * r) / (4.5 * r), 0.0, 1.0);
            float wakeHalfW = r * (0.76 + wakeT * 0.92);
            float absAc = abs(across);
            float shearArg = (absAc - wakeHalfW * 0.82) / max(0.18, r * (0.30 + wakeT * 0.36));
            float shearArm = exp(-(shearArg * shearArg));
            float leeCore = (1.0 - smoothstep(0.0, wakeHalfW * 0.95, absAc)) * (1.0 - smoothstep(0.0, 2.5 * r, along));
            float fadeDown = (1.0 - wakeT) * (1.0 - wakeT * 0.35);
            rockWakeFoam = max(rockWakeFoam, (shearArm * 0.92 + leeCore * 0.58) * fadeDown);
            rockEddyMask = max(rockEddyMask, leeCore * 0.85);
        }
    }

    // 0B. Dynamic Wading Wildlife Splash Collars, Concentric Ripples & Trailing Wakes
    uint maxWaders = min(waderCount, 16u);
    for (uint w = 0; w < maxWaders; w++) {
        float4 wad = dynamicWaders[w];
        float r = wad.w;
        if (r <= 0.05) { continue; }
        float2 toFrag = wp - wad.xz;
        float maxRange = r * 4.6;
        float distSq = dot(toFrag, toFrag);
        if (distSq > maxRange * maxRange) { continue; }
        if (abs(worldPos.y - wad.y) > 1.8) { continue; }

        float radDist = sqrt(max(1e-5, distSq));
        float invR = 1.0 / max(0.30, r);
        float normDist = radDist * invR;
        float2 radDir = toFrag / radDist;

        float collarArg = max(0.0, normDist - 0.85) / 0.48;
        float collar = exp(-(collarArg * collarArg));
        float ringEnv = smoothstep(0.65, 1.15, normDist) * (1.0 - smoothstep(1.3, 4.4, normDist)) * rippleFade;
        float ringWave = sin(radDist * 5.8 - t * 8.5);
        rockBowWave = max(rockBowWave, collar * 0.92 + max(0.0, ringWave) * ringEnv * 0.42);
        rockNormalPush += radDir * (collar * 0.55 + ringWave * ringEnv * 0.38);

        float along = dot(toFrag, flowFwd);
        float across = dot(toFrag, flowRight);
        if (along > -0.20 * r && along < 4.2 * r) {
            float wakeT = clamp((along + 0.10 * r) / (4.2 * r), 0.0, 1.0);
            float wakeHalfW = r * (0.72 + wakeT * 0.95);
            float shearArg = (abs(across) - wakeHalfW * 0.80) / max(0.20, r * (0.34 + wakeT * 0.36));
            float shearArm = exp(-(shearArg * shearArg));
            float fadeDown = (1.0 - wakeT) * (1.0 - wakeT * 0.35);
            rockWakeFoam = max(rockWakeFoam, shearArm * 0.80 * fadeDown);
        }
    }

    // Deflected stream-aligned coordinates (streamlines physically part around every 3D boulder!)
    float uDefl = uM + flowWarpU;
    float sDefl = streamD + flowWarpS;

    // 1. Identify the 3 Orthogonal Mountain Stream Regimes (separate fall & boil channels + band-limited diagonal braiding!):
    //    - chuteMacro keeps large diagonal chutes visible at distance (never reverting to straight bars),
    //      while fine octaves & chuteB fade via foamWebFade to eliminate distant lip/rapids shimmer!
    float2 chuteCoordA = float2(uDefl * 0.68 + sDefl * 0.24, sDefl * 0.30 - uDefl * 0.22);
    float chuteMacro = vnoise2(chuteCoordA) * 0.68 + vnoise2(chuteCoordA * 2.0 + 4.3) * 0.32;
    float chuteFine  = mix(chuteMacro, fbm2(chuteCoordA), foamWebFade);
    float chuteB     = mix(0.50, fbm2(float2(uDefl * 1.42 - 3.7, sDefl * 0.48 + uDefl * 0.38)), foamWebFade);
    float ledgeIrreg = chuteFine * 0.62 + chuteB * 0.38;
    float lipJit = (ledgeIrreg - 0.5) * 0.28;

    float pitchSteep = smoothstep(0.955 + lipJit * 0.04, 0.78, baseN.y);
    float lipPitch   = smoothstep(0.994, 0.945, baseN.y);
    float fallMask = clamp(max(pitchSteep, smoothstep(0.32 - lipJit, 0.88 - lipJit, fallIn) * lipPitch), 0.0, 1.0);
    float boilMask = clamp(smoothstep(0.20 - lipJit, 0.80 - lipJit, boilIn) * (1.0 - fallMask * 0.65), 0.0, 1.0);
    float poolMask = clamp(1.0 - max(fallMask, boilMask * 0.72), 0.0, 1.0);

    // 2. Plunge-Pool & Glide Swirling Motion:
    //    Spatially CONSTANT cycle frequency `cyc` guarantees phase NEVER drifts or breaks down into noise
    //    across waterfall-to-pool transitions even 3+ hours into a ride! Speed varies cleanly via flowDir/advSpan.
    float centerVel = 1.0 - bankU * bankU * 0.46;
    float baseSpeed = meanVelocity > 0.0 ? meanVelocity : mix(0.65, 2.45, energy * (1.0 - 0.50 * poolMask));
    float poolSpeed = baseSpeed * (0.65 + 0.45 * centerVel) * (1.0 - 0.62 * rockEddyMask);
    float eddyCurl  = (fbm2(float2(uDefl * 0.28, sDefl * 0.14)) - 0.5) * mix(0.95, 2.35, energy);

    const float cyc = 0.36;
    float p0 = fract(t * cyc);
    float p1 = fract(t * cyc + 0.5);
    float phaseBlend = abs(2.0 * p0 - 1.0);
    float advSpan = mix(2.0, 4.2, energy * (1.0 - 0.38 * poolMask));
    float2 flowDir = float2(eddyCurl * 0.48, poolSpeed * 0.68);

    float2 q0 = float2(uDefl * 0.62, sDefl * 0.44) - flowDir * (p0 * advSpan);
    float2 q1 = float2(uDefl * 0.62, sDefl * 0.44) - flowDir * (p1 * advSpan);
    float wA = fbm2(q0);
    float wB = fbm2(q1);
    float waveC = mix(wA, wB, phaseBlend);

    float wAX = fbm2(q0 + float2(0.18, 0.0));
    float wBX = fbm2(q1 + float2(0.18, 0.0));
    float wAZ = fbm2(q0 + float2(0.0, 0.18));
    float wBZ = fbm2(q1 + float2(0.0, 0.18));
    float dWdU = mix(wAX, wBX, phaseBlend) - waveC;
    float dWdS = mix(wAZ, wBZ, phaseBlend) - waveC;

    // High-frequency capillary ripples (band-limited via chopFade)
    float2 c0 = float2(uDefl * 1.95, sDefl * 1.45) - flowDir * (p0 * advSpan * 1.35);
    float2 c1 = float2(uDefl * 1.95, sDefl * 1.45) - flowDir * (p1 * advSpan * 1.35);
    float chop = (mix(vnoise2(c0), vnoise2(c1), phaseBlend) - 0.5) * chopFade;
    float chopX = (mix(vnoise2(c0 + float2(0.22, 0.0)), vnoise2(c1 + float2(0.22, 0.0)), phaseBlend) - 0.5) * chopFade;

    // 2B. Continuous Vertical Plunging Waterfall Curtains (periodic-wrapped so precision stays razor-sharp at 3+ hours!)
    float fallT1 = fmod(t * 4.4, 32.0);
    float fallT2 = fmod(t * 6.1, 32.0);
    float fallY1 = worldPos.y * 1.15 - floor((worldPos.y * 1.15) / 32.0) * 32.0;
    float fallY2 = worldPos.y * 0.72 - floor((worldPos.y * 0.72) / 32.0) * 32.0;
    float fallU1 = uDefl * 2.55 + eddyCurl * 0.25;
    float fallStreakA = fbm2Periodic(float2(fallU1, fallY1 + fallT1), 32.0);
    float fallStreakB = fbm2Periodic(float2(uDefl * 4.30 - 2.1, fallY2 + fallT2), 32.0);
    float fallCurtain = mix(0.50, fallStreakA * 0.62 + fallStreakB * 0.38, 0.35 + 0.65 * foamWebFade);
    float fallNormalX = (fbm2Periodic(float2(fallU1 + 0.20, fallY1 + fallT1), 32.0) - fallStreakA) * (1.25 * rippleFade);

    // 2C. Hydraulic-Jump Plunge Boil (churns upward & outward IN PLACE at the foot of every waterfall drop!)
    float boilPhase = fmod(t, 62.83185);
    float2 boilWarp = float2(sin(boilPhase * 2.7 + uDefl * 1.4), cos(boilPhase * 2.3 - sDefl * 1.2)) * 0.38;
    float boilA = fbm2(wp * 1.55 + boilWarp);
    float boilB = fbm2(wp * 2.65 - boilWarp * 1.35 + float2(3.1, -4.7));
    float boilChurn = mix(0.50, boilA * 0.60 + boilB * 0.40, 0.30 + 0.70 * foamWebFade);

    // Subtle secondary submerged cobble ripples only on rocky riffles (never overriding real 3D boulder wakes)
    float streamTile64 = streamD - floor(streamD / 64.0) * 64.0;
    float4 vorSub = voronoi2D(float2(uDefl * 0.44, streamTile64 * 0.30), 16.0);
    float subCobbleHit = smoothstep(0.26, 0.05, vorSub.x) * step(0.62, vorSub.z) * smoothstep(0.25, 0.75, energy) * poolMask;

    // 3. Turbulent 3D water surface normal (distinct calm pools vs steep vertical waterfall ripples vs boulder bow pillows!)
    float normalAmp = mix(0.52, 2.05, energy) * mix(0.72, 1.35, max(boilMask, fallMask)) * (0.18 + 0.82 * rippleFade);
    float2 localPerturb2 = flowRight * (dWdU * normalAmp + (chopX - chop) * (0.48 + 0.72 * energy) + fallNormalX * fallMask)
                         + flowFwd   * (dWdS * normalAmp + chop * (0.40 + 0.65 * energy) + (boilA - 0.5) * 1.35 * boilMask + subCobbleHit * 0.35 * rippleFade)
                         + rockNormalPush * (0.72 * (0.4 + 0.6 * rippleFade));
    float3 waterN = normalize(baseN + float3(localPerturb2.x, 0.0, localPerturb2.y));

    // 4. Crystal-Clear Shallow Water Depth, Refracted Submerged Cobbles & Animated Sun Caustics!
    float bankJit = (fbm2(wp * 0.28 + float2(4.1, -6.3)) - 0.5) * min(1.8, halfW * 0.52);
    float edgeDistM = max(0.0, (1.0 - rawBankU) * halfW + bankJit);
    // Plunge pools are naturally deeper & darker emerald/sapphire than shallow riffles!
    float poolDepthBoost = 1.0 + poolMask * smoothstep(0.18, 0.60, energy) * 0.45;
    float waterDepth = clamp(edgeDistM * mix(0.42, 0.64, smoothstep(1.5, 8.0, halfW)) * poolDepthBoost, 0.03, 2.8);

    float2 refrWP = wp + waterN.xz * clamp(waterDepth * 0.24, 0.02, 0.32);
    float3 bedCobblesLin = srgbToLinear(evalRiverCobbleBed(refrWP, fwW, isAlpine) * 0.72);

    // Animated dual-layer Voronoi sun caustics dancing on sunlit shallow river stones!
    float causticBoost = 0.0;
    float causticFade = (1.0 - smoothstep(0.05, 0.22, fwW)) * (1.0 - smoothstep(0.35, 1.35, waterDepth)) * (1.0 - fallMask * 0.85) * sunVis;
    if (causticFade > 0.01) {
        float2 rTile = refrWP - floor(refrWP / 32.0) * 32.0;
        float4 ca1 = voronoi2D(rTile * 2.25 + float2(t * 0.30, -t * 0.45), 72.0);
        float4 ca2 = voronoi2D(rTile * 2.25 + float2(-t * 0.24, t * 0.38) + 11.7, 72.0);
        float cNet = pow(clamp(1.0 - min(ca1.y, ca2.y) * 2.6, 0.0, 1.0), 3.2);
        causticBoost = cNet * 1.45 * causticFade;
    }
    float3 bedIBL = evalDiffuseIBL(baseN, isAlpine);
    float3 litBed = bedCobblesLin * (bedIBL * 0.78 + sunLight * (max(0.25, dot(baseN, sunD)) * sunVis * 0.88 + causticBoost));

    // Beer-Lambert depth absorption: deep glassy emerald/sapphire plunge pools vs luminous aerated jade falls & boils!
    float3 absorb = isAlpine ? float3(1.50, 0.50, 0.33) : float3(1.62, 0.60, 0.46);
    float3 deepCol = isAlpine ? float3(0.008, 0.068, 0.145) : float3(0.010, 0.058, 0.080);
    float3 aeratedCol = isAlpine ? float3(0.085, 0.420, 0.520) : float3(0.068, 0.310, 0.340);
    float aeration = clamp(
        fallMask * 0.88 + boilMask * 0.76 + (rockBowWave * 0.65 + rockWakeFoam * 0.55)
        + smoothstep(0.35, 0.92, energy) * 0.32 * poolMask,
        0.0, 0.96
    );
    float waterLightScale = 0.55 + 0.65 * max(0.2, dot(baseN, sunD)) * sunVis;
    float3 scatterCol = mix(deepCol, aeratedCol, aeration) * waterLightScale;
    float3 trans = exp(-waterDepth * absorb);
    float3 waterBody = mix(scatterCol, litBed, trans * (1.0 - aeration * 0.68));

    // 5. Physically Driven Foam Composition:
    //    - Vertical falling whitewater curtains (streaky plunging filaments pouring over rock steps!)
    //    - Churning hydraulic-jump plunge boils (frothy white impact cushions at every waterfall foot!)
    //    - Real 3D boulder bow waves, splash collars & trailing V-shaped wakes!
    //    - Delicate lacy shoreline foam along irregular banks!
    float fWebA = fbm2(q0 * 2.55 + float2(waveC * 1.6, 0.0));
    float fWebB = fbm2(q1 * 2.55 + float2(waveC * 1.6, 0.0));
    float foamWeb = mix(0.50, mix(fWebA, fWebB, phaseBlend), foamWebFade);
    float fineBubbles = mix(0.50, vnoise2(c0 * 2.1), chopFade);

    // Vertical waterfall curtain foam: braided frothy falling plumes alternating with glossy turquoise glass chutes
    float waterfallFoam = fallMask * smoothstep(0.30, 0.76, fallCurtain * 0.54 + ledgeIrreg * 0.38 + fineBubbles * 0.16);
    // Plunge-pool hydraulic boil cushion: ragged churning pillows & trailing foam tongues below each drop
    float boilFoam = boilMask * smoothstep(0.32, 0.78, boilChurn * 0.52 + ledgeIrreg * 0.38 + fineBubbles * 0.16);
    // Real 3D boulder bow-wave collar + trailing frothy V-wake plumes (delicate on calm glides, roaring in rapids!)
    float boulderWakeGain = mix(0.58, 1.0, smoothstep(0.10, 0.34, energy));
    float realBoulderFoam = clamp(
        (rockBowWave * smoothstep(0.20, 0.58, foamWeb * 0.55 + boilChurn * 0.45 + 0.24) * 1.05
        + rockWakeFoam * smoothstep(0.26, 0.64, foamWeb * 0.65 + fineBubbles * 0.35 + 0.12) * 0.95) * boulderWakeGain,
        0.0, 0.96
    );
    // Irregular braided whitewater threads on steep bouldery rapids/chutes (restrained in calm pools so falls pop!)
    float rapidThread = smoothstep(0.46, 0.82, foamWeb * 0.48 + ledgeIrreg * 0.34 + fineBubbles * 0.18 + energy * 0.10);
    float poolStreakFoam = rapidThread * smoothstep(0.34, 0.88, energy) * poolMask * 0.58;
    float shoreEdge = 1.0 - smoothstep(0.0, 0.42 + energy * 0.38, edgeDistM);
    float shoreFoam = shoreEdge * smoothstep(0.42, 0.76, foamWeb * 0.65 + waveC * 0.35) * (0.34 + 0.50 * energy);
    float subWakeFoam = subCobbleHit * smoothstep(0.34, 0.68, foamWeb * 0.6 + fineBubbles * 0.4) * 0.55;

    float foam = clamp(
        max(max(waterfallFoam * 0.92, boilFoam * 0.86), realBoulderFoam)
        + poolStreakFoam + shoreFoam * 0.48 + subWakeFoam,
        0.0, 0.95
    );

    // 6. Physically-Plausible Linear IBL Reflection (calm pools mirror HDR sky & peaks; frothy rapids scatter!)
    float ndv = clamp(dot(waterN, viewDir), 0.02, 1.0);
    float fresnel = clamp(0.02 + 0.96 * pow(max(0.0, 1.0 - ndv), 4.6), 0.02, 0.95);
    float3 reflDir = reflect(-viewDir, waterN);
    float waterRough = clamp(0.06 + energy * 0.22 + aeration * 0.18, 0.05, 0.48);
    float3 envRefl = evalSpecularIBL(reflDir, waterRough, sunD, isAlpine);
    float bankReflMask = smoothstep(0.26, 0.02, reflDir.y) * (0.30 + 0.46 * smoothstep(0.35, 0.95, bankU));
    float3 bankTint = isAlpine ? float3(0.032, 0.088, 0.062) : float3(0.024, 0.074, 0.036);
    envRefl = mix(envRefl, bankTint, bankReflMask);

    float reflWeight = fresnel * (1.0 - foam * 0.88) * mix(0.90, 0.44, aeration);
    float3 col = mix(waterBody, envRefl, reflWeight);
    col *= mix(0.58, 1.0, shadow);

    // True HDR dual-lobe sun specular glints (pinpoint diamond sparkles trigger soft bloom!)
    float3 halfVec = normalize(sunD + viewDir);
    float ndh = max(0.0, dot(waterN, halfVec));
    float glintFade = 1.0 - smoothstep(0.05, 0.22, fwW);
    float diamondSparkle = pow(ndh, 150.0) * 2.40 * glintFade * (1.0 - foam * 0.78) * sunVis;
    float crestSheen = pow(ndh, 24.0) * 0.26 * (0.30 + 0.70 * max(energy, fallMask)) * sunVis;
    col += sunLight * (diamondSparkle + crestSheen);

    // Composite luminous aerated waterfall & wake foam (linear HDR sunlit white vs glacier-blue shadow!)
    float foamNdl = clamp((dot(waterN, sunD) + 0.22) / 1.22, 0.0, 1.0) * sunVis;
    float3 foamIrr = evalDiffuseIBL(waterN, isAlpine) * float3(0.86, 0.96, 1.12) + sunLight * foamNdl * 0.82;
    float3 foamShade = float3(0.86, 0.90, 0.93) * foamIrr;
    col = mix(col, foamShade, foam);
    return col;
}

// Crystal-Clear Glacial Alpine Tarn Shader (Linear HDR + Sky/Mountain-Ring Specular IBL):
// - Shallow refracted granite cobble beaches & dancing sun caustics -> Beer-Lambert turquoise -> deep sapphire
// - Crossed gentle wind ripples + mirror-like HDR sky, cloud & snow-peak Fresnel reflections
float3 evalGlacialTarnWater(
    float3 worldPos,
    float radialU,
    float minRadiusM,
    float fwW,
    float t,
    float3 viewDir,
    float3 sunD,
    float3 sunLight,
    float shadow,
    float sunVis,
    const device float4* dynamicWaders,
    uint waderCount
) {
    float2 wp = worldPos.xz;
    float rU = clamp(radialU, 0.0, 1.0);
    float rippleFade = 1.0 - smoothstep(0.05, 0.20, fwW);
    float waveFade   = 1.0 - smoothstep(0.10, 0.42, fwW);

    // Crossed gentle mountain-breeze capillary wave trains (band-limited in distance -> mirror-smooth horizon!)
    float2 uv1 = wp * 0.24 + float2(t * 0.16, -t * 0.11);
    float2 uv2 = wp * 0.62 + float2(-t * 0.13, t * 0.19);
    float w1 = fbm2(uv1);
    float w2 = mix(0.5, vnoise2(uv2), rippleFade);
    float rX = (fbm2(uv1 + float2(0.16, 0.0)) - w1) * (0.58 * waveFade) + (mix(0.5, vnoise2(uv2 + float2(0.20, 0.0)), rippleFade) - w2) * 0.22;
    float rZ = (fbm2(uv1 + float2(0.0, 0.16)) - w1) * (0.58 * waveFade) + (mix(0.5, vnoise2(uv2 + float2(0.0, 0.20)), rippleFade) - w2) * 0.22;

    // Dynamic concentric ripples & splash collar around wading animals in calm glacial tarns
    float wadeFoam = 0.0;
    uint maxWaders = min(waderCount, 16u);
    for (uint w = 0; w < maxWaders; w++) {
        float4 wad = dynamicWaders[w];
        float r = wad.w;
        if (r <= 0.05) { continue; }
        float2 toFrag = wp - wad.xz;
        float maxRange = r * 5.0;
        float distSq = dot(toFrag, toFrag);
        if (distSq > maxRange * maxRange) { continue; }
        if (abs(worldPos.y - wad.y) > 1.8) { continue; }
        float radDist = sqrt(max(1e-5, distSq));
        float normDist = radDist / max(0.30, r);
        float2 radDir = toFrag / radDist;
        float collarArg = max(0.0, normDist - 0.85) / 0.46;
        float collar = exp(-(collarArg * collarArg));
        float ringEnv = smoothstep(0.65, 1.10, normDist) * (1.0 - smoothstep(1.4, 4.8, normDist)) * waveFade;
        float ringWave = sin(radDist * 5.4 - t * 7.5);
        rX += radDir.x * (collar * 0.35 + ringWave * ringEnv * 0.28);
        rZ += radDir.y * (collar * 0.35 + ringWave * ringEnv * 0.28);
        wadeFoam = max(wadeFoam, collar * 0.80 + max(0.0, ringWave) * ringEnv * 0.32);
    }
    float3 lakeN = normalize(float3(rX, 1.0, rZ));

    // Organic shore depth from irregular cove rim (radialU == 1.0 sits right at the visible beach!)
    float shoreJit = (fbm2(wp * 0.18 + float2(-3.7, 5.1)) - 0.5) * 1.6;
    float shoreDistM = max(0.0, (1.0 - radialU) * minRadiusM + shoreJit);
    float depth = clamp(shoreDistM * 0.42, 0.03, 3.8);

    // Crystal-clear shallow granite cobble floor + subtle shimmering sun caustics!
    float2 refrWP = wp + lakeN.xz * clamp(depth * 0.20, 0.02, 0.26);
    float3 bedCobblesLin = srgbToLinear(evalRiverCobbleBed(refrWP, fwW, true) * 0.78);
    float causticBoost = 0.0;
    float causticFade = (1.0 - smoothstep(0.05, 0.22, fwW)) * (1.0 - smoothstep(0.5, 1.8, depth)) * sunVis;
    if (causticFade > 0.01) {
        float2 rTile = refrWP - floor(refrWP / 32.0) * 32.0;
        float4 ca1 = voronoi2D(rTile * 2.25 + float2(t * 0.18, -t * 0.14), 72.0);
        float cNet = pow(clamp(1.0 - ca1.y * 2.8, 0.0, 1.0), 3.4);
        causticBoost = cNet * 1.25 * causticFade;
    }
    float3 litBed = bedCobblesLin * (evalDiffuseIBL(float3(0.0, 1.0, 0.0), true) * 0.80 + sunLight * (sunVis * 0.76 + causticBoost));

    // Iconic glacier-flour Beer-Lambert absorption: clear pebble rim -> vivid glacial turquoise -> deep alpine sapphire
    float3 trans = exp(-depth * float3(1.38, 0.44, 0.28));
    float3 midTurquoise = float3(0.018, 0.250, 0.360);
    float3 deepSapphire = float3(0.006, 0.072, 0.215);
    float3 lakeScatter = mix(midTurquoise, deepSapphire, smoothstep(0.9, 3.2, depth)) * (0.58 + 0.56 * sunVis);
    float3 waterBody = mix(lakeScatter, litBed, trans);

    // Mirror-calm HDR Sky, Cloud & Snow-Capped Mountain-Ring IBL Reflection + evergreen shore bounce
    float ndv = clamp(dot(lakeN, viewDir), 0.02, 1.0);
    float fresnel = clamp(0.03 + 0.95 * pow(max(0.0, 1.0 - ndv), 4.6), 0.03, 0.96);
    float3 reflDir = reflect(-viewDir, lakeN);
    float3 envRefl = evalSpecularIBL(reflDir, 0.04, sunD, true);
    float shoreTreeRefl = smoothstep(0.22, 0.02, reflDir.y) * smoothstep(0.55, 0.98, rU);
    envRefl = mix(envRefl, float3(0.024, 0.075, 0.042), shoreTreeRefl * 0.52);

    float3 col = mix(waterBody, envRefl, fresnel * 0.88);
    col *= mix(0.64, 1.0, shadow);

    // True HDR diamond sun glint across calm tarn wavelets
    float3 halfVec = normalize(sunD + viewDir);
    float sparkle = pow(max(0.0, dot(lakeN, halfVec)), 170.0) * 2.65 * rippleFade * sunVis;
    col += sunLight * sparkle;

    // Delicate organic lapping shore foam only right at the rocky waterline + wading splash foam
    float lapLine = (1.0 - smoothstep(0.0, 0.42, shoreDistM)) * smoothstep(0.44, 0.76, w1 * 0.65 + w2 * 0.35);
    float3 lapFoam = float3(0.84, 0.90, 0.95) * (evalDiffuseIBL(float3(0.0, 1.0, 0.0), true) * 0.90 + sunLight * 0.65 * sunVis);
    col = mix(col, lapFoam, clamp(max(lapLine * 0.42, wadeFoam * 0.68), 0.0, 0.85));
    return col;
}
