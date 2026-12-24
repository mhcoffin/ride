// MARK: - True 3D Depth-Composited Volumetric Cloudscape Passes (Half-Res Raymarch -> Bilateral Upsample -> Near Whiteout)

struct SkyCloudVolumeParams {
    float4x4 invViewProjection; // Camera-relative inverse VP (camera at origin -> exact float32 ray reconstruction!)
    float4 cameraPosAndTime;    // xyz = camera world pos, w = visualTime
    float4 sunDirAndNearSplit;  // xyz = normalized sunDir, w = nearSplitDist (18.0 m)
    float4 fullResAndFrame;     // xy = fullW, fullH, z = frameIndex (0 when TAA off), w = ladder scale (1 = finest)
    float4 halfResAndFarZ;      // xy = halfW, halfH, z = farZ (4500.0 m), w = enableTAA (0 or 1)
    float4 cloudImmersion;      // x = camImmersion [0..1], y = workoutEffort [0..1], z = signed transitionPulse (+swell/-calm), w = wispPhaseOffset
    float4 weatherFront;        // x = aheadWeatherEffort [0..1], y = frontDistanceMeters, z = frontBandMeters, w = frontIntensity [0..1]
    float4 forwardHoriz;        // xyz = normalized horizontal camera forward, w = unused
};

struct SkyCloudHalfOut {
    float4 colorTrans [[color(0)]]; // rgb = premultiplied cloud radiance, a = transmittance
    float  sceneDist  [[color(1)]]; // linear scene distance used by this half-res ray
};

