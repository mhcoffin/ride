// Distance-bandlimited ridged FBM: fades high-frequency octaves smoothly with view distance
// so distant peaks stay crisp without sub-pixel normal aliasing or rock/snow shimmer.
float ridgedFbm2Bandlimited(float2 p, float oct2Weight, float oct3Weight) {
    float2x2 rot = float2x2(0.80, 0.60, -0.60, 0.80);

    float n0 = 1.0 - abs(vnoise2(p) * 2.0 - 1.0);
    n0 = n0 * n0;
    float w = clamp(n0 * 1.8, 0.25, 1.0);
    float v = 0.55 * n0;

    p = rot * p * 2.06 + float2(13.7, -19.3);
    float n1 = 1.0 - abs(vnoise2(p) * 2.0 - 1.0);
    n1 = n1 * n1 * w;
    w = clamp(n1 * 1.8, 0.25, 1.0);
    v += 0.264 * n1;

    if (oct2Weight > 0.01) {
        p = rot * p * 2.06 + float2(13.7, -19.3);
        float n2 = 1.0 - abs(vnoise2(p) * 2.0 - 1.0);
        n2 = n2 * n2 * w;
        w = clamp(n2 * 1.8, 0.25, 1.0);
        v += 0.127 * n2 * oct2Weight;

        if (oct3Weight > 0.01) {
            p = rot * p * 2.06 + float2(13.7, -19.3);
            float n3 = 1.0 - abs(vnoise2(p) * 2.0 - 1.0);
            n3 = n3 * n3 * w;
            v += 0.061 * n3 * oct3Weight;
        }
    }
    return v;
}

float fbm3Fast2(float3 p) {
    float v = 0.62 * vnoise3(p);
    v += 0.32 * vnoise3(p * 2.12 + float3(11.3, 23.7, 7.9));
    return v;
}

// Fast 3D angular granite/cliff block evaluator (2x2x2 jittered Voronoi cells).
// `crackW` widens smoothly with screen-space pixel footprint so joint fissures stay anti-aliased at all ranges.
// Returns:
// - outCrack: 0 in narrow recessed fracture joints between rock slabs, 1 on slab faces
// - outCellTone: per-slab mineral tone [0..1] (varies granite/gneiss/warm quartz across fractured blocks)
// - outFacetGrad: chiseled planar slab tilt + properly inward-recessed fissure bevel perturbation!
void evalRockBlocks3D(
    float3 p,
    float crackW,
    thread float& outCrack,
    thread float& outCellTone,
    thread float3& outFacetGrad
) {
    float3 baseCell = floor(p - 0.5);
    float d1 = 8.0;
    float d2 = 8.0;
    float3 r1 = float3(0.0);
    float3 r2 = float3(0.0);
    float3 winCell = baseCell;
    float3 winH = float3(0.5);

    for (int z = 0; z <= 1; z++) {
        for (int y = 0; y <= 1; y++) {
            for (int x = 0; x <= 1; x++) {
                float3 c = baseCell + float3(float(x), float(y), float(z));
                float3 h = float3(
                    hash13(c),
                    hash13(c + float3(19.3, 37.1, 13.7)),
                    hash13(c + float3(41.7, 11.9, 29.3))
                );
                float3 pt = c + (0.20 + 0.60 * h);
                float3 r = pt - p;
                float d = dot(r, r);
                if (d < d1) {
                    d2 = d1; r2 = r1;
                    d1 = d;  r1 = r;
                    winCell = c;
                    winH = h;
                } else if (d < d2) {
                    d2 = d;  r2 = r;
                }
            }
        }
    }

    float f1 = sqrt(max(d1, 1e-6));
    float f2 = sqrt(max(d2, 1e-6));
    float edge = max(0.0, f2 - f1);

    // Recessed fracture crevice between adjacent rock slabs (width adapts to pixel footprint to prevent sub-pixel shimmer)
    float cw = clamp(crackW, 0.12, 0.42);
    float tCrack = clamp(edge / cw, 0.0, 1.0);
    float crack = tCrack * tCrack * (3.0 - 2.0 * tCrack);
    float dCrack = (6.0 * tCrack * (1.0 - tCrack)) / cw;

    // Planar cleavage tilt per granite facet minus +grad(crack) so joint walls tilt INTO the recessed fissure!
    float3 gEdge = (r1 / f1) - (r2 / f2);
    float3 slabTilt = (winH - 0.5) * 1.15;
    float slabBlend = smoothstep(0.03, max(0.18, cw * 1.25), edge);
    outCrack = crack;
    outCellTone = hash13(winCell + float3(73.1, 17.9, 51.3));
    outFacetGrad = slabTilt * slabBlend - gEdge * (dCrack * 0.055);
}

