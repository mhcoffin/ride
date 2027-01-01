// MARK: - Linear HDR Color Space & Analytical Sky/Mountain IBL

// Exact IEC 61966-2-1 sRGB -> Linear inverse matching linearToSrgb (preserves shadow toe detail!)
float3 srgbToLinear(float3 c) {
    float3 x = max(c, float3(0.0));
    return mix(x / 12.92, pow((x + 0.055) / 1.055, float3(2.4)), step(float3(0.04045), x));
}

float3 linearToSrgb(float3 c) {
    float3 x = max(c, float3(0.0));
    return mix(12.92 * x, 1.055 * pow(x, float3(1.0 / 2.4)) - 0.055, step(float3(0.0031308), x));
}

// MARK: - Physical Rayleigh + Mie + Ozone Sky, Volumetric Clouds & Multi-km Distant Alpine Ranges

inline float hgPhase(float cosTheta, float g) {
    float g2 = g * g;
    float denom = max(1e-4, 1.0 + g2 - 2.0 * g * cosTheta);
    return (1.0 - g2) / (4.0 * 3.14159265 * pow(denom, 1.5));
}

// Physical single-scattering Rayleigh + Mie + Chappuis Ozone atmospheric sky radiance (Linear HDR).
// Uses Kasten-Young spherical airmass so horizon scattering & zenith depth are physically continuous.
float3 evalPhysicalSkyBase(float3 rayDir, float3 sunD, bool isAlpine) {
    float h = clamp(rayDir.y, -0.35, 1.0);
    float sinE = max(0.0, h);
    // Kasten-Young relative optical airmass (1.0 at zenith, ~26 at horizon; clamped to avoid horizon blackening)
    float airmass = 1.0 / (sinE + 0.15 * pow(sinE * 57.2958 + 3.885, -1.253));
    float mR = min(airmass, isAlpine ? 11.5 : 13.5);
    float mM = min(airmass, isAlpine ? 8.5 : 11.5);

    // Rayleigh, Mie aerosol & ozone absorption optical depths
    float3 betaR = isAlpine ? float3(0.042, 0.108, 0.275) : float3(0.048, 0.120, 0.295);
    float  betaM = isAlpine ? 0.022 : 0.040;
    float3 betaO = isAlpine ? float3(0.024, 0.018, 0.002) : float3(0.020, 0.015, 0.002);

    float3 tau = betaR * mR + float3(betaM * mM) + betaO * (mR * 0.45);
    float3 trans = exp(-tau);

    float cosTheta = dot(rayDir, sunD);
    float sunDot = max(0.0, cosTheta);
    float phaseR = 0.75 * (1.0 + cosTheta * cosTheta);
    float phaseM = 0.65 * hgPhase(cosTheta, isAlpine ? 0.78 : 0.75)
                 + 0.35 * hgPhase(cosTheta, 0.38);

    // Wavelength-dependent Rayleigh + Mie in-scattering with gentle multi-scattering ambient sky lift
    float3 scatterNum = betaR * (phaseR * 0.56) + float3(betaM) * (phaseM * (isAlpine ? 1.55 : 1.95));
    float3 scatterDen = max(betaR + float3(betaM) + betaO * 0.25, float3(1e-4));
    float3 sunIrr = isAlpine ? float3(1.52, 1.50, 1.46) : float3(1.62, 1.48, 1.24);
    float3 inScatter = (scatterNum / scatterDen) * (1.0 - trans) * sunIrr;

    // Multi-scattering skylight floor (keeps zenith rich alpine cerulean & horizon luminous rather than dim!)
    float3 zenithMS  = isAlpine ? float3(0.014, 0.068, 0.310) : float3(0.026, 0.115, 0.365);
    float3 horizonMS = isAlpine ? float3(0.460, 0.650, 0.865) : float3(0.560, 0.675, 0.780);
    float3 multiScatter = mix(horizonMS, zenithMS, pow(sinE, 0.48)) * (isAlpine ? 0.62 : 0.66);

    float3 col = inScatter + multiScatter;

    // Subtle warm golden-hour solar aureole & atmospheric horizon glow toward the sun
    float horizonMask = exp(-sinE * (isAlpine ? 6.5 : 5.2));
    float3 warmHaloCol = isAlpine ? float3(1.00, 0.88, 0.70) : float3(1.00, 0.76, 0.46);
    col += warmHaloCol * pow(sunDot, 7.0) * (0.20 + 0.34 * horizonMask);
    col += warmHaloCol * pow(sunDot, 48.0) * (isAlpine ? 0.95 : 1.05);

    // Smooth below-horizon ground-scatter rolloff (prevents sharp seam behind distant valleys)
    if (h < 0.0) {
        float3 groundMist = isAlpine ? float3(0.32, 0.46, 0.62) : float3(0.34, 0.42, 0.48);
        col = mix(col, groundMist, smoothstep(0.0, -0.18, h));
    }
    return max(col, float3(0.0));
}