// Pass 3: Half-Resolution 3D Volumetric Cloud Raymarch ([nearSplitDist .. min(sceneDist, 4400 m)])
// Uses checkerboard min/max 2x2 depth selection so full-res bilateral upsampling preserves razor-sharp island & wing edges!
fragment SkyCloudHalfOut skyCloudRaymarchFragment(
    PostOut in [[stage_in]],
    depth2d<float> fullDepthTex [[texture(0)]],
    texture3d<float> cloudNoise3DTex [[texture(1)]],
    texture3d<float> deckTowerVolTex [[texture(2)]],
    texture3d<float> puffVolTex [[texture(3)]],
    texture3d<float> deckLightTex [[texture(4)]],
    texture3d<float> puffLightTex [[texture(5)]],
    constant SkyCloudVolumeParams& p [[buffer(0)]]
) {
    SkyCloudHalfOut out;
    float3 camPos = p.cameraPosAndTime.xyz;
    float t = p.cameraPosAndTime.w;
    float3 sunD = normalize(p.sunDirAndNearSplit.xyz);
    float nearSplit = p.sunDirAndNearSplit.w;
    float farZ = p.halfResAndFarZ.z;

    uint2 fullDim = uint2(max(1u, fullDepthTex.get_width()), max(1u, fullDepthTex.get_height()));
    uint2 halfPx = uint2(in.clipPos.xy);
    uint2 b00 = min(halfPx * 2u, fullDim - 1u);
    uint2 b10 = min(b00 + uint2(1u, 0u), fullDim - 1u);
    uint2 b01 = min(b00 + uint2(0u, 1u), fullDim - 1u);
    uint2 b11 = min(b00 + uint2(1u, 1u), fullDim - 1u);

    float z00 = fullDepthTex.read(b00);
    float z10 = fullDepthTex.read(b10);
    float z01 = fullDepthTex.read(b01);
    float z11 = fullDepthTex.read(b11);

    // Reversed-Z: larger depth = closer foreground, smaller depth = farther background.
    // Checkerboard min/max guarantees every 2x2 bilateral upsample window sees BOTH sides of any silhouette!
    float zClose = max(max(z00, z10), max(z01, z11));
    float zFar   = min(min(z00, z10), min(z01, z11));
    bool pickFar = (((halfPx.x + halfPx.y) & 1u) == 1u);
    float chosenZ = pickFar ? zFar : zClose;

    float3 farRel = reconstructCamRelFromDepth(in.uv, 0.0, p.invViewProjection);
    float3 rayDir = normalize(farRel);
    float pixelAngle = length(dfdy(rayDir));
    float sceneDist = farZ;
    if (chosenZ > 1e-6) {
        float3 sceneRel = reconstructCamRelFromDepth(in.uv, chosenZ, p.invViewProjection);
        sceneDist = min(farZ, length(sceneRel));
    }
    out.sceneDist = sceneDist;

    // Strictly foreground geometry (cyclist, airframe <= nearSplit) receives exact 0 far-cloud contribution!
    float maxDist = min(sceneDist, 4400.0);
    if (maxDist <= nearSplit + 0.25) {
        out.colorTrans = float4(0.0, 0.0, 0.0, 1.0);
        return out;
    }

    // Exact vertical cloud-volume slab intersection (Y in [-198, +460] m)
    const float slabMinY = -198.0;
    const float slabMaxY =  460.0;
    float tEnter = nearSplit;
    float tExit = maxDist;
    if (abs(rayDir.y) > 1e-4) {
        float invY = 1.0 / rayDir.y;
        float tA = (slabMinY - camPos.y) * invY;
        float tB = (slabMaxY - camPos.y) * invY;
        float tLo = min(tA, tB);
        float tHi = max(tA, tB);
        tEnter = max(tEnter, tLo);
        tExit  = min(tExit,  tHi);
    } else if (camPos.y < slabMinY || camPos.y > slabMaxY) {
        out.colorTrans = float4(0.0, 0.0, 0.0, 1.0);
        return out;
    }

    if (tExit <= tEnter + 0.25) {
        out.colorTrans = float4(0.0, 0.0, 0.0, 1.0);
        return out;
    }

    float cosTheta = dot(rayDir, sunD);
    float sunDot = max(0.0, cosTheta);
    float phaseFwd  = hgPhase(cosTheta, 0.70);
    float phaseBack = hgPhase(cosTheta, -0.26);
    float phasePrimary = clamp(0.78 + mix(phaseFwd, phaseBack, 0.36) * 1.15, 0.72, 1.58);
    float phaseMulti   = clamp(0.84 + mix(hgPhase(cosTheta, 0.35), phaseBack, 0.45) * 0.55, 0.80, 1.15);
    float sunGlowPow   = pow(sunDot, 1.8) * 0.42;
    float rimSunPow    = pow(sunDot, 2.8);

    float ignBase = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
    float ign = (p.halfResAndFarZ.w > 0.5)
        ? fract(ignBase + 0.61803399 * p.fullResAndFrame.z)
        : ignBase;

    float3 accumLight = float3(0.0);
    float transmittance = 1.0;
    float distWeightSum = 0.0;
    float avgDist = 0.0;

    float rungScale = clamp(p.fullResAndFrame.w, 0.5, 4.0);
    float s = tEnter + ign * min(skyCloudRung(tEnter, rungScale), tExit - tEnter);
    const float sigmaExt = 0.056;
    float camImmersion = p.cloudImmersion.x;
    float cloudEnergy = clamp(p.cloudImmersion.y + max(0.0, p.cloudImmersion.z) * 0.28 - max(0.0, -p.cloudImmersion.z) * 0.22, 0.0, 1.15);
    float wispOffset = p.cloudImmersion.w;
    float rayFwdScale = max(0.0, dot(rayDir.xz, p.forwardHoriz.xz));

    // Every ray samples the same distance ladder (plus its own jitter). Clear air may only skip whole rungs, never move them, and only
    // rungs the baked clearance proves empty. The image is therefore the same with or without skipping; jumping to arbitrary
    // distances instead makes neighbouring columns sample a tower at different depths and draws sliding vertical curtains.
    const int kMaxSamples = 320; // 18 m to 4400 m is 282 rungs at the finest scale, even if nothing is skipped
    for (int i = 0; i < kMaxSamples && s < tExit; i++) {
        float rung = skyCloudRung(s, rungScale);
        float dt = min(rung, tExit - s);
        float sampleDist = s + 0.5 * dt;
        float3 sampleP = camPos + rayDir * sampleDist;
        s += rung;

        SkyCloudLayers l = sampleSkyCloudLayers(sampleP, t, deckTowerVolTex, puffVolTex);
        bool allowWisps = (camImmersion < 0.55 && sampleDist < 440.0);
        float cullMargin = allowWisps ? kSkyCloudWispCullMargin : kSkyCloudCullMargin;
        if (max(l.deck.y, l.puff.y) < cullMargin) {
            float clearUntil = sampleDist + min(l.deck.w, l.puff.w);
            float next = skyCloudRung(s, rungScale);
            while (s + 0.5 * next < clearUntil && s < tExit) {
                s += next;
                next = skyCloudRung(s, rungScale);
            }
            continue;
        }

        float footprint = max(sampleDist * pixelAngle, 0.35 * dt);
        float sculpted, billow;
        float dens = skyCloudDensity(l, footprint, cullMargin, cloudNoise3DTex, sculpted, billow);
        bool puffWins = (l.puff.y > l.deck.y);
        if (allowWisps) {
            dens = feathersSkyCloudEdge(dens, sculpted, puffWins ? l.puffPos : l.deckPos, sampleDist, wispOffset, cloudEnergy, cloudNoise3DTex);
        }
        if (dens <= 0.004) { continue; }

        SkyCloudMacroResult m;
        m.density = dens;
        m.margin = max(l.deck.y, l.puff.y);
        m.hNorm = mix(l.deck.z, l.puff.z, smoothstep(-0.12, 0.12, l.puff.y - l.deck.y));
        m.updraftMS = 0.0;

        float stepTau = dens * dt * sigmaExt;
        float stepTrans = exp(-stepTau);
        float contribW = transmittance * (1.0 - stepTrans);
        float sunTau = skyCloudShadingSunTau(l, billow, sampleP, t, sunD, footprint, sampleDist, cloudNoise3DTex, deckTowerVolTex, puffVolTex, deckLightTex, puffLightTex);
        float sampleWeather = evalSkySpatialWeather(cloudEnergy, p.weatherFront, sampleDist * rayFwdScale);
        float3 stepRad = evalSkyCloudShading(
            m, dens, skyCloudCreviceAO(billow, m.hNorm), billow, stepTau, sampleDist, camImmersion,
            sunTau,
            sunDot, phasePrimary, phaseMulti, sunGlowPow, rimSunPow,
            sampleWeather
        );
        accumLight += contribW * stepRad;
        avgDist += sampleDist * contribW;
        distWeightSum += contribW;
        transmittance *= stepTrans;
        if (transmittance < 0.025) {
            transmittance = 0.0;
            break;
        }
    }

    float cloudAlpha = 1.0 - transmittance;
    if (cloudAlpha <= 1e-4 || distWeightSum <= 1e-6) {
        out.colorTrans = float4(0.0, 0.0, 0.0, 1.0);
        return out;
    }

    float effDist = avgDist / distWeightSum;
    float3 cloudUnpremult = accumLight / cloudAlpha;
    // Aerial perspective softens distant cloud walls smoothly into daylight azure haze & horizon sky
    float3 fogPos = camPos + rayDir * min(effDist, 4100.0);
    float fogWeather = evalSkySpatialWeather(cloudEnergy, p.weatherFront, min(effDist, 4100.0) * rayFwdScale);
    float3 foggedCloud = skyIslandsAtmosphericFog(cloudUnpremult, min(effDist, 4100.0), fogPos, camPos, sunD, fogWeather);
    float farHorizonFade = 1.0 - smoothstep(3200.0, 4350.0, effDist);
    float finalAlpha = clamp(cloudAlpha * farHorizonFade, 0.0, 1.0);
    float3 finalPremult = sanitizeHDR(foggedCloud * finalAlpha, 32.0);
    out.colorTrans = float4(finalPremult, 1.0 - finalAlpha);
    return out;
}