// Multi-scale Nyquist-bandlimited mountain rock relief:
// - Domain-warped 3D fractured granite crags, intermittent cleavage fissures & gritty rock micro-roughness (40m..750m!)
// - Intermittent folded geological strata shelves (never periodic zebra stripes, never closed Voronoi hexagons!)
// - Tangent-projected & length-capped normal perturbation so steep cliffs never flip into the back hemisphere.
float3 evalTerrainRelief(
    float3 worldPos,
    float3 baseN,
    float viewDist,
    float rockiness,
    float macroPatch,
    float fw3,
    thread float& creviceOut,
    thread float& rockCrackOut,
    thread float& rockToneOut,
    thread float& strataBenchOut
) {
    float2 wp = worldPos.xz;
    float oct2Weight = 1.0 - smoothstep(180.0, 440.0, viewDist);
    float oct3Weight = 1.0 - smoothstep(90.0, 240.0, viewDist);
    float distFadeMed = 1.0 - smoothstep(520.0, 1020.0, viewDist) * 0.35;

    // 1. Medium-scale bandlimited ridge/rib structure (drives both turf hills and jagged peak buttress ribs)
    float mEps = mix(1.15, 2.50, smoothstep(200.0, 680.0, viewDist));
    float mC = ridgedFbm2Bandlimited(wp * 0.082, oct2Weight, oct3Weight);
    float mX = ridgedFbm2Bandlimited((wp + float2(mEps, 0.0)) * 0.082, oct2Weight, oct3Weight);
    float mZ = ridgedFbm2Bandlimited((wp + float2(0.0, mEps)) * 0.082, oct2Weight, oct3Weight);
    creviceOut = mC;
    float medStr = mix(0.26, 0.88, rockiness) * distFadeMed;
    float3 perturb = float3((mC - mX) * medStr, 0.0, (mC - mZ) * medStr);

    // 2. Domain-warped 3D fractured alpine granite + gritty surface micro-roughness (Nyquist band-limited via fw3!)
    rockCrackOut = 0.90;
    rockToneOut = 0.50;
    strataBenchOut = 0.0;
    if (rockiness > 0.03) {
        // Rotate into steeply-dipping tectonic fracture coordinates (granite buttresses & vertical dihedrals)
        float3 rCoord = float3(
            worldPos.x * 0.866 + worldPos.z * 0.500,
            worldPos.y * 0.52 + (worldPos.x * 0.08 - worldPos.z * 0.06),
            -worldPos.x * 0.500 + worldPos.z * 0.866
        );

        // Macro crag facets (~17m scale — crisp on 200..650m mountain walls, faded cleanly before Nyquist)
        float macroBlockFade = 1.0 - smoothstep(1.35, 4.4, fw3);
        // Medium granite fractures (~5.7m scale — crisp on 60..280m cliffs)
        float medBlockFade   = 1.0 - smoothstep(0.38, 1.30, fw3);
        // Fine gritty granite roughness (~1.6m scale — breaks smooth slab faces into tactile weathered stone!)
        float fineGritFade   = 1.0 - smoothstep(0.16, 0.62, fw3);

        float combinedCrack = 1.0;
        float combinedTone = 0.0;
        float toneW = 0.0;

        if (macroBlockFade > 0.01) {
            float c0, t0;
            float3 g0;
            // Organic single-octave 3D domain warp breaks up Voronoi edges cleanly at half the ALU cost
            float3 w0 = float3(
                vnoise3(rCoord * 0.044 + float3(2.1, 7.3, 4.5)),
                vnoise3(rCoord * 0.044 + float3(11.4, 3.2, 8.9)),
                vnoise3(rCoord * 0.044 + float3(6.7, 13.1, 1.8))
            ) - 0.5;
            float crackW0 = max(0.12, fw3 * 0.058 * 1.6);
            evalRockBlocks3D(rCoord * 0.058 + w0 * 1.45, crackW0, c0, t0, g0);
            float3 g0W = float3(g0.x * 0.866 - g0.z * 0.500, g0.y * 0.62, g0.x * 0.500 + g0.z * 0.866);
            perturb += g0W * (0.52 * rockiness * macroBlockFade);
            // Mask fissures intermittently so cracks open along jagged rock joints instead of closed polygon outlines!
            float crackGate0 = smoothstep(0.30, 0.74, vnoise3(rCoord * 0.095 + float3(4.2, 1.8, 7.1)));
            combinedCrack = min(combinedCrack, mix(1.0, c0, macroBlockFade * crackGate0));
            combinedTone += t0 * macroBlockFade;
            toneW += macroBlockFade;
        }

        if (medBlockFade > 0.01) {
            float c1, t1;
            float3 g1;
            float3 rCoord2 = float3(
                worldPos.x * 0.500 - worldPos.z * 0.866,
                worldPos.y * 0.78,
                worldPos.x * 0.866 + worldPos.z * 0.500
            );
            float3 w1 = float3(
                vnoise3(rCoord2 * 0.12 + float3(5.1, 1.9, 8.3)),
                vnoise3(rCoord2 * 0.12 + float3(14.2, 7.6, 2.4)),
                vnoise3(rCoord2 * 0.12 + float3(3.8, 11.5, 13.1))
            ) - 0.5;
            float crackW1 = max(0.12, fw3 * 0.175 * 1.6);
            evalRockBlocks3D(rCoord2 * 0.175 + w1 * 1.15 + float3(9.4, 3.7, 14.2), crackW1, c1, t1, g1);
            float3 g1W = float3(g1.x * 0.500 + g1.z * 0.866, g1.y * 0.70, -g1.x * 0.866 + g1.z * 0.500);
            perturb += g1W * (0.42 * rockiness * medBlockFade);
            float crackGate1 = smoothstep(0.28, 0.72, vnoise3(rCoord2 * 0.22 + float3(8.7, 3.1, 5.9)));
            combinedCrack = min(combinedCrack, mix(1.0, 0.35 + 0.65 * c1, medBlockFade * crackGate1));
            combinedTone += t1 * 0.65 * medBlockFade;
            toneW += 0.65 * medBlockFade;
        }

        // Fine gritty granite fracture roughness inside slab faces (eliminates smooth cartoon rock planes!)
        if (fineGritFade > 0.01) {
            float3 gp = worldPos * 0.42;
            float gEps = clamp(fw3 * 0.55, 0.14, 0.45);
            float gC = fbm3Fast2(gp);
            float gX = fbm3Fast2(gp + float3(gEps * 0.42, 0.0, 0.0));
            float gY = fbm3Fast2(gp + float3(0.0, gEps * 0.42, 0.0));
            float gZ = fbm3Fast2(gp + float3(0.0, 0.0, gEps * 0.42));
            perturb += float3(gC - gX, gC - gY, gC - gZ) * (1.55 * rockiness * fineGritFade);
        }

        rockCrackOut = combinedCrack;
        rockToneOut = (toneW > 0.01) ? (combinedTone / toneW) : 0.5;

        // Subtle, laterally-intermittent folded strata shelves (never periodic rings!)
        float strataFade = 1.0 - smoothstep(1.6, 5.2, fw3);
        float strataPatch = smoothstep(0.32, 0.76, fbm2(wp * 0.022 + float2(-6.1, 3.8)));
        float foldWarp = (macroPatch - 0.5) * 18.0 + (fbm2(wp * 0.014 + float2(5.4, -8.2)) - 0.5) * 12.0;
        float tiltedY = worldPos.y + (wp.x * 0.045 - wp.y * 0.035) + foldWarp;
        float pBand = tiltedY * 0.34;
        float bench = (sin(pBand) + 0.30 * sin(pBand * 2.0 - 0.55) * medBlockFade) * strataPatch;
        strataBenchOut = clamp(bench * strataFade, -1.0, 1.0);
        float dBenchDy = (cos(pBand) * 0.34) * strataPatch;
        float wallMask = 1.0 - smoothstep(0.65, 0.96, baseN.y);
        perturb.y += dBenchDy * 0.38 * rockiness * wallMask * strataFade;
    }

    // 3. Small-scale near-field turf hummocks & scree micro-relief (< 210m)
    float nearFade = 1.0 - smoothstep(35.0, 210.0, viewDist);
    if (nearFade > 0.01) {
        float sEps = 0.36;
        float sC = fbm2(wp * 0.42);
        float sX = fbm2((wp + float2(sEps, 0.0)) * 0.42);
        float sZ = fbm2((wp + float2(0.0, sEps)) * 0.42);
        float smallStr = mix(0.66, 0.78, rockiness) * nearFade;
        perturb += float3((sC - sX) * smallStr, 0.0, (sC - sZ) * smallStr);
    }

    // Project onto tangent plane of baseN and clamp magnitude so stacked perturbations can never flip the normal
    float3 surfP = perturb - baseN * dot(perturb, baseN);
    float pLen = length(surfP);
    if (pLen > 0.85) { surfP *= (0.85 / pLen); }
    return normalize(baseN + surfP);
}