// Physical linear HDR Forest Valley sky dome (matches skyFragment & linear fog dissolve!)
float3 evalForestSkyBase(float3 rayDir, float3 sunD) {
    return evalPhysicalSkyBase(rayDir, sunD, false);
}

// Physical linear HDR Alpine High cerulean sky dome (matches skyFragment & linear fog dissolve!)
float3 evalAlpineSkyBase(float3 rayDir, float3 sunD) {
    return evalPhysicalSkyBase(rayDir, sunD, true);
}

// Shared 2D cumulus cloud weather coverage map in world meters (5 noise taps -> fast in foliage & cloud passes;
// drives BOTH volumetric sky clouds & physically aligned world ground shadows!)
float evalCloudCoverage(float2 worldXZ, float t, bool isAlpine) {
    float2 wind = float2(t * 16.0, -t * 9.0);
    float2 p = (worldXZ + wind) * 0.00026;
    float2 warp = float2(
        vnoise2(p * 1.45 + float2(3.1, -4.7)),
        vnoise2(p * 1.45 + float2(-6.4, 8.2))
    ) * 0.44;
    float2 q = p + warp;
    float macro = vnoise2(q) * 0.56
                + vnoise2(q * 2.18 + float2(11.3, -5.9)) * 0.28
                + vnoise2(q * 4.55 + float2(-7.1, 13.4)) * 0.16;
    float lo = isAlpine ? 0.50 : 0.45;
    float hi = isAlpine ? 0.78 : 0.75;
    return smoothstep(lo, hi, macro);
}

// Coupled terrain/foliage cloud shadow projected along sunDir onto the 2.0 km cumulus slab (1:1 aligned with sky clouds!)
float evalWorldCloudShadow(float3 worldPos, float3 sunD, float t, bool isAlpine) {
    float heightToCloud = max(120.0, 2000.0 - worldPos.y);
    float2 projXZ = worldPos.xz + sunD.xz * (heightToCloud / max(0.24, sunD.y));
    float cov = evalCloudCoverage(projXZ, t, isAlpine);
    // Keep outdoor sunlit rides bright & vibrant while carving believable drifting cloud shadow bands
    float minSun = isAlpine ? 0.80 : 0.76;
    return mix(1.0, minSun, cov * 0.85);
}

// Fast 2x2x2 jittered 3D Worley billow evaluator (single hash33 per cell -> puffy cumulus lobes at 3x lower ALU!)
float worley3Billow(float3 p) {
    float3 base = floor(p - 0.5);
    float minD = 4.0;
    for (int z = 0; z <= 1; z++) {
        for (int y = 0; y <= 1; y++) {
            for (int x = 0; x <= 1; x++) {
                float3 c = base + float3(float(x), float(y), float(z));
                float3 h = hash33(c);
                float3 diff = (c + 0.18 + 0.64 * h) - p;
                minD = min(minD, dot(diff, diff));
            }
        }
    }
    return clamp(1.0 - sqrt(minD) * 0.92, 0.0, 1.0);
}