// Pass 4A: Full-Resolution Depth-Aware Bilateral Upsample & HDR Composite of Far Volumetric Clouds
// Preserves exact MSAA rider TAA alpha coverage and eliminates both foreground and background depth halos!
fragment float4 skyCloudCompositeFragment(
    PostOut in [[stage_in]],
    texture2d<float> sceneHDR [[texture(0)]],
    depth2d<float> fullDepthTex [[texture(1)]],
    texture2d<float> halfCloudColorTex [[texture(2)]],
    texture2d<float> halfCloudDepthTex [[texture(3)]],
    constant SkyCloudVolumeParams& p [[buffer(0)]]
) {
    uint2 fullDim = uint2(max(1u, fullDepthTex.get_width()), max(1u, fullDepthTex.get_height()));
    uint2 fullPx = min(uint2(in.clipPos.xy), fullDim - 1u);
    float4 scene = sceneHDR.read(fullPx);
    float dFull = fullDepthTex.read(fullPx);

    float farZ = p.halfResAndFarZ.z;
    float nearSplit = p.sunDirAndNearSplit.w;
    float fullDist = farZ;
    if (dFull > 1e-6) {
        float3 P = reconstructCamRelFromDepth(in.uv, dFull, p.invViewProjection);
        fullDist = min(farZ, length(P));
    }

    // Strict foreground exclusion for opaque aircraft interior (`scene.a <= 0.005`) and close non-aircraft geometry (`scene.a >= 0.995`).
    // For mixed 4x MSAA aircraft silhouette pixels (`0.005 < scene.a < 0.995`), `scene.a` encodes the exact background
    // sample coverage fraction; composite the adjacent background cloud onto that fraction so thin struts, wires & wings
    // exhibit ZERO clear-sky blue fringe against bright white clouds!
    if (fullDist <= nearSplit) {
        float bgCov = scene.a;
        if (bgCov <= 0.005 || bgCov >= 0.995) {
            return float4(sanitizeHDR(scene.rgb, 32.0), scene.a);
        }
        int2 halfDim = int2(max(1u, halfCloudColorTex.get_width()), max(1u, halfCloudColorTex.get_height()));
        int2 hCenter = clamp(int2(floor(in.uv * float2(halfDim))), int2(0), halfDim - 1);
        float4 bgCloudSum = float4(0.0);
        float bgWSum = 0.0;
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                uint2 tp = uint2(clamp(hCenter + int2(dx, dy), int2(0), halfDim - 1));
                float td = halfCloudDepthTex.read(tp).r;
                if (td > nearSplit + 0.25) {
                    float w = (dx == 0 && dy == 0) ? 2.0 : ((dx == 0 || dy == 0) ? 1.5 : 1.0);
                    bgCloudSum += halfCloudColorTex.read(tp) * w;
                    bgWSum += w;
                }
            }
        }
        if (bgWSum > 1e-4) {
            float4 bgCloud = bgCloudSum / bgWSum;
            float bgT = clamp(bgCloud.a, 0.0, 1.0);
            // Estimate uncovered background HDR color from neighboring full-res background pixels so we subtract
            // only the background's `(1 - bgT)` contribution without attenuating the foreground aircraft color!
            // Exact identity: `(1 - bgCov)*F + bgCov*(B*bgT + C) == scene - bgCov*(1 - bgT)*B + bgCov*C`.
            float3 bgEstSum = float3(0.0);
            float bgEstW = 0.0;
            int2 fullDimI = int2(fullDim);
            int2 fCenter = int2(fullPx);
            for (int dy = -1; dy <= 1; dy++) {
                for (int dx = -1; dx <= 1; dx++) {
                    if (dx == 0 && dy == 0) { continue; }
                    uint2 np = uint2(clamp(fCenter + int2(dx, dy), int2(0), fullDimI - 1));
                    float4 nScene = sceneHDR.read(np);
                    if (nScene.a >= 0.995) {
                        float nDepth = fullDepthTex.read(np);
                        float nDist = farZ;
                        if (nDepth > 1e-6) {
                            float2 nUV = (float2(np) + 0.5) / float2(fullDim);
                            nDist = min(farZ, length(reconstructCamRelFromDepth(nUV, nDepth, p.invViewProjection)));
                        }
                        if (nDist > nearSplit) {
                            float w = (dx == 0 || dy == 0) ? 1.5 : 1.0;
                            bgEstSum += nScene.rgb * w;
                            bgEstW += w;
                        }
                    }
                }
            }
            if (bgEstW <= 1e-4) {
                // Fallback cardinal distance-2 taps for 2-pixel-wide struts/wires
                const int2 kOffsets[4] = { int2(-2, 0), int2(2, 0), int2(0, -2), int2(0, 2) };
                for (int k = 0; k < 4; k++) {
                    uint2 np = uint2(clamp(fCenter + kOffsets[k], int2(0), fullDimI - 1));
                    float4 nScene = sceneHDR.read(np);
                    if (nScene.a >= 0.995) {
                        float nDepth = fullDepthTex.read(np);
                        float nDist = farZ;
                        if (nDepth > 1e-6) {
                            float2 nUV = (float2(np) + 0.5) / float2(fullDim);
                            nDist = min(farZ, length(reconstructCamRelFromDepth(nUV, nDepth, p.invViewProjection)));
                        }
                        if (nDist > nearSplit) {
                            bgEstSum += nScene.rgb;
                            bgEstW += 1.0;
                        }
                    }
                }
            }
            float3 outRGB;
            if (bgEstW > 1e-4) {
                float3 bgEst = bgEstSum / bgEstW;
                float3 bgSub = min(scene.rgb, bgCov * bgEst);
                outRGB = scene.rgb - bgSub * (1.0 - bgT) + bgCloud.rgb * bgCov;
            } else {
                outRGB = scene.rgb * mix(1.0, bgT, bgCov) + bgCloud.rgb * bgCov;
            }
            return float4(sanitizeHDR(outRGB, 32.0), scene.a);
        }
        return float4(sanitizeHDR(scene.rgb, 32.0), scene.a);
    }

    int2 halfDim = int2(max(1u, halfCloudColorTex.get_width()), max(1u, halfCloudColorTex.get_height()));
    float2 halfCoord = in.uv * float2(halfDim) - 0.5;
    int2 hBase = int2(floor(halfCoord));
    float2 hFrac = clamp(halfCoord - float2(hBase), float2(0.0), float2(1.0));

    bool isSky = (fullDist >= farZ - 50.0);
    float sigma = max(3.5, fullDist * 0.075);
    float invSigma = 1.0 / sigma;

    float4 cloudSum = float4(0.0);
    float wSum = 0.0;
    for (int oy = 0; oy <= 1; oy++) {
        for (int ox = 0; ox <= 1; ox++) {
            uint2 tapPx = uint2(clamp(hBase + int2(ox, oy), int2(0), halfDim - 1));
            float4 tapCol = halfCloudColorTex.read(tapPx);
            float tapDist = halfCloudDepthTex.read(tapPx).r;
            float bilW = (ox == 0 ? (1.0 - hFrac.x) : hFrac.x) * (oy == 0 ? (1.0 - hFrac.y) : hFrac.y);
            float dW;
            if (isSky) {
                dW = (tapDist >= farZ - 160.0) ? 1.0 : exp(-(farZ - tapDist) * 0.025) * 0.001;
            } else {
                dW = exp(-abs(tapDist - fullDist) * invSigma);
            }
            float w = bilW * dW;
            cloudSum += tapCol * w;
            wSum += w;
        }
    }

    float4 cloudVal;
    if (wSum > 1e-4) {
        cloudVal = cloudSum / wSum;
    } else {
        // Ultra-thin silhouette fallback (e.g. 1-pixel tree twig): pick closest-depth half-res tap in 3x3!
        int2 hCenter = clamp(int2(floor(in.uv * float2(halfDim))), int2(0), halfDim - 1);
        float bestDiff = 1e9;
        float bestDist = farZ;
        float4 bestCol = float4(0.0, 0.0, 0.0, 1.0);
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                uint2 tp = uint2(clamp(hCenter + int2(dx, dy), int2(0), halfDim - 1));
                float td = halfCloudDepthTex.read(tp).r;
                float diff = abs(td - fullDist);
                if (diff < bestDiff) {
                    bestDiff = diff;
                    bestDist = td;
                    bestCol = halfCloudColorTex.read(tp);
                }
            }
        }
        // Never bleed background clouds onto a closer foreground silhouette!
        if (!isSky && bestDist > fullDist + max(24.0, fullDist * 0.25)) {
            cloudVal = float4(0.0, 0.0, 0.0, 1.0);
        } else {
            cloudVal = bestCol;
        }
    }

    float cloudT = clamp(cloudVal.a, 0.0, 1.0);
    float3 outRGB = scene.rgb * cloudT + cloudVal.rgb;
    return float4(sanitizeHDR(outRGB, 32.0), scene.a);
}