// Physical alpine geology & sharp snowpack shading shared across Alpine High and Forest Valley.
// Replaces muddy airbrushed snow/rock gradients with:
// - Chiseled angular alpine granite/gneiss slabs with intermittent dark fracture fissures & gritty mineral grain
// - Physically driven snowpack depth (`min(elevationBudget, slopeHoldingCapacity)`) with `fwidth(snowDepth)` Nyquist AA
// - Concave couloir snow fingers, wind-scoured bare rock ribs/arêtes, intermittent rock-shelf snow pockets & crevice spindrift
// - Distinct wind-sculpted smooth snow normal (`snowN`) vs chiseled fractured rock normal (`rockN`)!
void evalAlpineRockAndSnow(
    float3 worldPos,
    float3 geomN,
    float3 rockN,
    float3 sunD,
    float relH,
    float gully,
    float sediment,
    float ridge,
    float cobbleMask,
    float macroPatch,
    float rockCrevice,
    float rockCrack,
    float rockBlockTone,
    float strataBench,
    float fw3,
    bool isAlpine,
    float3 dryCobble,
    thread float3& albedo,
    thread float& outRockMask,
    thread float& outSnowMask,
    thread float3& outSnowN,
    thread float& outRockAO,
    thread float& outSnowLipShadow
) {
    // Fast meadow early-out: low-elevation gentle valley meadows have zero cliff rock and strictly zero snowpack!
    if (relH < (isAlpine ? 6.0 : 12.0) && geomN.y > 0.84 && ridge < 0.25) {
        outRockMask = 0.0;
        outSnowMask = 0.0;
        outSnowN = geomN;
        outRockAO = 1.0;
        outSnowLipShadow = 1.0;
        return;
    }

    float2 wp = worldPos.xz;
    float fineDetailFade = 1.0 - smoothstep(0.18, 0.65, fw3);
    float medDetailFade  = 1.0 - smoothstep(1.35, 4.4, fw3);
    float driftMacroFade = 1.0 - smoothstep(2.8, 8.5, fw3);

    // Effective geological slope: smooth out high-frequency rockN perturbation at far distances so snow edge never shimmers!
    float rockSlopeY = clamp(mix(geomN.y, rockN.y, 0.42 * medDetailFade) + strataBench * 0.06, 0.0, 1.0);

    // 1. Crisp rock exposure vs. meadow/forest (in Forest Valley, keep forested conifer slopes below treeline green!)
    float rockEdgeBreak = (fbm2(wp * 0.055) - 0.5) * 0.14 + (rockBlockTone - 0.5) * 0.12 * medDetailFade;
    float cliffSlope = smoothstep(0.75, 0.63, rockSlopeY + rockEdgeBreak);
    float elevRock = isAlpine
        ? smoothstep(14.5, 22.0, relH + (macroPatch - 0.5) * 6.5 - gully * 4.5 + (rockBlockTone - 0.5) * 3.5) * 0.96
        : smoothstep(32.0, 48.0, relH + (macroPatch - 0.5) * 8.0 - gully * 6.0) * smoothstep(0.84, 0.62, rockSlopeY) * 0.92;
    float ridgeRock = ridge * smoothstep(isAlpine ? 9.0 : 14.0, isAlpine ? 20.0 : 32.0, relH) * 0.90;
    float rockMask = clamp(max(cliffSlope * 0.98, max(elevRock, ridgeRock)), 0.0, 0.98) * (1.0 - cobbleMask * 0.55);

    // 2. Crisp multi-tone alpine granite / gneiss coloration (weathered gritty faces + intermittent dark crevices!)
    float rockVar = fbm2(wp * 0.024 + float2(9.2, -3.7));
    float rockGrain = (medDetailFade > 0.02) ? fbm3Fast2(worldPos * 0.16) : 0.5;
    float fineSpeckle = (fineDetailFade > 0.02) ? vnoise3(worldPos * 0.72) : 0.5;

    float3 fissureDark  = isAlpine ? float3(0.16, 0.18, 0.22) : float3(0.16, 0.17, 0.19);
    float3 coolGranite  = isAlpine ? float3(0.35, 0.37, 0.41) : float3(0.33, 0.34, 0.36);
    float3 paleQuartz   = isAlpine ? float3(0.55, 0.55, 0.53) : float3(0.52, 0.50, 0.46);
    float3 warmOchre    = isAlpine ? float3(0.51, 0.45, 0.37) : float3(0.49, 0.42, 0.34);
    float3 alpineLichen = isAlpine ? float3(0.32, 0.37, 0.27) : float3(0.27, 0.32, 0.23);

    // Organic granite mineral tone blending fracture facets, broad gneiss veining & fine gritty mineral grain
    float slabMix = clamp(rockBlockTone * 0.32 + rockVar * 0.36 + rockGrain * 0.32 + (fineSpeckle - 0.5) * 0.24 * fineDetailFade, 0.0, 1.0);
    float3 rockCol = mix(coolGranite, paleQuartz, smoothstep(0.24, 0.78, slabMix));
    float warmPatch = smoothstep(0.50, 0.84, rockVar * 0.65 + strataBench * 0.35);
    rockCol = mix(rockCol, warmOchre, warmPatch * 0.38);

    // Subtle, intermittent recessed rock crevices (natural granite fissures without cartoon black outlines!)
    float jointShade = smoothstep(0.04, 0.42, rockCrack);
    rockCol = mix(fissureDark, rockCol, 0.74 + 0.26 * jointShade);
    rockCol *= mix(1.0, 0.86 + 0.28 * rockGrain, medDetailFade);

    // Subtle crustose alpine lichen on lower, flatter granite slabs
    float lichenMask = smoothstep(0.64, 0.86, rockSlopeY) * (1.0 - smoothstep(18.0, 32.0, relH)) * smoothstep(0.42, 0.74, rockVar);
    rockCol = mix(rockCol, alpineLichen, lichenMask * 0.30);

    albedo = mix(albedo, rockCol, rockMask);

    // Coarse angular talus / scree aprons accumulating beneath steep upper cliffs & inside rocky draws
    float screeMask = smoothstep(isAlpine ? 12.5 : 17.5, isAlpine ? 25.0 : 35.0, relH)
                    * sediment * smoothstep(0.84, 0.56, rockSlopeY) * (1.0 - cobbleMask) * 0.56;
    albedo = mix(albedo, mix(dryCobble * 0.88, paleQuartz * 0.82, 0.48), screeMask);

    // 3. Physically driven snowpack depth & SHARP snow-to-rock transition (NO airbrushed frosting, NO zebra stripes!)
    //    Gate couloir snow trapping above road-level valleys so low stream banks stay green and early-out never seams!
    float couloirElevGate = smoothstep(isAlpine ? 11.0 : 20.0, isAlpine ? 20.0 : 32.0, relH);
    float couloirTrap = (gully * (isAlpine ? 13.5 : 16.5) + (1.0 - jointShade) * 2.8) * couloirElevGate;
    float ridgeScour  = ridge * (isAlpine ? 8.8 : 10.2) + smoothstep(0.52, 0.88, rockCrevice) * 5.4;
    float2 flatN = float2(geomN.x, geomN.z);
    float flatNLen = length(flatN);
    float sunXZLen = length(float2(sunD.x, sunD.z));
    float2 sunXZ = (sunXZLen > 1e-4) ? (float2(sunD.x, sunD.z) / sunXZLen) : float2(0.0, 1.0);
    float sunAspect = (flatNLen > 0.02) ? (dot(flatN / flatNLen, sunXZ) * smoothstep(0.02, 0.25, flatNLen)) : 0.0;
    float aspectShift = sunAspect * 4.5;

    // Band-limited multi-scale fractal snow-drift breakup along the snowline edge
    float driftBreak = (fbm2(wp * 0.036 + float2(-2.1, 6.4)) - 0.5) * 9.5 * driftMacroFade
                     + (fbm2(wp * 0.105 + float2(7.3, -4.1)) - 0.5) * 4.8 * medDetailFade
                     + (rockBlockTone - 0.5) * 3.4 * medDetailFade
                     + (vnoise2(wp * 0.28) - 0.5) * 1.6 * fineDetailFade;

    float snowBaseElev = isAlpine ? 22.0 : 40.0;
    float elevExcess = (relH + couloirTrap - ridgeScour - aspectShift + driftBreak - snowBaseElev) / 13.5;

    // Angle of repose: driven primarily by geological slope + subtle intermittent strata ledges!
    float criticalSlopeY = mix(0.66, 0.48, clamp(elevExcess * 0.55, 0.0, 1.0));
    float benchBoost = strataBench * 0.055;
    float slopeMargin = (rockSlopeY + benchBoost - criticalSlopeY) * 3.2;

    // Snowpack depth requires BOTH elevation budget AND slope stability (min cuts rock ribs sharply through summit snow!)
    float snowDepth = min(elevExcess, slopeMargin)
                    + max(0.0, elevExcess - 0.72) * 0.16 * smoothstep(0.30, 0.56, rockSlopeY);

    // Derivative-adaptive edge width (`fwidth(snowDepth)`): razor-crisp up close, shimmer-free anti-aliased on distant peaks!
    float snowEdgeW = clamp(max(0.045, fwidth(snowDepth) * 1.15), 0.045, 0.35);
    float snowMask = smoothstep(-snowEdgeW, snowEdgeW, snowDepth);

    // Localized wind-blown spindrift caught ONLY inside narrow rock-joint crevices & flat micro-pockets near snow!
    float nearSnowZone = smoothstep(-0.48, -0.02, snowDepth) * (1.0 - snowMask);
    float pocketCatch = (1.0 - jointShade) * smoothstep(0.38, 0.72, rockSlopeY) * 0.85
                      + smoothstep(0.45, 0.88, strataBench) * 0.55;
    float spindriftMask = clamp(nearSnowZone * pocketCatch * (0.45 + 0.55 * smoothstep(0.35, 0.75, macroPatch)), 0.0, 0.74);

    // Subtle dark contact rim right beneath the physical snowpack edge (gives snowpack real thickness on rock!)
    float snowLip = smoothstep(-snowEdgeW * 2.2, -snowEdgeW * 0.2, snowDepth) * (1.0 - snowMask);
    outSnowLipShadow = 1.0 - snowLip * 0.24 * rockMask;

    // 4. Distinct wind-sculpted smooth snowpack normal (`snowN`) vs chiseled rock normal (`rockN`):
    //    Sastrugi ripples fade out early (`fw3 = 0.16..0.55`) so mid-distance snow never sparkles!
    float sastrugiFade = 1.0 - smoothstep(0.16, 0.55, fw3);
    float3 snowN = normalize(mix(geomN, rockN, 0.15 * medDetailFade));
    if (snowMask > 0.02 && sastrugiFade > 0.02) {
        float2 windCoord = float2(wp.x * 0.12 + wp.y * 0.04, -wp.x * 0.04 + wp.y * 0.30);
        float wEps = clamp(fw3 * 0.35, 0.15, 0.65);
        float sC = fbm2(windCoord);
        float sX = fbm2(windCoord + float2(wEps * 0.12, -wEps * 0.04));
        float sZ = fbm2(windCoord + float2(wEps * 0.04,  wEps * 0.30));
        float3 windPerturb = float3(sC - sX, 0.0, sC - sZ) * (0.38 * sastrugiFade);
        snowN = normalize(snowN + windPerturb);
    }

    float3 snowAlbedo = isAlpine
        ? mix(float3(0.93, 0.96, 1.00), float3(0.98, 0.99, 1.00), smoothstep(0.35, 0.80, macroPatch))
        : mix(float3(0.90, 0.94, 0.98), float3(0.96, 0.98, 1.00), smoothstep(0.35, 0.80, macroPatch));

    albedo = mix(albedo, snowAlbedo * 0.92, spindriftMask * 0.70);
    albedo = mix(albedo, snowAlbedo, snowMask * 0.97);

    // Natural fracture crevice AO on bare rock (snow fills & smooths crevices so AO lifts cleanly on snowpack)
    float crackAO = 1.0 - (1.0 - jointShade) * 0.20 * rockMask * (1.0 - snowMask);
    float ribAO   = 1.0 - (1.0 - smoothstep(0.12, 0.64, rockCrevice)) * 0.22 * rockMask * (1.0 - snowMask * 0.82);
    outRockAO = crackAO * ribAO;
    outRockMask = rockMask;
    outSnowMask = snowMask;
    outSnowN = snowN;
}