// Volumetric 3D cumulus density at world-space position `pos` inside slab [cloudBase, cloudTop].
// Smooth, band-limited density ramp avoids step-slicing artifacts even on single-frame renders!
float sampleCumulusDensity(float3 pos, float hFrac, float cov, float t, bool isAlpine, float detailWeight) {
    // Flat cumulus condensation base + towering billowing cauliflower tops driven by local coverage
    float maxTop = mix(0.46, 0.96, cov);
    float heightProfile = smoothstep(0.0, 0.22, hFrac) * (1.0 - smoothstep(maxTop * 0.52, maxTop, hFrac));
    if (heightProfile <= 0.006) { return 0.0; }

    float3 windOff = float3(t * 16.0, 0.0, -t * 9.0);
    float3 q = (pos + windOff) * 0.00095;
    q.xz += float2(0.18, -0.10) * hFrac;

    float baseBillow = worley3Billow(q);
    float baseNoise = fbm3Fast2(q * 1.55 + float3(2.3, 1.1, 4.7));
    float shape = mix(baseNoise, baseBillow, 0.60);

    float baseDensity = cov * heightProfile - (1.0 - shape) * 0.38;
    if (baseDensity <= 0.002) { return 0.0; }

    if (detailWeight > 0.05 && baseDensity > 0.04) {
        float erodeW = worley3Billow(q * 2.45 + float3(5.4, 2.7, -3.1));
        float erodeAmt = mix(0.24, 0.14, hFrac) * detailWeight;
        baseDensity = max(0.0, baseDensity - (1.0 - erodeW) * erodeAmt);
    }
    return clamp(baseDensity * (isAlpine ? 2.05 : 2.20), 0.0, 1.0);
}