// Pass 4C: Full-Resolution Near-Camera Volumetric Cloud & Whiteout Overlay ([0.4 m .. min(fullDist, nearSplitDist)])
// Hardware-blended in-place (`dstRGB = srcRGB + dstRGB * srcAlpha`, `dstA = dstA`) after translucent wings & effects!
// Seamlessly veils the aircraft, wings, and scene in luminous 3D whiteout with ZERO half-res wing/cyclist halos.
fragment float4 skyCloudNearOverlayFragment(
    PostOut in [[stage_in]],
    depth2d<float> fullDepthTex [[texture(0)]],
    texture3d<float> cloudNoise3DTex [[texture(1)]],
    texture3d<float> deckTowerVolTex [[texture(2)]],
    texture3d<float> puffVolTex [[texture(3)]],
    texture3d<float> deckLightTex [[texture(4)]],
    texture3d<float> puffLightTex [[texture(5)]],
    constant SkyCloudVolumeParams& p [[buffer(0)]]
) {
    uint2 fullDim = uint2(max(1u, fullDepthTex.get_width()), max(1u, fullDepthTex.get_height()));
    uint2 fullPx = min(uint2(in.clipPos.xy), fullDim - 1u);
    float dFull = fullDepthTex.read(fullPx);

    float3 camPos = p.cameraPosAndTime.xyz;
    float t = p.cameraPosAndTime.w;
    float3 sunD = normalize(p.sunDirAndNearSplit.xyz);
    float nearSplit = p.sunDirAndNearSplit.w;
    float farZ = p.halfResAndFarZ.z;

    float3 farRel = reconstructCamRelFromDepth(in.uv, 0.0, p.invViewProjection);
    float3 rayDir = normalize(farRel);
    float fullDist = farZ;
    if (dFull > 1e-6) {
        float3 P = reconstructCamRelFromDepth(in.uv, dFull, p.invViewProjection);
        fullDist = min(farZ, length(P));
    }

    float tStart = 0.40;
    float tEnd = min(fullDist, nearSplit);
    if (tEnd <= tStart + 0.05) {
        return float4(0.0, 0.0, 0.0, 1.0);
    }

    float camImmersion = p.cloudImmersion.x;
    float cloudEnergy = clamp(p.cloudImmersion.y + max(0.0, p.cloudImmersion.z) * 0.28 - max(0.0, -p.cloudImmersion.z) * 0.22, 0.0, 1.15);
    float nearWeather = evalSkySpatialWeather(cloudEnergy, p.weatherFront, 8.0);

    float cosTheta = dot(rayDir, sunD);
    float sunDot = max(0.0, cosTheta);
    float phaseFwd  = hgPhase(cosTheta, 0.70);
    float phaseBack = hgPhase(cosTheta, -0.26);
    float phasePrimary = clamp(0.78 + mix(phaseFwd, phaseBack, 0.36) * 1.15, 0.72, 1.58);
    float phaseMulti   = clamp(0.84 + mix(hgPhase(cosTheta, 0.35), phaseBack, 0.45) * 0.55, 0.80, 1.15);
    float sunGlowPow   = pow(sunDot, 1.8) * 0.42;
    float rimSunPow    = pow(sunDot, 2.8);

    float ignBase = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
    float ign = (p.halfResAndFarZ.w > 0.5)
        ? fract(ignBase + 0.61803399 * p.fullResAndFrame.z)
        : ignBase;

    const int NEAR_STEPS = 8;
    float span = tEnd - tStart;
    float dt = span / float(NEAR_STEPS);
    float s = tStart + ign * dt;
    const float sigmaExt = 0.044;

    float3 accumLight = float3(0.0);
    float transmittance = 1.0;
    float sunTau = -1.0; // sunlight barely varies across this short wedge: evaluated once, at the first cloudy sample

    for (int i = 0; i < NEAR_STEPS; i++) {
        float3 sampleP = camPos + rayDir * s;
        SkyCloudLayers l = sampleSkyCloudLayers(sampleP, t, deckTowerVolTex, puffVolTex);
        float sculpted, billow;
        float dens = skyCloudDensity(l, 1.2, kSkyCloudCullMargin, cloudNoise3DTex, sculpted, billow);
        if (dens > 0.004) {
            if (sunTau < 0.0) {
                sunTau = skyCloudShadingSunTau(l, billow, sampleP, t, sunD, 1.2, s, cloudNoise3DTex, deckTowerVolTex, puffVolTex, deckLightTex, puffLightTex);
            }
            SkyCloudMacroResult m;
            m.density = dens;
            m.margin = max(l.deck.y, l.puff.y);
            m.hNorm = mix(l.deck.z, l.puff.z, smoothstep(-0.12, 0.12, l.puff.y - l.deck.y));
            m.updraftMS = 0.0;
            float stepTau = dens * dt * sigmaExt;
            float3 stepRad = evalSkyCloudShading(
                m, dens, skyCloudCreviceAO(billow, m.hNorm), billow, stepTau, s, camImmersion,
                sunTau,
                sunDot, phasePrimary, phaseMulti, sunGlowPow, rimSunPow,
                nearWeather
            );
            float stepTrans = exp(-stepTau);
            accumLight += transmittance * stepRad * (1.0 - stepTrans);
            transmittance *= stepTrans;
            if (transmittance < 0.03) {
                transmittance = 0.0;
                break;
            }
        }
        s += dt;
    }

    return float4(sanitizeHDR(accumLight, 32.0), clamp(transmittance, 0.0, 1.0));
}