// Multi-scale fwidth-bandlimited meadow & hillside ground-cover texture:
// Uses domain-warped organic FBM + fine fibrous thatch/blade stipple (ZERO polygonal/Voronoi cell artifacts!)
// so meadows read as rich tufted pasture, dry fescue streaks, earthy banks & hillside heather at all distances.
float3 evalMeadowTurfDetail(
    float2 wp,
    float3 baseN,
    float relH,
    float wetness,
    float gully,
    float sediment,
    float macroPatch,
    float distFromRoad,
    float fwWP,
    bool isAlpine,
    thread float3& outTurfN,
    thread float& outTurfAO
) {
    float2 wpTile32 = wp - floor(wp / 32.0) * 32.0;

    float clumpFade  = 1.0 - smoothstep(0.32, 0.85, fwWP * 0.95);
    float thatchFade = 1.0 - smoothstep(0.28, 0.74, fwWP * 4.5);
    float fiberFade  = 1.0 - smoothstep(0.26, 0.68, fwWP * 11.0);

    // 1. Organic domain-warped macro/medium pasture breakup (smooth, non-repeating, zero Voronoi seams!)
    float2 warp = float2(fbm2(wp * 0.11 + float2(3.1, -4.7)), fbm2(wp * 0.11 + float2(-6.3, 8.2))) * 2.8;
    float2 wpW  = wp + warp;
    float clumpPatch  = fbm2(wpW * 0.16);
    float shrubMottle = fbm2(wpW * 0.38 + float2(-9.2, 5.4));
    float medTurf     = mix(0.5, fbm2(wpW * 0.95), clumpFade);

    // 2. Fine fibrous grass-blade & thatch stipple (periodic & strictly fwidth-pre-filtered -> crisp close, zero shimmer far!)
    float thatch = (thatchFade > 0.01) ? (vnoise2Periodic(wpTile32 * 4.5, 144.0) - 0.5) * thatchFade : 0.0;
    float fiberA = (fiberFade > 0.01)  ? (vnoise2Periodic(wpTile32 * 11.0, 352.0) - 0.5) * fiberFade : 0.0;
    float fiberB = (fiberFade > 0.01)  ? (vnoise2Periodic(wpTile32 * 11.0 + float2(17.3, 9.1), 352.0) - 0.5) * fiberFade : 0.0;

    // 3. Natural botanical meadow palette (tamed olive-emerald pasture, warm straw fescue, heather & rocky hillside duff)
    float3 lushMeadow  = isAlpine ? float3(0.18, 0.39, 0.14) : float3(0.16, 0.36, 0.12);
    float3 warmPasture = isAlpine ? float3(0.32, 0.43, 0.17) : float3(0.30, 0.41, 0.15);
    float3 deepTurf    = isAlpine ? float3(0.11, 0.27, 0.11) : float3(0.10, 0.27, 0.10);
    float3 dryFescue   = isAlpine ? float3(0.46, 0.42, 0.21) : float3(0.42, 0.38, 0.19);
    float3 heathShrub  = isAlpine ? float3(0.13, 0.24, 0.12) : float3(0.11, 0.23, 0.11);
    float3 darkLoam    = float3(0.24, 0.21, 0.15);
    float3 hillScree   = isAlpine ? float3(0.36, 0.37, 0.36) : float3(0.33, 0.32, 0.28);

    float3 meadow = mix(lushMeadow, warmPasture, smoothstep(0.26, 0.74, macroPatch) * (1.0 - gully * 0.45));
    float moistMix = isAlpine
        ? clamp(gully * 0.52 + smoothstep(6.0, 20.0, relH) * 0.48, 0.0, 0.78)
        : clamp(gully * 0.62 + sediment * 0.28, 0.0, 0.76);
    meadow = mix(meadow, deepTurf, moistMix);

    // Sun-cured warm straw/ochre fescue drifts on drier knolls & organic meadow patches
    float dryMask = smoothstep(0.42, 0.76, macroPatch * 0.58 + clumpPatch * 0.42)
                  * (1.0 - gully * 0.72) * (1.0 - wetness * 0.85)
                  * smoothstep(0.40, 0.76, medTurf + thatch * 0.45);
    meadow = mix(meadow, dryFescue, dryMask * 0.52);

    // Rich midground hillside heather, dwarf-shrub & scree-outcrop mottling (kills bare "Play-Doh" green hills!)
    float midSlopeMask = smoothstep(14.0, 42.0, distFromRoad) * (1.0 - wetness * 0.85);
    float hillsideShrub = smoothstep(0.46, 0.76, shrubMottle)
                        * smoothstep(0.32, 0.70, clumpPatch)
                        * smoothstep(7.0, 20.0, distFromRoad)
                        * (1.0 - smoothstep(20.0, 34.0, relH))
                        * (1.0 - wetness * 0.85);
    meadow = mix(meadow, heathShrub, hillsideShrub * 0.62);

    // Subtle exposed scree & rocky soil streaks on steeper mid/distant slopes so hills read as weathered terrain
    float hillRockStreak = smoothstep(0.88, 0.68, baseN.y) * smoothstep(0.44, 0.78, clumpPatch * 0.6 + shrubMottle * 0.4) * midSlopeMask;
    meadow = mix(meadow, hillScree, hillRockStreak * 0.48);

    // Subtle dark loamy soil peeking through on steeper grass banks
    float bankSoil = smoothstep(0.92, 0.74, baseN.y) * smoothstep(0.40, 0.74, medTurf) * (1.0 - wetness * 0.7);
    meadow = mix(meadow, darkLoam, bankSoil * 0.38);

    // Tactile organic turf depth & fine fibrous blade variation (plus mid-range mottled micro-normal relief!)
    meadow *= (0.82 + 0.34 * medTurf);
    meadow += float3(0.060, 0.070, 0.024) * thatch + float3(0.060, 0.074, 0.022) * fiberA;

    // Smooth organic micro-normal relief from medium turf, mid-slope heather clusters & fine grass fibers
    float midBump = (shrubMottle - 0.5) * 0.32 * midSlopeMask;
    float3 fiberBump = float3((thatch * 0.34 + fiberA * 0.26 + midBump), 0.0, ((medTurf - 0.5) * 0.24 * clumpFade + fiberB * 0.26 - midBump * 0.75));
    outTurfN = normalize(baseN + fiberBump);
    outTurfAO = clamp(0.88 + 0.16 * medTurf - hillsideShrub * 0.14 - hillRockStreak * 0.08, 0.72, 1.0);
    return max(float3(0.02), meadow);
}