// Raymarched 3D Volumetric Cumulus + Subtle High-Altitude Alpine Cirrus (24-step empty-skipping curved slab,
// capped optical march span & full-step jitter -> zero horizontal step banding, 1:1 world-aligned with ground shadows!)
float3 evalVolumetricSkyClouds(
    float3 skyCol,
    float3 rayDir,
    float3 camPos,
    float3 sunD,
    float t,
    float ign,
    bool isAlpine,
    int marchSteps = 24
) {
    float h = rayDir.y;
    if (h <= 0.008) { return skyCol; }

    float3 col = skyCol;
    float cosTheta = dot(rayDir, sunD);
    float sunDot = max(0.0, cosTheta);

    // 1. Delicate high-altitude wispy alpine cirrus at ~8.2 km
    if (h > 0.04) {
        float cirrusDist = 8200.0 / max(h, 0.075);
        float2 cPos = (camPos.xz * 0.15 + rayDir.xz * cirrusDist + float2(t * 24.0, -t * 12.0)) * 0.00014;
        float2 stretchP = float2(cPos.x * 0.82 + cPos.y * 0.57, (-cPos.x * 0.57 + cPos.y * 0.82) * 2.6);
        float2 warp = float2(vnoise2(cPos * 1.6 + 4.1), vnoise2(cPos * 1.6 - 7.3)) * 0.65;
        float strandA = fbm2(stretchP + warp);
        float cirrus = smoothstep(isAlpine ? 0.58 : 0.64, 0.86, strandA);
        float cirrusFade = smoothstep(0.04, 0.20, h) * (1.0 - smoothstep(0.72, 0.99, h) * 0.40);
        float3 cirrusLit = mix(float3(1.12, 1.18, 1.30), float3(1.88, 1.72, 1.48), pow(sunDot, 3.0) * 0.55);
        col = mix(col, cirrusLit, cirrus * cirrusFade * (isAlpine ? 0.24 : 0.15));
    }

    // 2. Curved-planet slab intersection for 3D volumetric cumulus layer (base 1.45 km, top 3.25 km)
    const float planetR = 6371000.0;
    const float cloudBase = 1450.0;
    const float cloudTop  = 3250.0;
    const float slabThick = cloudTop - cloudBase;
    float r0 = planetR + max(0.0, camPos.y * 0.25);
    float rInner = planetR + cloudBase;
    float rOuter = planetR + cloudTop;

    float b = r0 * h;
    float discIn  = b * b + (rInner * rInner - r0 * r0);
    float discOut = b * b + (rOuter * rOuter - r0 * r0);
    if (discIn <= 0.0 || discOut <= 0.0) { return col; }

    float tStart = max(0.0, -b + sqrt(discIn));
    float tRawEnd = min(28000.0, -b + sqrt(discOut));
    // Cap march span to 8.5 km so stepLen stays finely sampled (~200..350 m) with ZERO horizontal banding!
    float tEnd = min(tRawEnd, tStart + 8500.0);
    if (tEnd <= tStart + 120.0) { return col; }

    float totalLen = tEnd - tStart;
    float stepLen = totalLen / float(marchSteps);

    float phase = mix(hgPhase(cosTheta, 0.70), hgPhase(cosTheta, -0.25), 0.38);
    float phaseGain = 0.74 + phase * 1.40;
    float3 sunCloudCol = isAlpine ? float3(2.42, 2.34, 2.14) : float3(2.52, 2.22, 1.80);
    float3 skyTopAmb   = isAlpine ? float3(0.46, 0.65, 0.96) : float3(0.48, 0.62, 0.85);
    float3 skyBotAmb   = isAlpine ? float3(0.16, 0.25, 0.42) : float3(0.18, 0.25, 0.38);
    float3 groundFill  = isAlpine ? float3(0.16, 0.22, 0.16) : float3(0.18, 0.22, 0.13);

    float3 accumLight = float3(0.0);
    float transmittance = 1.0;
    float distWeightSum = 0.0;
    float avgDist = 0.0;
    // Full-step IGN jitter breaks up all horizontal raymarch slices cleanly
    float marchDist = tStart + ign * stepLen;

    // World-space origin aligns visible 3D cumulus directly with evalWorldCloudShadow on terrain & trees!
    float3 rayOrigin = float3(camPos.x, 0.0, camPos.z);
    const float sigmaExt = 0.00185;

    for (int i = 0; i < marchSteps; i++) {
        float3 pos = rayOrigin + rayDir * marchDist;
        // Fast 4-tap 2D coverage check skips empty blue sky BEFORE any 3D Worley noise!
        float cov = evalCloudCoverage(pos.xz, t, isAlpine);
        if (cov > 0.015) {
            float alt = sqrt(marchDist * marchDist + 2.0 * r0 * marchDist * h + r0 * r0) - planetR;
            float hFrac = clamp((alt - cloudBase) / slabThick, 0.0, 1.0);
            float detailW = 1.0 - smoothstep(7500.0, 14000.0, marchDist);

            float dens = sampleCumulusDensity(pos, hFrac, cov, t, isAlpine, detailW);
            if (dens > 0.004) {
                // 2-tap sun optical-depth march (sunlit silver-lining tops vs cool shadowed cloud bases)
                float lightTau = 0.0;
                const float lSteps[2] = { 190.0, 580.0 };
                const float lWts[2]   = { 320.0, 680.0 };
                for (int j = 0; j < 2; j++) {
                    float3 lp = pos + sunD * lSteps[j];
                    float lAlt = alt + sunD.y * lSteps[j];
                    float lh = clamp((lAlt - cloudBase) / slabThick, 0.0, 1.0);
                    if (lh < 0.98) {
                        float lCov = evalCloudCoverage(lp.xz, t, isAlpine);
                        float lProf = smoothstep(0.0, 0.18, lh) * (1.0 - smoothstep(0.55, 0.98, lh));
                        lightTau += lCov * lProf * lWts[j];
                    }
                }
                lightTau *= sigmaExt * 0.90;

                float attenPrimary = exp(-lightTau);
                float attenMulti   = exp(-lightTau * 0.24) * 0.56;
                float directLight  = max(attenPrimary, attenMulti);

                float stepTau = dens * stepLen * sigmaExt;
                float powder = 1.0 - exp(-stepTau * 2.2);
                float powderMix = mix(1.0, 0.65 + 0.55 * powder, 0.52 * (1.0 - sunDot * 0.65));

                float3 amb = mix(skyBotAmb + groundFill * 0.30, skyTopAmb, smoothstep(0.08, 0.82, hFrac));
                amb *= (0.66 + 0.42 * hFrac);

                float3 stepScatter = sunCloudCol * (directLight * powderMix * phaseGain) + amb * (0.84 + 0.32 * attenMulti);
                float stepTrans = exp(-stepTau);
                float3 integ = (stepScatter - stepScatter * stepTrans) / max(stepTau, 1e-4) * stepTau;
                accumLight += transmittance * integ;

                float wDist = transmittance * (1.0 - stepTrans);
                avgDist += marchDist * wDist;
                distWeightSum += wDist;
                transmittance *= stepTrans;
                if (transmittance < 0.03) {
                    transmittance = 0.0;
                    break;
                }
            }
        }
        marchDist += stepLen;
    }

    if (distWeightSum > 1e-4) {
        float effectiveDist = avgDist / distWeightSum;
        float cloudAlpha = 1.0 - transmittance;
        float horizonAerial = 1.0 - exp(-effectiveDist * (isAlpine ? 0.000040 : 0.000054));
        float horizonSoften = smoothstep(0.015, 0.095, h);
        float3 cloudRadiance = accumLight / max(cloudAlpha, 1e-4);
        cloudRadiance = mix(cloudRadiance, skyCol, clamp(horizonAerial * 0.86, 0.0, 0.92));
        col = mix(col, cloudRadiance, cloudAlpha * horizonSoften);
    }
    return col;
}

// Forward declaration so distant alpine ranges can share exact diffuse sky IBL
float3 evalDiffuseIBL(float3 n, bool isAlpine);

// True 2D Eroded Alpine Cordillera Heightfield H(x, z) in meters above camera base (6 noise taps -> 2.7x faster!):
// Produces real 3D sloping mountain flanks, glacial U-valleys, overlapping ridgelines & knife-edge arêtes
// (raymarched in 3D -> ZERO vertical cliff extrusion / shower-curtain walls!)
float evalDistantAlpineHeight(float2 xz, float dist, bool isAlpine, bool isRiverValley, float forwardBias) {
    // Gentle radial rise beyond the corridor edge into multi-km alpine massifs
    float distRamp = smoothstep(1150.0, 3200.0, dist);
    float farBoost = smoothstep(3000.0, 8800.0, dist);
    if (distRamp <= 0.001) { return -400.0; }

    float2 p = xz * (isRiverValley ? 0.00031 : 0.00024) + (isRiverValley ? float2(1.65, -0.85) : float2(0.0));
    // Single-octave organic domain warp carves sweeping glacial cirques & curved alpine arêtes
    float2 warp = float2(
        vnoise2(p * 1.15 + float2(3.7, -5.1)),
        vnoise2(p * 1.15 + float2(-6.3, 4.2))
    ) - 0.5;
    float2 q = p + warp * 0.55;

    float2x2 rot = float2x2(0.80, 0.60, -0.60, 0.80);
    float sum = 0.0;
    float amp = 0.56;
    float freq = 1.0;
    float weight = 1.0;
    for (int i = 0; i < 3; i++) {
        float n = vnoise2(q * freq);
        float ridge = 1.0 - abs(n * 2.0 - 1.0);
        ridge = ridge * ridge;
        sum += ridge * weight * amp;
        weight = clamp(0.28 + ridge * 1.45, 0.24, 1.0);
        q = rot * q + float2(7.3, -13.1);
        freq *= 2.08;
        amp *= 0.50;
    }

    // Broad valley basins alternating with towering glacial massifs
    float massifMask = 0.24 + 0.76 * smoothstep(0.18, 0.84, vnoise2(p * 0.52 + float2(11.3, -7.9)));
    if (isRiverValley) {
        // Rugged multi-peak granite & snow alpine cordillera framing the head of the valley (-Z)
        float headwallBoost = mix(0.70, 1.46, forwardBias);
        massifMask = mix(massifMask, 0.56 + 0.44 * massifMask, forwardBias);
        float maxPeakH = mix(460.0, 2150.0, farBoost) * headwallBoost;
        return -88.0 + sum * massifMask * maxPeakH * distRamp;
    }
    float maxPeakH = mix(360.0, 1740.0, farBoost) * (isAlpine ? 1.08 : 0.88);
    return -95.0 + sum * massifMask * maxPeakH * distRamp;
}

// True 3D Heightfield-Raymarched Distant Alpine Ranges (1.2 km .. 10.8 km):
// Every pixel intersects a real 3D sloped mountain flank with true 3D finite-difference terrain normals,
// natural overlapping ranges, glacial snowfields, dark granite ribs & physical Rayleigh/Mie aerial perspective!
float3 evalDistantAlpineRanges(
    float3 skyAndClouds,
    float3 rayDir,
    float3 camPos,
    float3 sunD,
    bool isAlpine,
    bool isRiverValley
) {
    float h = rayDir.y;
    float maxRayY = isRiverValley ? 0.34 : 0.26;
    if (h > maxRayY || h < -0.14) { return skyAndClouds; }

    float forwardBias = isRiverValley ? smoothstep(0.05, 0.82, -rayDir.z) : 0.0;

    // World-anchored origin (gently parallax-scaled so distant cordillera frames multi-hour rides smoothly!)
    float2 originXZ = camPos.xz * 0.30;
    float t = 1220.0;
    float prevT = t;
    bool hit = false;

    // 28 fine exponential 3D heightfield steps (1.0..1.2 km -> ~10.8 km, max step ~440 m -> crisp stipple-free silhouettes!)
    const int MARCH_STEPS = 28;
    for (int i = 0; i < MARCH_STEPS; i++) {
        float2 rpXZ = originXZ + rayDir.xz * t;
        float rayRelY = rayDir.y * t;
        float terrH = evalDistantAlpineHeight(rpXZ, t, isAlpine, isRiverValley, forwardBias);
        if (rayRelY < terrH) {
            hit = true;
            break;
        }
        prevT = t;
        t *= 1.078;
    }
    if (!hit) { return skyAndClouds; }

    // Binary refinement for crisp, artifact-free 3D ridge silhouettes (9 steps for River Valley's taller distant peaks)
    float lo = prevT;
    float hi = t;
    int refineSteps = isRiverValley ? 9 : 4;
    for (int b = 0; b < refineSteps; b++) {
        float mid = 0.5 * (lo + hi);
        float2 mXZ = originXZ + rayDir.xz * mid;
        if (rayDir.y * mid < evalDistantAlpineHeight(mXZ, mid, isAlpine, isRiverValley, forwardBias)) {
            hi = mid;
        } else {
            lo = mid;
        }
    }
    float hitT = 0.5 * (lo + hi);
    float2 hitXZ = originXZ + rayDir.xz * hitT;
    float hitY = evalDistantAlpineHeight(hitXZ, hitT, isAlpine, isRiverValley, forwardBias);

    // True 3D surface normal from central-difference gradient of H(x, z) -> genuine sloped mountain faces!
    float eps = clamp(hitT * 0.009, 18.0, 90.0);
    float hL = evalDistantAlpineHeight(hitXZ - float2(eps, 0.0), hitT, isAlpine, isRiverValley, forwardBias);
    float hR = evalDistantAlpineHeight(hitXZ + float2(eps, 0.0), hitT, isAlpine, isRiverValley, forwardBias);
    float hD = evalDistantAlpineHeight(hitXZ - float2(0.0, eps), hitT, isAlpine, isRiverValley, forwardBias);
    float hU = evalDistantAlpineHeight(hitXZ + float2(0.0, eps), hitT, isAlpine, isRiverValley, forwardBias);
    float3 mtnN = normalize(float3(hL - hR, 2.0 * eps, hD - hU));

    // High-frequency crag detail normal modulation evaluated once at hit point (3D world-space, zero vertical banding!)
    float2 cragP = hitXZ * 0.0042 + float2(hitY * 0.0025, 2.1);
    float cragA = vnoise2(cragP) * 0.65 + vnoise2(cragP * 2.1 + 7.1) * 0.35;
    float cragX = vnoise2(cragP + float2(0.14, 0.0)) * 0.65 + vnoise2((cragP + float2(0.14, 0.0)) * 2.1 + 7.1) * 0.35;
    float cragZ = vnoise2(cragP + float2(0.0, 0.14)) * 0.65 + vnoise2((cragP + float2(0.0, 0.14)) * 2.1 + 7.1) * 0.35;
    float cragFade = 1.0 - smoothstep(4800.0, 10200.0, hitT);
    mtnN = normalize(mtnN + float3((cragA - cragX) * 0.85, 0.0, (cragA - cragZ) * 0.85) * cragFade);

    // Geological stratification by true 3D elevation & slope:
    // Lower forested foothills -> weathered alpine granite -> crisp glacial snowfields & couloirs!
    float rockNoise = vnoise2(hitXZ * 0.0022 + float2(hitY * 0.0018, 7.3));
    float3 graniteCol = isAlpine
        ? mix(float3(0.11, 0.13, 0.18), float3(0.30, 0.32, 0.37), rockNoise)
        : mix(float3(0.10, 0.12, 0.15), float3(0.26, 0.27, 0.29), rockNoise);
    float3 forestBelt = isAlpine ? float3(0.045, 0.102, 0.062) : float3(0.042, 0.108, 0.048);

    float timberElev = isAlpine ? 220.0 : (isRiverValley ? mix(360.0, 260.0, forwardBias) : 340.0);
    float timberMask = (1.0 - smoothstep(timberElev * 0.45, timberElev, hitY + (rockNoise - 0.5) * 90.0))
                     * smoothstep(0.54, 0.82, mtnN.y);
    float3 surfAlbedo = mix(graniteCol, forestBelt, timberMask * (isAlpine ? 0.62 : 0.86));

    // Sun-aspect & slope-driven alpine snowpack (steep granite arêtes cut sharply through snow!)
    float snowLine = isAlpine ? 240.0 : (isRiverValley ? mix(540.0, 480.0, forwardBias) : 420.0);
    float sunAspect = dot(mtnN.xz, sunD.xz);
    float snowElev = smoothstep(snowLine - 90.0, snowLine + 160.0, hitY - sunAspect * 85.0 + (cragA - 0.5) * 140.0);
    float snowSlope = isRiverValley
        ? smoothstep(0.56, 0.78, mtnN.y + (cragA - 0.5) * 0.22)
        : smoothstep(0.46, 0.70, mtnN.y + (cragA - 0.5) * 0.18);
    float snowMask = clamp(snowElev * snowSlope, 0.0, 1.0);
    float3 snowAlb = float3(0.88, 0.92, 0.98);
    surfAlbedo = mix(surfAlbedo, snowAlb, snowMask * 0.95);

    // Physical sunlit mountain lighting + soft self-shadowing in lower glacial basins
    float3 sunLight = isAlpine ? float3(3.35, 3.18, 2.82) : float3(3.25, 2.92, 2.24);
    float3 ambSky = evalDiffuseIBL(mtnN, isAlpine);
    float ndl = max(0.0, dot(mtnN, sunD));
    // Cheap 1-tap directional ridge shadow toward the sun for extra 3D relief depth!
    float sunSampleH = evalDistantAlpineHeight(hitXZ + sunD.xz * 480.0, hitT, isAlpine, isRiverValley, forwardBias);
    float ridgeShadow = smoothstep(45.0, -35.0, sunSampleH - (hitY + sunD.y * 480.0));
    float3 shadowFill = mix(ambSky * float3(0.56, 0.76, 1.18), ambSky * float3(0.58, 0.84, 1.44), snowMask);
    float3 litMtn = surfAlbedo * (shadowFill * 0.66 + sunLight * (ndl * mix(0.28, 1.0, ridgeShadow)) * (isAlpine ? 0.90 : 0.80));

    // Physical Rayleigh + Mie aerial perspective by exact 3D hit distance + soft low-valley mist
    float3 skyHorizon = isAlpine ? evalAlpineSkyBase(normalize(float3(rayDir.x, max(0.01, h), rayDir.z)), sunD)
                                 : evalForestSkyBase(normalize(float3(rayDir.x, max(0.01, h), rayDir.z)), sunD);
    float aerialDensity = isAlpine ? 0.000110 : (isRiverValley ? mix(0.000145, 0.000082, forwardBias) : 0.000150);
    float aerialT = 1.0 - exp(-hitT * aerialDensity);
    float valleyMist = exp(-max(0.0, hitY + 90.0) * (isAlpine ? 0.0038 : (isRiverValley ? 0.0046 : 0.0030))) * (isRiverValley ? 0.26 : 0.34);
    float mistAmt = clamp(aerialT + valleyMist * (1.0 - aerialT), 0.0, isRiverValley ? 0.78 : 0.88);
    float3 mtnFinal = mix(litMtn, skyHorizon, mistAmt);

    // Smooth far-range fade into horizon sky right at the outer ~10.8 km limit
    float farFade = 1.0 - smoothstep(8800.0, 10800.0, hitT);
    return mix(skyAndClouds, mtnFinal, farFade);
}

// 3-band linear hemispherical diffuse sky & ground-bounce IBL irradiance (calibrated to sunlit outdoor daylight)
float3 evalDiffuseIBL(float3 n, bool isAlpine) {
    float up = clamp(n.y, 0.0, 1.0);
    float down = clamp(-n.y, 0.0, 1.0);
    float horiz = 1.0 - abs(n.y);
    if (isAlpine) {
        float3 zenithIrr  = float3(0.28, 0.52, 0.96);
        float3 horizIrr   = float3(0.50, 0.64, 0.84);
        float3 groundIrr  = float3(0.18, 0.24, 0.14);
        return zenithIrr * (up * 0.88) + horizIrr * (horiz * 0.78) + groundIrr * (down * 0.72) + float3(0.10, 0.14, 0.20);
    } else {
        float3 zenithIrr  = float3(0.32, 0.52, 0.84);
        float3 horizIrr   = float3(0.52, 0.60, 0.70);
        float3 groundIrr  = float3(0.17, 0.24, 0.11);
        return zenithIrr * (up * 0.84) + horizIrr * (horiz * 0.76) + groundIrr * (down * 0.74) + float3(0.10, 0.13, 0.14);
    }
}

// Analytical linear HDR specular environment reflection IBL:
// Evaluates the HDR sky dome + Mie solar aureole + reflected distant alpine ridge silhouettes + ground bounce,
// smoothly pre-filtered by surface roughness (0 = mirror tarn/helmet/eyes, 1 = matte/broad sheen).
float3 evalSpecularIBL(float3 reflDir, float roughness, float3 sunD, bool isAlpine) {
    float r = clamp(roughness, 0.02, 1.0);
    float3 dir = normalize(reflDir);
    float3 skyDir = normalize(float3(dir.x, max(0.015, dir.y), dir.z));
    float3 sharpSky = isAlpine ? evalAlpineSkyBase(skyDir, sunD) : evalForestSkyBase(skyDir, sunD);

    // Soft cloud shimmer in upper sky reflections (smoothly faded with roughness — zero hard boundary lines!)
    float cloudRoughW = 1.0 - smoothstep(0.45, 0.72, r);
    if (dir.y > 0.02 && cloudRoughW > 0.001) {
        float2 cUV = skyDir.xz / (skyDir.y + 0.24) * 0.65;
        float cAmt = smoothstep(0.50, 0.80, fbm2(cUV * 1.1)) * smoothstep(0.02, 0.18, dir.y) * cloudRoughW;
        sharpSky = mix(sharpSky, float3(1.28, 1.30, 1.32), cAmt * 0.42);
    }

    // Procedural distant mountain-ring & snow-peak reflection near horizon (smoothly faded with roughness!)
    float mtnRoughW = 1.0 - smoothstep(0.40, 0.65, r);
    if (dir.y > -0.02 && dir.y < 0.36 && mtnRoughW > 0.001) {
        float az = atan2(dir.x, -dir.z);
        float ridgeH = 0.07 + 0.09 * abs(sin(az * 3.2 + 0.6)) + 0.05 * sin(az * 7.8 - 1.1) + 0.025 * sin(az * 15.0 + 2.3);
        float mtnMask = (1.0 - smoothstep(ridgeH - 0.015, ridgeH + 0.025 + r * 0.08, dir.y)) * smoothstep(-0.02, 0.01, dir.y);
        float snowBand = smoothstep(ridgeH * 0.56, ridgeH * 0.82, dir.y);
        float3 mtnRock = isAlpine ? float3(0.07, 0.10, 0.15) : float3(0.04, 0.09, 0.06);
        float3 mtnSnow = isAlpine ? float3(0.74, 0.84, 0.96) : float3(0.60, 0.68, 0.76);
        float3 mtnCol = mix(mtnRock, mtnSnow, snowBand * (isAlpine ? 0.82 : 0.42));
        sharpSky = mix(sharpSky, mtnCol, mtnMask * mtnRoughW);
    }

    // Broad rough-surface environment approximation + grounded meadow/valley bounce below horizon
    float3 broadEnv = evalDiffuseIBL(dir, isAlpine) * 1.15;
    float3 groundCol = isAlpine ? float3(0.06, 0.11, 0.05) : float3(0.05, 0.10, 0.04);
    float3 envUpper = mix(sharpSky, broadEnv, smoothstep(0.08, 0.88, r));
    float belowMask = 1.0 - smoothstep(-0.14 - r * 0.15, 0.04 + r * 0.15, dir.y);
    return mix(envUpper, groundCol, belowMask);
}

// Shared by fully dissolved River Valley geometry and the sky pass, so clouds,
// sunlight and the range agree at the mesh boundary pixel for pixel.
float3 evalRiverValleySkyBackdrop(float3 rayDir, float3 camera, float3 sun, float time, float ign, constant RiverValleyFloorProfile& profile) {
    float3 col = evalPhysicalSkyBase(rayDir, sun, false);
    float sunDot = max(0.0, dot(rayDir, sun));
    col += float3(1.00, 0.92, 0.76) * smoothstep(0.9991, 0.99975, sunDot) * 10.5;
    float rangeHit = riverValleyRangeIntersection(rayDir, camera, profile);
    if (rangeHit > 0.0) {
        // Opaque ridges hide the cloud layer. Atmospheric scattering in front
        // of them uses clear sky radiance, not clouds behind the mountain.
        return shadeRiverValleyRange(col, rayDir, camera, sun, rangeHit, profile);
    }
    // Retain the same density, lighting and world-aligned cloud shadows with
    // a 12-step march, reserving GPU time for the watershed intersection.
    return evalVolumetricSkyClouds(col, rayDir, camera, sun, time, ign, false, 12);
}
