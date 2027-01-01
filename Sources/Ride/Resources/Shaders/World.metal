fragment SceneFragOut worldFragment(
    WorldOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    const device float4* waterObstacles [[buffer(1)]],
    constant uint4& waterObsRange [[buffer(2)]],
    const device float4* dynamicWaders [[buffer(3)]],
    depth2d_array<float> shadowMap [[texture(0)]],
    texture2d_array<float> worldAlbedoArray [[texture(1)]],
    texture2d_array<float> worldNormalArray [[texture(2)]],
    texture2d_array<float> worldArmArray [[texture(3)]],
    texture2d<float> customJerseyTex [[texture(7)]],
    texture3d<float> skyCloudDeckLightTex [[texture(8)]],
    texture3d<float> skyCloudPuffLightTex [[texture(9)]]
) {
    int style = int(round(u.forwardDir.w));
    int matID = int(round(in.extra.x));
    // Let the shared sky pass draw pixels beyond the Euclidean dissolve edge.
    // The far plane alone clips only forward depth and leaves giant side wedges.
    if (style == 2 && in.viewDist >= 1110.0) { discard_fragment(); }
    float relH = in.extra.y;
    float emissive = in.extra.w;
    float t = u.cameraPos.w;
    float3 n = normalize(in.worldNormal);
    float3 sunD = normalize(u.sunDir.xyz);
    float3 activeZoneCol = u.zoneColor.rgb;
    float3 localZoneCol = in.color.rgb;
    float distAlongRoad = in.uv.y;
    float roadU = in.uv.x;
    // Uniform derivatives also filter the tiny edge incursions in the distance.
    float3 dPdxW = dfdx(in.worldPos);
    float3 dPdyW = dfdy(in.worldPos);
    float2 dUVdxW = dfdx(in.uv);
    float2 dUVdyW = dfdy(in.uv);
    if (style == 2 && matID == 1 && abs(roadU) < 2.0) {
        float2 edgeWP = in.worldPos.xz;
        float3 edgeDP = abs(dPdxW) + abs(dPdyW);
        float footprint = max(edgeDP.x, edgeDP.z);
        float mediumFade = 1.0 - smoothstep(0.05, 0.18, footprint);
        float edgeNoise = (vnoise2(edgeWP * 0.75) - 0.5) * 0.52
                        + (vnoise2(edgeWP * 3.7) - 0.5) * 0.18 * mediumFade;
        float edge = 1.5 + edgeNoise;
        // Centimetre-scale gravel flecks and grass incursions break the cutout
        // silhouette only along its margin; no broad blurry transition strip.
        if (abs(abs(roadU) - edge) < 0.14) {
            float fineFade = 1.0 - smoothstep(0.012, 0.065, footprint);
            if (fineFade > 0.0) {
                edge += (vnoise2(edgeWP * 18.0) - 0.5) * 0.18 * fineFade;
                float microFade = 1.0 - smoothstep(0.005, 0.020, footprint);
                if (microFade > 0.0) {
                    edge += (vnoise2(edgeWP * 65.0) - 0.5) * 0.08 * microFade;
                }
            }
        }
        // Dirt and meadow share every vertex; noise changes only the material.
        if (abs(roadU) < edge) {
            matID = 0;
            roadU /= 1.5;
        }
    }

    float3 col = float3(0.5);

    // ===========================================================
    // STYLE 0 & 2: FOREST VALLEY / RIVER VALLEY (Physical Linear HDR Woodland & Meadows)
    // ===========================================================
    if (style == 0 || style == 2) {
        float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
        float3 sunLight = float3(3.25, 2.92, 2.24);
        float3 skyAmb = evalDiffuseIBL(n, false);
        float shadow = sampleShadow(in.worldPos, n, sunD, in.viewDist, u, shadowMap, (matID == 0) ? 0.022 : ((matID == 5) ? 0.038 : 0.060));

        // Physically coupled cloud shadows projected from the 3D cumulus sky slab along sunDir
        float dapple = evalWorldCloudShadow(in.worldPos, sunD, t, false);
        float sunVis = dapple * shadow;

        if (matID == 0) {
            // Well-packed crushed-stone & dirt gravel road with compacted tire tracks and grassy verge
            float2 wp = in.worldPos.xz;
            float macroTone = fbm2(wp * 0.12);
            float medGravel = fbm2(wp * 1.45);
            float finePebble = vnoise2(wp * 11.5);
            float microGrit = vnoise2(wp * 28.0);

            // Subtle organic wobble along the dual rolled tire tracks
            float trackWobble = (fbm2(float2(distAlongRoad * 0.045, 1.7)) - 0.5) * 0.07;
            float uAbs = abs(roadU + trackWobble);

            // Two firmly rolled, smoother compacted wheel tracks around |u| ~ 0.40
            float trackMask = exp(-pow((uAbs - 0.40) * 4.4, 2.0));
            // Slightly looser, coarser crushed gravel along center crown and outer shoulders
            float centerCrown = exp(-pow(uAbs * 5.2, 2.0));
            float outerLoose = smoothstep(0.66, 0.98, uAbs);
            float looseness = clamp(centerCrown * 0.72 + outerLoose * 0.95, 0.0, 1.0);

            // Warm sunlit compacted limestone / decomposed-granite gravel palette
            float3 packedDirt   = float3(0.45, 0.41, 0.34);
            float3 warmGravel   = float3(0.57, 0.53, 0.45);
            float3 lightStone   = float3(0.68, 0.65, 0.58);
            float3 darkPebble   = float3(0.32, 0.30, 0.26);

            float3 baseGravel = mix(warmGravel, packedDirt, trackMask * 0.68);
            baseGravel = mix(baseGravel, warmGravel * 1.07, looseness * 0.45);
            baseGravel += (macroTone - 0.5) * 0.09;

            // Aggregate crushed-stone speckles (stronger in looser center crown & shoulders, finer in packed tracks)
            float grainAmp = mix(0.11, 0.22, looseness);
            float pebbleSpec = (finePebble - 0.5) * 0.65 + (microGrit - 0.5) * 0.35;
            baseGravel += pebbleSpec * grainAmp;
            // Distinct individual crushed-stone flecks up close
            float lightFleck = smoothstep(0.76, 0.90, finePebble) * (0.28 + 0.42 * looseness);
            float darkFleck  = smoothstep(0.78, 0.92, 1.0 - microGrit) * (0.22 + 0.35 * looseness);
            baseGravel = mix(baseGravel, lightStone, lightFleck * 0.55);
            baseGravel = mix(baseGravel, darkPebble, darkFleck * 0.45);

            // Subtle fine longitudinal tire-rolled ruts inside compacted tracks
            float rollStriation = (vnoise2(float2(roadU * 26.0, distAlongRoad * 0.45)) - 0.5) * 0.055 * trackMask;
            baseGravel -= rollStriation;

            // Forest retains its turf shoulder; River dirt directly meets meadow.
            float bankT = 0.0;
            float3 roadAlbedo = baseGravel;
            if (style != 2) {
                float vergeJitter = (fbm2(wp * 0.75) - 0.5) * 0.16;
                float uEdge = abs(roadU) + vergeJitter;
                float3 earthBank = float3(0.35, 0.31, 0.23) + (medGravel - 0.5) * 0.08;
                float3 vergeGrass = mix(float3(0.19, 0.39, 0.13), float3(0.29, 0.46, 0.15), macroTone);
                bankT = smoothstep(0.88, 1.12, uEdge);
                float grassT = smoothstep(0.95, 1.22, uEdge) * (0.68 + 0.32 * medGravel);
                float3 shoulderCol = mix(earthBank, vergeGrass, grassT);
                roadAlbedo = mix(baseGravel, shoulderCol, bankT);
            }

            // Subtle gravel surface micro-bump normal so sunlight models the aggregate & track contour
            float bEps = 0.09;
            float2 gravelGradient = float2(0.0);
            // River uses the photographic normal map below; avoid duplicating
            // its aggregate relief with three procedural multi-octave samples.
            if (style != 2) {
                float gC = vnoise2(wp * 11.5) * 0.55 + medGravel * 0.45;
                float gX = vnoise2((wp + float2(bEps, 0.0)) * 11.5) * 0.55 + fbm2((wp + float2(bEps, 0.0)) * 1.45) * 0.45;
                float gZ = vnoise2((wp + float2(0.0, bEps)) * 11.5) * 0.55 + fbm2((wp + float2(0.0, bEps)) * 1.45) * 0.45;
                gravelGradient = float2(gC - gX, gC - gZ);
            }
            // Photographic 1K mipmapped crushed-gravel PBR detail (dual-octave anti-tiled)
            float gravelScale = 0.52;
            WorldPBRSample pbrGravel = sampleWorldPBRNoTile(
                worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_GRAVEL,
                wp * gravelScale, dPdxW.xz * gravelScale, dPdyW.xz * gravelScale, style == 2 ? 0.0 : macroTone
            );
            float gravelTexW = (1.0 - bankT * 0.85);
            float bumpStrength = mix(0.24, 0.52, looseness) * (1.0 - bankT * 0.5);
            float3 gravelN = normalize(n + float3(gravelGradient.x * bumpStrength, 0.0, gravelGradient.y * bumpStrength));
            gravelN = perturbHorizontalNormal(gravelN, pbrGravel.normalTS, mix(0.46, 0.82, looseness) * gravelTexW);
            // Gentle dappled sunlight + soft roadside shadows + real directional tree/rider shadows
            float treeEdgeShade = smoothstep(0.55, 1.02, abs(roadU)) * (0.14 * fbm2(wp * 0.18));
            float ndl = max(0.0, dot(gravelN, sunD)) * sunVis * (1.0 - treeEdgeShade);
            float3 halfVec = normalize(sunD + viewDir);
            float pbrRough = clamp(pbrGravel.roughness, 0.45, 0.96);
            float spec = pow(max(0.0, dot(gravelN, halfVec)), mix(28.0, 12.0, pbrRough))
                       * (0.018 + 0.032 * trackMask + (1.0 - pbrRough) * 0.025) * (1.0 - bankT) * shadow;
            float contactAO = bikeContactAO(roadU, style == 2 ? 1.5 : 4.6, distAlongRoad, u.rideParams.x, u.wildlifeParams.z, u.wildlifeParams.w);
            float3 roadLin = srgbToLinear(roadAlbedo);
            // Preserve dual compacted tire tracks & warm sunlit tone while blending crisp real gravel aggregate
            float3 gravelTint = mix(float3(0.92, 0.88, 0.80), float3(1.12, 1.08, 0.98), looseness) * mix(1.0, 0.78, trackMask * 0.65);
            roadLin = mix(roadLin, pbrGravel.albedo * gravelTint, 0.62 * gravelTexW);
            float gravelAO = mix(1.0, pbrGravel.ao, 0.48 * gravelTexW);
            float3 roadIBL = evalDiffuseIBL(gravelN, false);
            col = (roadLin * (roadIBL + sunLight * ndl) * gravelAO + sunLight * spec) * contactAO;
        } else if (matID == 1) {
            // Hydrology-first geomorphological terrain: river cobble bars, floodplain meadows,
            // mossy tributary gullies, stratified eroded granite cliffs, & alpine snow couloirs!
            float2 wp = in.worldPos.xz;
            float wetness  = clamp(in.color.r, 0.0, 1.0);
            float gully    = clamp(in.color.g, 0.0, 1.0);
            float sediment = clamp(in.color.b, 0.0, 1.0);
            float ridge    = clamp(in.color.a, 0.0, 1.0);

            float macroPatch = fbm2(wp * 0.028);
            float fineBlade  = fbm2(wp * 2.4);
            // Use derivatives from uniform control flow: dirt and turf can
            // occupy different lanes of one quad at their irregular boundary.
            float3 absDP = abs(dPdxW) + abs(dPdyW);
            float fwWP       = max(0.001, max(absDP.x, absDP.z));
            float fw3        = max(0.002, length(absDP));

            // Multi-scale terrain normal relief: angular fractured granite crags & tilted strata on distant peaks + near-field turf
            float rockHint = clamp(max(smoothstep(0.84, 0.48, n.y), smoothstep(14.0, 34.0, relH) * (0.45 + 0.55 * ridge)), 0.0, 1.0) * (1.0 - wetness * 0.65);
            float rockCrevice = 0.5;
            float rockCrack = 0.90;
            float rockBlockTone = 0.5;
            float strataBench = 0.0;
            float3 bumpN = evalTerrainRelief(in.worldPos, n, in.viewDist, rockHint, macroPatch, fw3, rockCrevice, rockCrack, rockBlockTone, strataBench);

            // 1. Rich tufted meadow & alluvial floodplain ground cover (tussocks, thatch, dry fescue & hillside heath!)
            float distFromRoad = abs(roadU);
            float3 turfN = bumpN;
            float turfAO = 1.0;
            float3 meadow = evalMeadowTurfDetail(wp, bumpN, relH, wetness, gully, sediment, macroPatch, distFromRoad, fwWP, false, turfN, turfAO);

            // Subtle wildflower speckles in gentle valley meadows away from river water
            if (style != 2 && distFromRoad < 32.0 && relH < 10.0 && wetness < 0.25 && n.y > 0.86) {
                float flw = hash12(floor(wp * 2.2));
                if (flw > 0.966) {
                    float3 petal = (flw > 0.986) ? float3(0.96, 0.84, 0.26) : float3(0.95, 0.95, 0.90);
                    meadow = mix(meadow, petal, 0.52 * smoothstep(32.0, 8.0, distFromRoad));
                }
            }

            // Soft gravelly earth transition right at road shoulder seam (5.4..6.9m)
            float vergeSoil = style == 2 ? 0.0 : 1.0 - smoothstep(5.4, 6.9, distFromRoad);
            float3 soilCol = float3(0.34, 0.32, 0.24) * (0.86 + 0.28 * fineBlade);
            float3 albedo = mix(meadow, soilCol, vergeSoil * 0.42);

            // 2. Organic river cobble bars, mossy wet banks & multicolored river stones (zero straight concrete curb!)
            float bankBreakup = (fbm2(wp * 0.28 + float2(4.7, -3.1)) - 0.5) * 0.42 + (fbm2(wp * 0.95) - 0.5) * 0.18;
            float cobbleMask = smoothstep(0.24, 0.72, wetness + bankBreakup * (1.0 - smoothstep(0.68, 0.96, wetness)));
            // Dry meadow cannot use bank cobbles or high-elevation scree.
            // Avoid evaluating that expensive detail beneath the flush trail.
            bool needsCobble = style != 2 || cobbleMask > 0.0 || (relH > 17.5 && sediment > 0.0);
            float3 dryCobble = float3(0.0);
            if (needsCobble) { dryCobble = evalRiverCobbleBed(wp, fwWP, false); }
            float wetFactor = smoothstep(0.32, 0.84, wetness + bankBreakup * 0.18);
            float3 wetCobble = dryCobble * float3(0.62, 0.64, 0.60);
            float3 bankStone = mix(dryCobble, wetCobble, wetFactor);
            // Damp emerald river moss clinging naturally along the upper cobble-to-turf seam
            float bankMoss = smoothstep(0.16, 0.52, wetness) * (1.0 - smoothstep(0.58, 0.86, wetness)) * smoothstep(0.38, 0.70, fbm2(wp * 0.55));
            bankStone = mix(bankStone, float3(0.14, 0.32, 0.12), bankMoss * 0.60);
            albedo = mix(albedo, bankStone, cobbleMask * 0.90);

            // 3. Mid-to-high forested slopes: deep mottled conifer-forest canopy floor
            float forestFloorMix = smoothstep(7.0, 26.0, relH) * (1.0 - cobbleMask);
            float canopyMottle = fbm2(wp * 0.13);
            float3 distantForest = mix(float3(0.08, 0.22, 0.11), float3(0.16, 0.34, 0.15), canopyMottle);
            // Shaded tributary ravines read darker and more deeply carved
            distantForest *= (1.0 - gully * 0.24);
            albedo = mix(albedo, distantForest, forestFloorMix * 0.82);

            // 4 & 5. Angular fractured mountain granite/shale + crisp physically driven alpine snowfields & couloirs!
            float rockMask = 0.0;
            float snowMask = 0.0;
            float3 snowN = n;
            float rockAO = 1.0;
            float snowLipShadow = 1.0;
            evalAlpineRockAndSnow(
                in.worldPos, n, bumpN, sunD, relH, gully, sediment, ridge, cobbleMask,
                macroPatch, rockCrevice, rockCrack, rockBlockTone, strataBench, fw3, false, dryCobble,
                albedo, rockMask, snowMask, snowN, rockAO, snowLipShadow
            );

            float grassSurface = clamp((1.0 - rockMask) * (1.0 - cobbleMask) * (1.0 - snowMask), 0.0, 1.0);
            float3 groundN = normalize(mix(bumpN, turfN, grassSurface));
            float3 shadeN  = normalize(mix(groundN, snowN, snowMask));
            float3 albedoLin = srgbToLinear(albedo);
            float pbrTerrainAO = 1.0;
            float snowRoughMod = 1.0;

            // Photographic 1K PBR micro-surface detail (extended out to 280m so midground hillsides stay richly textured!)
            float grassPBRW = grassSurface * (1.0 - smoothstep(115.0, 280.0, in.viewDist));
            if (grassPBRW > 0.01) {
                float gScale = mix(0.30, 0.14, smoothstep(45.0, 150.0, in.viewDist));
                WorldPBRSample pbrGrass = sampleWorldPBRNoTile(
                    worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_GRASS,
                    wp * gScale, dPdxW.xz * gScale, dPdyW.xz * gScale, macroPatch, in.viewDist < 65.0
                );
                float gLuma = dot(pbrGrass.albedo, float3(0.2126, 0.7152, 0.0722));
                float gDetail = clamp(gLuma / 0.145, 0.56, 1.48);
                float3 grassBlended = mix(albedoLin * gDetail, pbrGrass.albedo * float3(0.84, 1.08, 0.72), 0.32);
                albedoLin = mix(albedoLin, grassBlended, grassPBRW * 0.72);
                shadeN = perturbHorizontalNormal(shadeN, pbrGrass.normalTS, 0.62 * grassPBRW);
                pbrTerrainAO *= mix(1.0, pbrGrass.ao, 0.42 * grassPBRW);
            }
            float rockPBRW = rockMask * (1.0 - smoothstep(220.0, 480.0, in.viewDist));
            if (rockPBRW > 0.01) {
                TriplanarPBRSample pbrRock = sampleWorldPBRTriplanar(
                    worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_ROCK,
                    in.worldPos, dPdxW, dPdyW, n, 0.11
                );
                float rLuma = dot(pbrRock.albedo, float3(0.2126, 0.7152, 0.0722));
                float rDetail = clamp(rLuma / 0.155, 0.50, 1.62);
                float3 coolRock = mix(float3(rLuma) * float3(0.92, 0.94, 0.98), pbrRock.albedo, 0.52);
                float3 rockBlended = mix(albedoLin * rDetail, coolRock * 0.95, 0.42);
                albedoLin = mix(albedoLin, rockBlended, rockPBRW * 0.78);
                shadeN = normalize(shadeN + pbrRock.worldNormalDelta * (0.72 * rockPBRW));
                pbrTerrainAO *= mix(1.0, pbrRock.ao, 0.52 * rockPBRW);
            }
            float snowPBRW = snowMask * (1.0 - smoothstep(85.0, 240.0, in.viewDist));
            if (snowPBRW > 0.01) {
                float sScale = 0.16;
                WorldPBRSample pbrSnow = sampleWorldPBRNoTile(
                    worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_SNOW,
                    wp * sScale, dPdxW.xz * sScale, dPdyW.xz * sScale, macroPatch, false
                );
                float sLuma = dot(pbrSnow.albedo, float3(0.2126, 0.7152, 0.0722));
                albedoLin *= mix(1.0, clamp(sLuma / 0.46, 0.88, 1.08), 0.50 * snowPBRW);
                shadeN = perturbHorizontalNormal(shadeN, pbrSnow.normalTS, 0.52 * snowPBRW);
                snowRoughMod = clamp(1.22 - pbrSnow.roughness * 0.55, 0.65, 1.25);
            }

            float rawNdl = max(0.0, dot(shadeN, sunD));
            float snowNdl = clamp((dot(shadeN, sunD) + 0.10) / 1.10, 0.0, 1.0);
            float ndl = mix(rawNdl, snowNdl, snowMask) * sunVis;
            // Deep ambient occlusion inside carved drainage ravines, rock fissures, snow-lip undercuts & tussock hollows
            float valleyAO = (1.0 - gully * 0.18) * rockAO * snowLipShadow * mix(1.0, turfAO, grassSurface) * pbrTerrainAO;
            float3 terrainIBL = evalDiffuseIBL(shadeN, false);
            float3 snowIBL = terrainIBL * float3(0.84, 1.06, 1.44);
            float3 skyFill = mix(terrainIBL, snowIBL, snowMask);
            // Wet river cobbles reflect HDR sky via Fresnel IBL; snow catches crisp HDR sun glint; grass catches velvet sheen
            float3 halfVec = normalize(sunD + viewDir);
            float wetMask = smoothstep(0.50, 0.92, wetness) * cobbleMask;
            float wetSpec = pow(max(0.0, dot(shadeN, halfVec)), 36.0) * wetMask * 0.24 * shadow;
            float3 wetRefl = float3(0.0);
            if (wetMask > 0.02) {
                float ndvW = clamp(dot(shadeN, viewDir), 0.04, 1.0);
                float fresW = 0.03 + 0.42 * pow(1.0 - ndvW, 4.0);
                wetRefl = evalSpecularIBL(reflect(-viewDir, shadeN), 0.24, sunD, false) * (fresW * wetMask * mix(0.45, 1.0, shadow));
            }
            float glintFade = 1.0 - smoothstep(0.015, 0.06, fw3);
            float snowGlint = pow(max(0.0, dot(shadeN, halfVec)), 52.0) * snowMask * (0.14 + 0.32 * vnoise2(wp * 14.0) * glintFade) * snowRoughMod * shadow;
            float ndvGrass = clamp(dot(shadeN, viewDir), 0.0, 1.0);
            float3 grassVelvet = float3(0.11, 0.17, 0.025) * pow(max(0.0, 1.0 - ndvGrass), 3.4) * grassSurface * ndl;
            col = albedoLin * (skyFill + sunLight * ndl) * valleyAO + sunLight * (wetSpec + snowGlint) + wetRefl + grassVelvet;
        } else if (matID == 6) {
            // Turbulent strictly-downhill alpine river & cascading step-pool mountain creek water!
            float fwW = max(0.002, max(fwidth(in.worldPos.x), fwidth(in.worldPos.z)));
            float halfW = max(0.16, in.extra.z);
            float fallIn = clamp(in.color.r, 0.0, 1.0);
            float boilIn = clamp(in.color.g, 0.0, 1.0);
            col = evalMountainStreamWater(
                in.worldPos, n, roadU, distAlongRoad, clamp(relH, 0.08, 1.0), halfW, fallIn, boilIn, in.color.b,
                fwW, t, viewDir, sunD, sunLight, shadow, sunVis, false,
                waterObstacles, waterObsRange.x, waterObsRange.y,
                dynamicWaders, waterObsRange.z
            );
        } else if (matID == 2) {
            // Natural timber gantry pillars + crisp zone-colored race banner crossbar
            float ndl = max(0.0, dot(n, sunD)) * shadow;
            if (emissive > 0.5) {
                float3 bannerLin = srgbToLinear(mix(localZoneCol, float3(0.98), 0.12));
                col = bannerLin * (skyAmb * 0.95 + sunLight * (0.35 + 0.65 * ndl));
            } else {
                float woodGrain = vnoise2(float2(in.worldPos.x * 4.0 + in.worldPos.z * 4.0, in.worldPos.y * 2.5));
                float3 timber = srgbToLinear(mix(float3(0.24, 0.16, 0.10), float3(0.36, 0.24, 0.15), woodGrain));
                col = timber * (skyAmb + sunLight * ndl * 0.92);
            }
        } else if (matID == 4) {
            // Weathered cedar roadside trail posts with subtle white reflector top band
            float ndl = max(0.0, dot(n, sunD)) * shadow;
            float3 cedar = float3(0.35, 0.24, 0.15);
            float capBand = smoothstep(0.72, 0.82, relH) * (1.0 - smoothstep(0.90, 0.96, relH));
            float3 postCol = srgbToLinear(mix(cedar, float3(0.94, 0.93, 0.88), capBand));
            col = postCol * (skyAmb + sunLight * ndl * 0.92);
        } else {
            // Physically-based Cook-Torrance GGX cyclist & gravel bike (Forest Valley)
            col = evalCyclistPBR(in, n, viewDir, sunD, sunLight, shadow, dapple, activeZoneCol, u, customJerseyTex, false);
        }

        col = naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, style == 2, u.riverFloorProfile, u.cameraPos.w, in.clipPos.xy);
    }

    // ===========================================================
    // STYLE 3: SKY ISLANDS (Bright High-Altitude Daylight 3D Cloudscape & Floating Sky Islands)
    // ===========================================================
    else if (style == 3) {
        float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
        float skyWeather = evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz);
        float3 sunLight = evalSkySunLight(skyWeather);
        float3 dayAmb = evalDiffuseIBL(n, true) * evalSkyAmbientTint(skyWeather);

        float rockDistance = length(in.worldPos - u.cameraPos.xyz);
        float pixel = max(length(dPdxW), length(dPdyW));
        if (matID == 7) {
            float isCliff = step(0.5, in.extra.w);
            int palIdx = clamp(int(round((isCliff < 0.5 ? in.extra.w : (in.extra.w - 1.0)) * 12.5)), 0, 5);
            float rawShadow = sampleShadow(in.worldPos, n, sunD, in.viewDist, u, shadowMap, 0.055);
            // Skip 3D cloud-shadow volume taps on already-shadowed surfaces and downward-facing cliff undersides
            bool canReceiveSun = (rawShadow > 0.015) && (isCliff < 0.5 ? (dot(n, sunD) > -0.18) : (dot(n, sunD) > -0.45));
            float cloudShadow = canReceiveSun ? evalSkyIslandsCloudShadow(in.worldPos, t, skyCloudDeckLightTex, skyCloudPuffLightTex) : 1.0;
            float shadow = rawShadow * cloudShadow;
            // Floating Sky Island: use wrap-invariant canonical `in.localPos` for all procedural detail & PBR UVs!
            float2 wp = in.localPos.xz;

            // Per-island painterly rock & foliage palette lookup (eliminates uniform golf-course green!)
            float3 palDarkGrass, palSunGrass, palForestFloor, palAccentFoliage;
            float3 palDarkRock, palMidRock, palLightRock, palWarmStrata;
            if (palIdx == 1) {
                // Overgrown Emerald Ruin Sanctuary (Image 3: deep dark jungle canopy + pale weathered karst cliffs!)
                palDarkGrass     = float3(0.055, 0.19, 0.075);
                palSunGrass      = float3(0.14,  0.32, 0.10);
                palForestFloor   = float3(0.045, 0.13, 0.06);
                palAccentFoliage = float3(0.22,  0.34, 0.11);
                palDarkRock      = float3(0.14,  0.16, 0.16);
                palMidRock       = float3(0.42,  0.44, 0.41);
                palLightRock     = float3(0.64,  0.64, 0.60);
                palWarmStrata    = float3(0.50,  0.47, 0.40);
            } else if (palIdx == 2) {
                // Baroque Ochre Citadel & Terraced Cascades (Image 1: deep forest + golden-amber tufts + warm sandstone cliffs!)
                palDarkGrass     = float3(0.08,  0.22, 0.085);
                palSunGrass      = float3(0.21,  0.34, 0.11);
                palForestFloor   = float3(0.06,  0.16, 0.07);
                palAccentFoliage = float3(0.56,  0.44, 0.11);
                palDarkRock      = float3(0.15,  0.13, 0.12);
                palMidRock       = float3(0.42,  0.34, 0.26);
                palLightRock     = float3(0.63,  0.54, 0.41);
                palWarmStrata    = float3(0.56,  0.42, 0.25);
            } else if (palIdx == 3) {
                // Wild Shaggy Meadow Grove (Image 2: wild mossy sage/olive + pale weathered stone trail + dark earthy skirt!)
                palDarkGrass     = float3(0.11,  0.30, 0.075);
                palSunGrass      = float3(0.26,  0.44, 0.11);
                palForestFloor   = float3(0.09,  0.22, 0.07);
                palAccentFoliage = float3(0.38,  0.42, 0.14);
                palDarkRock      = float3(0.14,  0.14, 0.10);
                palMidRock       = float3(0.32,  0.31, 0.26);
                palLightRock     = float3(0.54,  0.52, 0.44);
                palWarmStrata    = float3(0.42,  0.36, 0.26);
            } else if (palIdx == 4) {
                // Misty Karst Spires (pale chalky stratified limestone crags + muted celadon moss shelves!)
                palDarkGrass     = float3(0.11,  0.25, 0.13);
                palSunGrass      = float3(0.22,  0.34, 0.18);
                palForestFloor   = float3(0.08,  0.18, 0.11);
                palAccentFoliage = float3(0.30,  0.35, 0.20);
                palDarkRock      = float3(0.20,  0.22, 0.23);
                palMidRock       = float3(0.54,  0.55, 0.53);
                palLightRock     = float3(0.75,  0.75, 0.71);
                palWarmStrata    = float3(0.60,  0.57, 0.49);
            } else if (palIdx == 5) {
                // Obsidian Basalt Crags (dramatic dark charcoal-indigo basalt + rusty ochre strata + bright moss ledges!)
                palDarkGrass     = float3(0.07,  0.22, 0.10);
                palSunGrass      = float3(0.18,  0.34, 0.13);
                palForestFloor   = float3(0.06,  0.15, 0.08);
                palAccentFoliage = float3(0.42,  0.35, 0.12);
                palDarkRock      = float3(0.08,  0.09, 0.12);
                palMidRock       = float3(0.20,  0.22, 0.27);
                palLightRock     = float3(0.36,  0.38, 0.43);
                palWarmStrata    = float3(0.44,  0.30, 0.19);
            } else {
                // Alpine Slate Highland (richer, wilder highland heather & dark slate-granite — no golf-course neon!)
                palDarkGrass     = float3(0.10,  0.29, 0.09);
                palSunGrass      = float3(0.23,  0.38, 0.13);
                palForestFloor   = float3(0.07,  0.19, 0.08);
                palAccentFoliage = float3(0.32,  0.34, 0.15);
                palDarkRock      = float3(0.13,  0.15, 0.19);
                palMidRock       = float3(0.33,  0.35, 0.39);
                palLightRock     = float3(0.56,  0.57, 0.56);
                palWarmStrata    = float3(0.47,  0.41, 0.34);
            }

            IslandRelief relief = islandRelief(in.localPos, rockDistance, pixel, palIdx);
            if (isCliff < 0.5) {
                // Baroque / Alpine / Karst Biome-Aware Elevation + Slope PBR Shading:
                //   in.color = (wetness, gully, talus, ridge)
                //   in.extra = (matID=7, localY, shaderSnowlineY, palette.topExtraW)
                float wetness = clamp(in.color.r, 0.0, 1.0);
                float gully   = clamp(in.color.g, 0.0, 1.0);
                float talus   = clamp(in.color.b, 0.0, 1.0);
                float ridge   = clamp(in.color.a, 0.0, 1.0);
                float localY  = in.extra.y;
                float snowlineY = max(24.0, in.extra.z);

                float macroPatch = fbm2(wp * 0.032);
                float microPatch = vnoise2(wp * 0.12 + float2(-4.2, 6.8));
                float fineTuft = vnoise2(wp * 0.95);
                float fw3 = max(0.004, length(fwidth(in.localPos)));
                float detailFade = 1.0 - smoothstep(0.65, 3.2, fw3);

                // 1. Wild Undergrowth, Mossy Glades, Golden-Autumn Ledge Accents & Damp Streambanks
                float3 alpineTundra = float3(0.30, 0.32, 0.17);
                float3 wetBankCol   = palDarkGrass * 0.78 + float3(0.02, 0.05, 0.02);
                float3 pebbleBed    = palMidRock * 0.68;

                float3 meadow = mix(palDarkGrass, palSunGrass, smoothstep(0.20, 0.80, macroPatch));
                // Break up smooth green turf into wild untamed moss, dark bracken humus, golden-autumn foliage & exposed bedrock outcrops!
                float wildMottle = vnoise2(wp * 0.065 + float2(9.3, -3.7));
                float bedrockPatch = smoothstep(0.62, 0.86, wildMottle * 0.60 + microPatch * 0.40) * (1.0 - wetness * 0.85);
                meadow = mix(meadow, palForestFloor * 0.82, smoothstep(0.28, 0.72, microPatch) * 0.46);
                float accentStrength = (palIdx == 2) ? 0.78 : ((palIdx == 3) ? 0.48 : 0.38);
                float accentPatch = smoothstep(0.50, 0.82, microPatch * 0.62 + macroPatch * 0.38) * (1.0 - wetness * 0.85);
                meadow = mix(meadow, palAccentFoliage * (0.84 + 0.32 * fineTuft), accentPatch * accentStrength);
                // Natural weathered rock slabs & mossy flagstones peeking through even flat valley floors (zero golf-course fairway!)
                float outcropStrength = (palIdx == 4 || palIdx == 5) ? 0.72 : ((palIdx == 1 || palIdx == 2) ? 0.52 : 0.34);
                meadow = mix(meadow, mix(palMidRock * 0.82, palWarmStrata * 0.92, fineTuft), bedrockPatch * outcropStrength);

                // Deeper mottled woodland floor on mid-elevation forested foothill slopes
                float forestMix = smoothstep(8.0, 36.0, localY) * (1.0 - wetness * 0.85);
                meadow = mix(meadow, palForestFloor * (0.82 + 0.32 * macroPatch), forestMix * 0.62);
                // Subalpine olive-gold tundra band approaching snowline (Alpine Highland islands only)
                if (snowlineY < 500.0) {
                    float tundraMix = smoothstep(snowlineY - 46.0, snowlineY - 18.0, localY + (macroPatch - 0.5) * 14.0);
                    meadow = mix(meadow, alpineTundra * (0.86 + 0.28 * fineTuft), tundraMix * 0.72);
                }
                // Wild earthy/stone trail spine on Wild Shaggy Meadow islets (Image 2!)
                if (palIdx == 3 && talus > 0.06 && wetness < 0.25) {
                    float trailBreak = smoothstep(0.14, 0.68, talus + (microPatch - 0.5) * 0.26);
                    float3 trailStone = mix(palLightRock * 0.96, palWarmStrata * 1.12, fineTuft * 0.55 + macroPatch * 0.45);
                    meadow = mix(meadow, trailStone, trailBreak * 0.86);
                }
                // Organic broken riparian banks & damp pebble tarn/stream beds
                float bankBreak = (fbm2(wp * 0.24 + float2(3.1, -5.7)) - 0.5) * 0.30;
                float wetEff = clamp(wetness + bankBreak * (1.0 - smoothstep(0.68, 0.96, wetness)), 0.0, 1.0);
                meadow = mix(meadow, wetBankCol, smoothstep(0.18, 0.68, wetEff) * 0.58);
                meadow = mix(meadow, pebbleBed, smoothstep(0.72, 0.96, wetEff) * 0.76);
                meadow *= (0.82 + 0.30 * fineTuft) * (1.0 - gully * 0.22);

                // 2. Stratified Baroque Cliffs, Karst Rock Shelves & Talus Scree Aprons
                float3 albedo = meadow;
                float rockMask = 0.0;
                float snowMask = 0.0;
                float rockAO = 1.0;
                float strataShelf = 0.0;
                float3 rockNormalBoost = float3(0.0);

                if (localY > 2.0 || n.y < 0.92 || ridge > 0.10 || palIdx == 4 || palIdx == 5) {
                    float rockVar = fbm2(wp * 0.026 + float2(7.4, -2.9));
                    float rockGrain = (detailFade > 0.02) ? fbm3Fast2(in.localPos * 0.16) : 0.5;
                    float strataFreq = (palIdx == 4 || palIdx == 2) ? 0.44 : 0.34;
                    float strataPhase = (in.localPos.y + wp.x * 0.042 - wp.y * 0.032 + (macroPatch - 0.5) * 14.0) * strataFreq;
                    strataShelf = sin(strataPhase) * smoothstep(0.20, 0.70, rockVar) * (1.0 - smoothstep(1.8, 6.2, fw3));

                    float rockBreak = (rockVar - 0.5) * 0.16 + strataShelf * 0.065;
                    // Expose dramatic stratified rock on steeper terrace risers, ridges & karst crags!
                    float slopeBias = (palIdx == 4 || palIdx == 5) ? 0.06 : 0.02;
                    float cliffSlope = 1.0 - smoothstep(0.70 + slopeBias, 0.89 + slopeBias * 0.5, n.y + rockBreak);
                    float elevRock = (snowlineY < 500.0)
                        ? smoothstep(snowlineY - 42.0, snowlineY - 6.0, localY + (macroPatch - 0.5) * 18.0 - gully * 12.0) * 0.96
                        : smoothstep(38.0, 96.0, localY + (macroPatch - 0.5) * 22.0 + ridge * 32.0) * ((palIdx == 4 || palIdx == 5) ? 0.94 : 0.72);
                    float ridgeRock = ridge * smoothstep(4.0, 26.0, localY + ridge * 16.0) * 0.96;
                    rockMask = clamp(max(cliffSlope * 0.98, max(elevRock, ridgeRock)), 0.0, 0.98) * (1.0 - smoothstep(0.65, 0.92, wetEff) * 0.65);

                    float ribs = relief.exposure * (1.0 - wetEff) * smoothstep(0.04, 0.32, 1.0 - n.y + ridge * 0.3);
                    rockMask = max(rockMask, ribs * 0.94);
                    float slabMix = clamp(rockVar * 0.42 + rockGrain * 0.40 + strataShelf * 0.18, 0.0, 1.0);
                    float3 rockCol = mix(palMidRock, palLightRock, smoothstep(0.20, 0.78, slabMix));
                    rockCol = mix(rockCol, palWarmStrata, smoothstep(0.50, 0.86, rockVar + strataShelf * 0.35) * 0.42);
                    float crackShade = smoothstep(0.16, 0.58, rockGrain);
                    rockCol = mix(palDarkRock, rockCol, 0.60 + 0.40 * crackShade);
                    albedo = mix(albedo, rockCol, rockMask);

                    // Coarse angular talus / scree aprons below steep terraced walls
                    float screeMask = talus * (1.0 - smoothstep(0.64, 0.91, n.y)) * (1.0 - wetEff) * 0.64;
                    float3 screeCol = mix(palMidRock * 0.94, palLightRock * 0.84, 0.42 + 0.34 * fineTuft);
                    albedo = mix(albedo, screeCol, screeMask);

                    rockAO = 1.0 - (1.0 - crackShade) * 0.34 * rockMask;
                    // Close facets replace the distant finite-difference bump.
                    float broadBump = smoothstep(240.0, 560.0, rockDistance);
                    if (detailFade > 0.02 && rockMask > 0.05 && broadBump > 0.0) {
                        float gC = rockGrain;
                        float gX = fbm3Fast2((in.localPos + float3(1.1, 0.0, 0.0)) * 0.16);
                        float gZ = fbm3Fast2((in.localPos + float3(0.0, 0.0, 1.1)) * 0.16);
                        rockNormalBoost = float3(gC - gX, strataShelf * 0.32, gC - gZ) * (1.85 * rockMask * detailFade * broadBump);
                    }

                    // 3. High Alpine Summits (only on Alpine Highland islands where snowlineY < 500)
                    if (snowlineY < 500.0 && localY > snowlineY - 36.0) {
                        float couloirGate = smoothstep(snowlineY - 34.0, snowlineY - 4.0, localY);
                        float couloirTrap = gully * 24.0 * couloirGate;
                        float ridgeScour  = ridge * 19.0;
                        float driftBreak  = (macroPatch - 0.5) * 20.0 + (rockVar - 0.5) * 14.0 + (rockGrain - 0.5) * 7.5 * detailFade;
                        float elevExcess  = (localY + couloirTrap - ridgeScour + driftBreak - snowlineY) / 16.0;

                        float criticalSlopeY = mix(0.76, 0.62, clamp(elevExcess * 0.45, 0.0, 1.0));
                        float slopeMargin = (n.y + strataShelf * 0.075 + (rockGrain - 0.5) * 0.08 - criticalSlopeY) * 3.8;
                        float snowDepth = min(elevExcess, slopeMargin)
                                        + max(0.0, elevExcess - 0.85) * 0.16 * smoothstep(0.45, 0.70, n.y);
                        snowDepth += relief.joint * 0.14 - relief.exposure * 0.09;
                        float snowEdgeW = clamp(max(0.045, fwidth(snowDepth) * 1.20), 0.045, 0.34);
                        snowMask = smoothstep(-snowEdgeW, snowEdgeW, snowDepth);

                        float3 snowAlbedo = mix(float3(0.91, 0.95, 1.00), float3(0.99, 0.995, 1.00), smoothstep(0.28, 0.78, macroPatch));
                        albedo = mix(albedo, snowAlbedo, snowMask * 0.97);
                        rockAO = mix(rockAO, 1.0, snowMask * 0.82);
                    }
                }

                // 4. Distance-Gated Photographic 1K PBR Texture Arrays (W_MAT_GRASS, W_MAT_ROCK, W_MAT_SNOW)
                float grassSurface = clamp((1.0 - rockMask) * (1.0 - snowMask), 0.0, 1.0);
                float3 shadeN = normalize(n + rockNormalBoost * (1.0 - snowMask * 0.80));
                float3 albedoLin = srgbToLinear(albedo);
                float pbrAO = 1.0;

                float grassPBRW = grassSurface * (1.0 - smoothstep(140.0, 340.0, in.viewDist));
                if (grassPBRW > 0.01) {
                    float gScale = 0.22;
                    WorldPBRSample pbrG = sampleWorldPBRNoTile(
                        worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_GRASS,
                        wp * gScale, dPdxW.xz * gScale, dPdyW.xz * gScale, macroPatch, in.viewDist < 85.0
                    );
                    float gBlend = grassPBRW * 0.38 * (1.0 - smoothstep(0.68, 0.96, wetEff) * 0.65);
                    albedoLin = mix(albedoLin, pbrG.albedo * srgbToLinear(palSunGrass * 2.1), gBlend);
                    shadeN = perturbHorizontalNormal(shadeN, pbrG.normalTS, 0.62 * grassPBRW);
                    pbrAO *= mix(1.0, pbrG.ao, 0.46 * grassPBRW);
                }
                float rockPBRW = rockMask * (1.0 - snowMask * 0.85) * (1.0 - smoothstep(380.0, 920.0, in.viewDist));
                if (rockPBRW > 0.01) {
                    TriplanarPBRSample pbrRock = sampleWorldPBRTriplanar(
                        worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_ROCK,
                        in.localPos, dPdxW, dPdyW, n, 0.13
                    );
                    float rLuma = dot(pbrRock.albedo, float3(0.2126, 0.7152, 0.0722));
                    float3 tintedRock = albedoLin * clamp(rLuma / 0.28, 0.62, 1.38);
                    albedoLin = mix(albedoLin, tintedRock, rockPBRW * 0.58);
                    shadeN = normalize(shadeN + pbrRock.worldNormalDelta * (0.90 * rockPBRW));
                    pbrAO *= mix(1.0, pbrRock.ao, 0.60 * rockPBRW);
                }
                float snowPBRW = snowMask * (1.0 - smoothstep(130.0, 340.0, in.viewDist));
                if (snowPBRW > 0.01) {
                    float sScale = 0.16;
                    WorldPBRSample pbrSnow = sampleWorldPBRNoTile(
                        worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_SNOW,
                        wp * sScale, dPdxW.xz * sScale, dPdyW.xz * sScale, macroPatch, false
                    );
                    float sLuma = dot(pbrSnow.albedo, float3(0.2126, 0.7152, 0.0722));
                    albedoLin *= mix(1.0, clamp(sLuma / 0.46, 0.88, 1.08), 0.46 * snowPBRW);
                    shadeN = perturbHorizontalNormal(shadeN, pbrSnow.normalTS, 0.46 * snowPBRW);
                }

                if (rockDistance < islandReliefEndMeters) {
                    float loose = saturate(talus + gully * 0.64 + wetEff * 0.45) * smoothstep(0.38, 0.78, n.y);
                    applyIslandRelief(relief, rockMask * (1.0 - snowMask), wetEff * (1.0 - snowMask),
                                      loose * (1.0 - snowMask), palSunGrass, palLightRock, albedoLin, shadeN);
                }

                // 5. Crisp High-Altitude Daylight Lighting + Cool Azure Snow Shadows + Velvet Grass Rim + 3D Cloud Shadows!
                float rawNdl = max(0.0, dot(shadeN, sunD));
                float snowNdl = clamp((dot(shadeN, sunD) + 0.10) / 1.10, 0.0, 1.0);
                float ndl = mix(rawNdl, snowNdl, snowMask) * shadow;
                float3 surfAmb = evalDiffuseIBL(shadeN, true) * evalSkyAmbientTint(skyWeather);
                float3 snowAmb = surfAmb * float3(0.76, 1.02, 1.46);
                float3 finalAmb = mix(surfAmb * 1.04, snowAmb, snowMask);

                float ndv = clamp(dot(shadeN, viewDir), 0.0, 1.0);
                float3 halfVec = normalize(sunD + viewDir);
                float glintFade = 1.0 - smoothstep(0.02, 0.12, fw3);
                float snowGlint = pow(max(0.0, dot(shadeN, halfVec)), 52.0) * snowMask * (0.14 + 0.30 * fineTuft * glintFade) * shadow;
                float3 velvetRim = srgbToLinear(palSunGrass) * 0.48 * pow(1.0 - ndv, 3.0) * (0.30 + 0.70 * ndl) * grassSurface * (1.0 - wetEff * 0.6);

                col = albedoLin * (finalAmb + sunLight * ndl) * rockAO * pbrAO + sunLight * snowGlint + velvetRim;
            } else {
                // Multi-Keel Stratified Rock Underside & Stepped Cliff Overhangs with Per-Palette Stone & Draping Moss!
                float mossSkirt = clamp(in.extra.y, 0.0, 1.0);
                float depthFrac = clamp(in.extra.z, 0.0, 1.0);
                float rockMacro = fbm3Fast2(in.localPos * 0.12);
                float cragNoise = fbm3Fast2(in.localPos * 0.38);
                float strataBand = 0.5 + 0.5 * sin(in.localPos.y * 0.28 + rockMacro * 4.4);
                float verticalFlute = 0.5 + 0.5 * sin((wp.x * 0.18 + wp.y * 0.16) + cragNoise * 2.5);
                float mossTendril = fbm2(wp * 0.16 + float2(2.3, -4.1));

                float3 mossCol = mix(palDarkGrass, palSunGrass, cragNoise);
                if (palIdx == 2) {
                    // Warm golden foliage cushions clinging to baroque ochre cliff brows (Image 1!)
                    mossCol = mix(mossCol, palAccentFoliage, smoothstep(0.55, 0.85, mossTendril) * 0.52);
                }

                float rockMix = clamp(rockMacro * 0.50 + cragNoise * 0.24 + strataBand * 0.18 + verticalFlute * 0.08, 0.0, 1.0);
                float3 rockSrgb = mix(palDarkRock, palLightRock * 0.82, rockMix);
                rockSrgb = mix(rockSrgb, palWarmStrata * 0.88, smoothstep(0.50, 0.86, strataBand) * 0.36);
                float mossBoost = (palIdx == 3) ? 0.14 : 0.0;
                float mossMask = clamp(smoothstep(0.24 - mossBoost, 0.82 - mossBoost, mossSkirt + (mossTendril - 0.50) * 0.56), 0.0, 0.95);
                mossMask *= 1.0 - relief.exposure * 0.72;
                rockSrgb = mix(rockSrgb, mossCol, mossMask);

                float3 rockLin = srgbToLinear(rockSrgb);
                float3 cliffN = n;
                float cliffAO = 1.0;

                float cliffPBRW = (1.0 - smoothstep(480.0, 1150.0, in.viewDist));
                if (cliffPBRW > 0.01) {
                    TriplanarPBRSample pbrRock = sampleWorldPBRTriplanar(
                        worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_ROCK,
                        in.localPos, dPdxW, dPdyW, n, 0.16
                    );
                    float rLuma = dot(pbrRock.albedo, float3(0.2126, 0.7152, 0.0722));
                    rockLin = mix(rockLin, rockLin * clamp(rLuma / 0.27, 0.58, 1.42), 0.58 * cliffPBRW * (1.0 - mossMask * 0.78));
                    cliffN = normalize(n + pbrRock.worldNormalDelta * (0.98 * cliffPBRW));
                    cliffAO = mix(1.0, pbrRock.ao, 0.64 * cliffPBRW);
                }

                if (rockDistance < islandReliefEndMeters) {
                    applyIslandRelief(relief, 1.0 - 0.46 * mossMask, in.color.a < 0 ? 0.0 : 1.0 - in.color.a, 0.0,
                                      palSunGrass, palLightRock, rockLin, cliffN);
                }
                if (in.color.a < -1.5) {
                    rockLin = srgbToLinear(mix(palDarkGrass, palAccentFoliage, 0.68));
                    cliffN = normalize(float3(n.x, abs(n.y) + 0.42, n.z));
                }
                float wrapNdl = clamp((dot(cliffN, sunD) + 0.16) / 1.16, 0.0, 1.0) * shadow;
                float depthAO = 0.48 + 0.52 * (1.0 - clamp(depthFrac * 0.48, 0.0, 0.48));
                float creviceAO = 0.74 + 0.26 * smoothstep(0.20, 0.74, cragNoise);
                float3 cloudBounce = float3(0.30, 0.44, 0.66) * (1.0 - smoothstep(-0.92, 0.22, cliffN.y)) * 0.44;
                col = rockLin * (dayAmb * 0.86 + cloudBounce + sunLight * wrapNdl) * depthAO * creviceAO * cliffAO;
            }
        } else if (matID == 2) {
            // Baroque Stone Architecture (Citadels, Ribbed Domes, Ruined Towers, Broken Arches) & Natural Karst Crag Pinnacles!
            float rawShadow = sampleShadow(in.worldPos, n, sunD, in.viewDist, u, shadowMap, 0.048);
            float cloudShadow = (rawShadow > 0.015) ? evalSkyIslandsCloudShadow(in.worldPos, t, skyCloudDeckLightTex, skyCloudPuffLightTex) : 1.0;
            float shadow = rawShadow * cloudShadow;
            float role = in.extra.z;
            float structAO = clamp(in.color.a, 0.35, 1.0);
            float3 shadeN = n;
            float3 albedoLin;
            float specBoost = 0.0;

            if (role < -0.5) {
                // Natural Sculptural Stratified Karst / Basalt Crag Pinnacle
                int kPal = clamp(int(round(in.extra.y * 5.0)), 0, 5);
                float3 kDark = (kPal == 5) ? float3(0.08, 0.09, 0.12) : ((kPal == 2) ? float3(0.17, 0.14, 0.12) : float3(0.20, 0.22, 0.22));
                float3 kLight = (kPal == 5) ? float3(0.36, 0.38, 0.43) : ((kPal == 2) ? float3(0.64, 0.54, 0.41) : float3(0.75, 0.74, 0.69));
                float3 kWarm = (kPal == 5) ? float3(0.44, 0.30, 0.19) : float3(0.56, 0.47, 0.36);
                float strata = 0.5 + 0.5 * sin(in.localPos.y * 0.42 + fbm3Fast2(in.localPos * 0.14) * 3.8);
                float grain = fbm3Fast2(in.localPos * 0.36);
                float3 rockSrgb = mix(kDark, kLight, clamp(strata * 0.45 + grain * 0.55, 0.0, 1.0));
                rockSrgb = mix(rockSrgb, kWarm, smoothstep(0.56, 0.88, strata) * 0.34);
                // Moss cushions clinging to upward-facing crag ledges
                float ledgeMoss = smoothstep(0.56, 0.84, n.y) * smoothstep(0.32, 0.72, grain);
                rockSrgb = mix(rockSrgb, float3(0.14, 0.30, 0.12), ledgeMoss * 0.65);
                albedoLin = srgbToLinear(rockSrgb);
                if (rockDistance < islandReliefEndMeters) {
                    IslandRelief relief = islandRelief(in.localPos, rockDistance, pixel, kPal);
                    applyIslandRelief(relief, 1.0, 0.0, 0.0, float3(0.14, 0.30, 0.12), kLight, albedoLin, shadeN);
                }
            } else {
                // Weathered Baroque Stone Masonry, Fluted Ribbed Domes, Buttresses & Gothic Spire Roofs!
                float mossiness = clamp(in.extra.y, 0.0, 1.0);
                float isRoof = smoothstep(0.72, 0.96, role);
                float isTrim = smoothstep(0.30, 0.60, role) * (1.0 - isRoof);
                float weatherMacro = fbm3Fast2(in.localPos * 0.09);
                float weatherFine = fbm3Fast2(in.localPos * 0.34);

                // Procedural ashlar stone block coursing (horizontal courses + staggered vertical mortar joints)
                float courseY = in.localPos.y * 0.72;
                float rowIdx = floor(courseY);
                float rowFrac = fract(courseY);
                float horizCoord = (in.localPos.x * 0.68 + in.localPos.z * 0.73) * 0.38 + fract(rowIdx * 0.5);
                float colFrac = fract(horizCoord);
                float blockHash = hash12(float2(floor(horizCoord), rowIdx));
                float mortarH = smoothstep(0.03, 0.09, min(rowFrac, 1.0 - rowFrac));
                float mortarV = smoothstep(0.025, 0.075, min(colFrac, 1.0 - colFrac));
                float mortar = mix(1.0, mortarH * mortarV, (1.0 - isRoof) * (1.0 - smoothstep(220.0, 620.0, in.viewDist)));

                float3 stoneSrgb = in.color.rgb * (0.86 + 0.24 * blockHash) * (0.82 + 0.30 * weatherMacro);
                stoneSrgb *= mix(0.62, 1.0, mortar);

                // Subtle dark recessed arched lancet / slit window bays on steep tower walls (adds unmistakable monumental scale!)
                float wallMask = (1.0 - smoothstep(0.28, 0.55, abs(n.y))) * (1.0 - isRoof) * (1.0 - isTrim * 0.6);
                float winU = fract((in.localPos.x * 0.71 - in.localPos.z * 0.70) * 0.14);
                float winV = fract(in.localPos.y * 0.095);
                float archMask = (1.0 - smoothstep(0.12, 0.19, abs(winU - 0.5))) * smoothstep(0.20, 0.28, winV) * (1.0 - smoothstep(0.68, 0.78, winV));
                float winRecess = archMask * wallMask * step(0.32, hash12(floor(float2((in.localPos.x - in.localPos.z) * 0.14, in.localPos.y * 0.095))));
                stoneSrgb = mix(stoneSrgb, stoneSrgb * 0.24, winRecess * 0.78);

                // Vertical fluted ribbing & aged copper/slate sheen on baroque spires and ribbed sanctuary domes!
                if (isRoof > 0.05) {
                    float ribFlute = 0.5 + 0.5 * cos(in.uv.x * 6.2831853);
                    stoneSrgb *= (0.78 + 0.34 * ribFlute);
                    specBoost = isRoof * (0.28 + 0.22 * weatherFine);
                }

                // Organic creeping moss climbing from cliff foundations & ruined top fractures
                float mossGrow = smoothstep(0.32, 0.80, mossiness + (weatherMacro - 0.48) * 0.55 + smoothstep(0.65, 0.92, n.y) * 0.28);
                float3 ruinMoss = mix(float3(0.08, 0.22, 0.08), float3(0.20, 0.34, 0.11), weatherFine);
                stoneSrgb = mix(stoneSrgb, ruinMoss, mossGrow * 0.72 * (1.0 - isRoof * 0.65));

                albedoLin = srgbToLinear(stoneSrgb);
                structAO *= mix(1.0, 0.45, winRecess * 0.70);
            }

            float pbrW = 1.0 - smoothstep(320.0, 820.0, in.viewDist);
            if (pbrW > 0.01) {
                TriplanarPBRSample pbrStone = sampleWorldPBRTriplanar(
                    worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_ROCK,
                    in.localPos, dPdxW, dPdyW, n, 0.18
                );
                shadeN = normalize(shadeN + pbrStone.worldNormalDelta * (0.72 * pbrW));
                structAO *= mix(1.0, pbrStone.ao, 0.50 * pbrW);
            }

            float ndl = max(0.0, dot(shadeN, sunD)) * shadow;
            float3 halfV = normalize(sunD + viewDir);
            float roofSpec = pow(max(0.0, dot(shadeN, halfV)), 28.0) * specBoost * shadow;
            float3 archAmb = evalDiffuseIBL(shadeN, true) * evalSkyAmbientTint(skyWeather);
            col = albedoLin * (archAmb * 0.96 + sunLight * ndl) * structAO + sunLight * roofSpec * 0.38;
        } else if (matID == 3) {
            // Hanging Root Curtains & Dangling Cliff-Edge Vine Tendrils (Image 2 & Image 3!)
            float isVine = step(0.5, in.extra.y);
            float hangFrac = clamp(in.extra.z, 0.0, 1.0);
            float rawShadow = sampleShadow(in.worldPos, n, sunD, in.viewDist, u, shadowMap, 0.055);
            float cloudShadow = evalSkyIslandsCloudShadow(in.worldPos, t, skyCloudDeckLightTex, skyCloudPuffLightTex);
            float shadow = rawShadow * cloudShadow;

            float organic = fbm3Fast2(in.localPos * 0.42);
            float3 baseSrgb = in.color.rgb * (0.76 + 0.44 * organic);
            // Sunlit golden-green leaf tip highlights on dangling vines
            if (isVine > 0.5) {
                baseSrgb = mix(baseSrgb, baseSrgb * float3(1.25, 1.35, 0.90), smoothstep(0.45, 0.92, organic) * 0.55);
            }
            float3 baseLin = srgbToLinear(baseSrgb);
            float wrapNdl = clamp((abs(dot(n, sunD)) + 0.25) / 1.25, 0.0, 1.0) * shadow;
            float backlit = pow(max(0.0, dot(-viewDir, sunD)), 2.5) * isVine * 0.38 * cloudShadow;
            float rootAO = 0.56 + 0.44 * hangFrac;
            col = baseLin * (dayAmb * 0.92 + sunLight * (wrapNdl + backlit)) * rootAO;
        } else {
            // Gossamer cyclist & aircraft PBR under crisp bright high-altitude daylight sunshine + real 3D cloud shadows!
            float cloudShadow = evalSkyIslandsCloudShadow(in.worldPos, t, skyCloudDeckLightTex, skyCloudPuffLightTex);
            float shadow = sampleShadow(in.worldPos, n, sunD, in.viewDist, u, shadowMap, (matID == 5) ? 0.036 : 0.055);
            col = evalCyclistPBR(in, n, viewDir, sunD, sunLight, shadow, cloudShadow, activeZoneCol, u, customJerseyTex, true);
        }

        col = skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, skyWeather);
    }

    // ===========================================================
    // STYLE 1: ALPINE HIGH (Physical Linear HDR High-Alpine Pass, Tarns & Stone Bridges)
    // ===========================================================
    else {
        float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
        float3 sunLight = float3(3.35, 3.18, 2.82);
        float3 skyAmb = evalDiffuseIBL(n, true);
        float shadow = sampleShadow(in.worldPos, n, sunD, in.viewDist, u, shadowMap, (matID == 0) ? 0.022 : ((matID == 5) ? 0.038 : 0.060));
        float cloudShadow = evalWorldCloudShadow(in.worldPos, sunD, t, true);
        float sunVis = cloudShadow * shadow;

        if (matID == 0) {
            // Photorealistic worn high-alpine pass asphalt:
            // - Fine, tightly-packed periodic Voronoi stone aggregate (fwidth pre-filtered: zero grazing shimmer)
            // - Distinct sun-bleached gray lane crowns vs darker, subtly polished dual-lane tire tracks
            // - Weathered rectangular/lane asphalt repair patches with pre-filtered tar-sealed perimeters
            // - Organic branching tar-sealed frost cracks ("tar snakes") & hairline alligator fatigue
            // - Crumbling raveled asphalt edges with windblown granite grit drift & dry-tarmac GGX + Fresnel sheen
            float2 wp = in.worldPos.xz;
            float halfRoadM = 4.35;
            float uMeters = roadU * halfRoadM;
            float2 roadPos = float2(uMeters, distAlongRoad);
            float vDist = in.viewDist;
            float uAbs = abs(roadU);
            // Smooth per-vertex bridge blend (0 = open pass road, 1 = stone bridge deck), masked to deck (uAbs <= 1)
            // so adjacent gravel shoulder transition triangles sharing deck-edge vertices never turn asphalt.
            float bridgeBlend = clamp(emissive, 0.0, 1.0) * (1.0 - smoothstep(0.995, 1.02, uAbs));
            float isBridgeDeck = smoothstep(0.15, 0.85, bridgeBlend);

            // Hardware screen-space pixel footprints handle grazing-angle foreshortening accurately at any resolution!
            float dSdx = dfdx(distAlongRoad);
            float dSdy = dfdy(distAlongRoad);
            float dUdx = dfdx(uMeters);
            float dUdy = dfdy(uMeters);
            float3 dPdx = dfdx(in.worldPos);
            float3 dPdy = dfdy(in.worldPos);
            float fwS = max(0.001, abs(dSdx) + abs(dSdy));
            float fwU = max(0.001, abs(dUdx) + abs(dUdy));
            float fwRoadMax = max(fwU, fwS);
            float fwWP = max(0.001, max(fwidth(wp.x), fwidth(wp.y)));

            // Pitch-invariant horizontal road-right vector via screen-space Jacobian:
            // dP/dx * dS/dy - dP/dy * dS/dx = (dU/dx * dS/dy - dU/dy * dS/dx) * dP/du
            float detJ = dUdx * dSdy - dUdy * dSdx;
            float3 rawRight = (dPdx * dSdy - dPdy * dSdx) * (detJ >= 0.0 ? 1.0 : -1.0);
            float3 horizRight = float3(rawRight.x, 0.0, rawRight.z);
            float hrLenSq = dot(horizRight, horizRight);
            float3 roadRightHoriz = (hrLenSq > 1e-18) ? (horizRight * rsqrt(hrLenSq)) : float3(1.0, 0.0, 0.0);

            // Periodic wrapped coordinates keep high-frequency noise & Voronoi hash inputs bounded on long rides
            float2 wpTile32 = wp - floor(wp / 32.0) * 32.0;

            // Multi-scale weathering & mineral variation fields
            float macroWeather = fbm2(wp * 0.055);
            float medWeather   = fbm2(wp * 0.36);
            float fineTexFade  = 1.0 - smoothstep(0.28, 0.78, fwWP * 2.2);
            float fineTex      = mix(0.5, fbm2(wp * 2.2), fineTexFade);

            // Screen-space band-limited cellular stone aggregate (fades cleanly before grazing aliasing!)
            float aggChipFade = 1.0 - smoothstep(0.26, 0.68, fwWP * 42.0);
            float fineMinFade = 1.0 - smoothstep(0.26, 0.70, fwWP * 22.0);
            float chipTone = 0.5;
            float binderGap = 0.0;
            float chipQuartz = 0.0;
            float2 chipGrad = float2(0.0);
            if (aggChipFade > 0.01) {
                // 32m * 42 = 1344 exact integer cells -> 100% seamless tiling & high hash precision forever
                float4 vorC = voronoi2D(wpTile32 * 42.0, 1344.0);
                float stoneRand = vorC.z;
                binderGap = (1.0 - smoothstep(0.02, 0.14, vorC.y)) * aggChipFade;
                chipTone = mix(0.42, 0.59, stoneRand);
                chipQuartz = smoothstep(0.90, 0.985, stoneRand) * (1.0 - binderGap) * aggChipFade;
                // Key chip normal tilt directly to the winning Voronoi stone cell (zero square-grid seams!)
                float2 chipDir = float2(vorC.z, vorC.w) - 0.5;
                chipGrad = chipDir * (0.11 * (1.0 - binderGap) * aggChipFade);
            }
            // 32m * 22 = 704 exact integer period -> seamless & crisp even at 100+ km
            float fineMineral = (fineMinFade > 0.01) ? ((vnoise2Periodic(wpTile32 * 22.0, 704.0) - 0.5) * fineMinFade) : 0.0;

            // 1. Two-lane worn tire tracks (4 wheel paths with organic longitudinal wander) + oxidized crowns
            float trackWander = (fbm2(float2(distAlongRoad * 0.032, 3.7)) - 0.5) * 0.05;
            float uW = uAbs + trackWander;
            float dInner = (uW - 0.25) * 5.6;
            float dOuter = (uW - 0.72) * 5.2;
            float dLaneC = (uW - 0.48) * 5.8;
            float dCrown = uAbs * 5.2;
            float innerTrack = exp(-(dInner * dInner));
            float outerTrack = exp(-(dOuter * dOuter));
            float wheelTrack = clamp(innerTrack + outerTrack, 0.0, 1.0);
            float laneCenterOil = exp(-(dLaneC * dLaneC)) * (0.45 + 0.55 * macroWeather);
            float crownOxide = exp(-(dCrown * dCrown));
            float outerOxide = smoothstep(0.78, 0.96, uAbs);

            // Authentic dry sun-baked alpine tarmac palette
            float3 agedAsphalt    = float3(0.285, 0.288, 0.295);
            float3 bleachedCrown  = float3(0.365, 0.365, 0.362);
            float3 polishedTrack  = float3(0.195, 0.200, 0.210);
            float3 oilTint        = float3(0.175, 0.178, 0.182);
            float3 binderDark     = float3(0.145, 0.148, 0.155);
            float3 quartzSpeck    = float3(0.49, 0.485, 0.465);

            float3 asphalt = mix(agedAsphalt, bleachedCrown, clamp(crownOxide * 0.58 + outerOxide * 0.44 + (macroWeather - 0.35) * 0.36, 0.0, 0.85));
            asphalt = mix(asphalt, polishedTrack, wheelTrack * (0.68 + 0.16 * medWeather));
            asphalt = mix(asphalt, oilTint, laneCenterOil * 0.24);
            asphalt *= (0.90 + 0.20 * medWeather);

            // Dry asphalt roughness: subtly polished tire tracks (~0.56), matte sun-oxidized crown & margins (~0.86)
            float roughness = mix(0.84, 0.56, wheelTrack * 0.88);
            roughness = clamp(roughness + crownOxide * 0.06 + outerOxide * 0.08 + (medWeather - 0.5) * 0.10, 0.50, 0.94);

            // 2. Weathered Asphalt Repair Patches & Resurfacing Strips
            float3 patchInfo = evalAsphaltRepairPatch(uMeters, distAlongRoad, halfRoadM, bridgeBlend, fwU, fwS);
            float patchFill = patchInfo.x;
            float patchTarSeam = patchInfo.y;
            float patchAge = patchInfo.z;
            if (patchFill > 0.005) {
                float3 freshPatchCol = mix(float3(0.145, 0.150, 0.160), float3(0.225, 0.228, 0.236), patchAge);
                freshPatchCol *= (0.95 + 0.10 * fineTex);
                asphalt = mix(asphalt, freshPatchCol, patchFill * 0.88);
                roughness = mix(roughness, mix(0.54, 0.72, patchAge), patchFill * 0.75);
            }

            // Subtle, realistic packed-aggregate micro-variation
            float aggContrast = mix(1.0, 0.65, patchFill * (1.0 - patchAge));
            asphalt *= mix(1.0, (0.91 + 0.18 * chipTone), aggChipFade * aggContrast);
            asphalt = mix(asphalt, binderDark, binderGap * 0.22 * aggContrast);
            asphalt = mix(asphalt, quartzSpeck, chipQuartz * 0.26 * aggContrast);
            asphalt += fineMineral * 0.045 + (fineTex - 0.5) * 0.042;

            // 3. Authentic Cracks: Transverse Thermal Cracks + Voronoi Alligator Fatigue + Edge Cracks
            // All line widths and coverages are screen-space pre-filtered via fwS / fwU so cracks never crawl or shimmer!
            float crackTar = patchTarSeam;
            float crackOpen = 0.0;
            float crackBump = patchTarSeam * 0.28;

            if (uAbs < 0.99 && fwU < 0.35) {
                // 3A. Transverse thermal contraction cracks every ~13.5m (pre-filtered by longitudinal fwS!)
                if (fwS < 0.65) {
                    float tCellLen = 13.5;
                    float tIdx = floor(distAlongRoad / tCellLen);
                    float tRnd = hash12(float2(tIdx * 2.31, 14.7));
                    if (tRnd > 0.36) {
                        float tLocal = distAlongRoad - tIdx * tCellLen;
                        float tPosLocal = (0.16 + hash12(float2(tIdx * 4.19, 3.9)) * 0.68) * tCellLen;
                        float jagged = (fbm2(float2(uMeters * 0.68 + tIdx * 3.1, tIdx * 1.7)) - 0.5) * 1.45
                                     + (vnoise2(float2(uMeters * 3.0, tIdx * 5.3)) - 0.5) * 0.20;
                        float dTrans = abs(tLocal - (tPosLocal + jagged));
                        float spanSide = (hash12(float2(tIdx * 6.7, 9.2)) < 0.5) ? -1.0 : 1.0;
                        float spanStart = -halfRoadM + hash12(float2(tIdx * 8.3, 21.1)) * 2.4;
                        float spanEnd = halfRoadM - hash12(float2(tIdx * 9.7, 31.4)) * 2.4;
                        float uSpan = (spanSide > 0.0)
                            ? (smoothstep(spanStart - 0.3, spanStart + 0.3, uMeters) * (1.0 - smoothstep(spanEnd - 0.3, spanEnd + 0.3, uMeters)))
                            : (smoothstep(-spanEnd - 0.3, -spanEnd + 0.3, uMeters) * (1.0 - smoothstep(-spanStart - 0.3, -spanStart + 0.3, uMeters)));
                        float sealedFlag = step(0.28, hash12(float2(tIdx * 5.1, 47.3)));
                        float baseTW = mix(0.016, 0.038, sealedFlag);
                        float filtTW = max(baseTW, fwS * 1.25);
                        float tCov = clamp(baseTW / filtTW, 0.0, 1.0);
                        float tMask = (1.0 - smoothstep(filtTW * 0.4, filtTW * 1.4, dTrans)) * tCov * uSpan * (1.0 - patchFill * 0.92);
                        crackTar = max(crackTar, tMask * sealedFlag);
                        crackOpen = max(crackOpen, tMask * (1.0 - sealedFlag));
                        crackBump += tMask * mix(-0.28, 0.30, sealedFlag);
                    }
                }

                // 3B. Voronoi alligator / frost-heave cellular cracks in fatigued outer wheel-path pockets
                float alligatorFade = 1.0 - smoothstep(0.08, 0.28, fwRoadMax);
                float alligatorZone = smoothstep(0.54, 0.78, macroWeather)
                                    * smoothstep(0.38, 0.72, uAbs)
                                    * (1.0 - isBridgeDeck)
                                    * (1.0 - patchFill * 0.90)
                                    * alligatorFade;
                if (alligatorZone > 0.02) {
                    float2 roadTile = float2(uMeters, distAlongRoad - floor(distAlongRoad / 64.0) * 64.0);
                    float2 cWarp = float2(vnoise2Periodic(roadTile * 0.625, 40.0) - 0.5, vnoise2Periodic(roadTile * 0.625 + 11.3, 40.0) - 0.5) * 0.42;
                    float4 vorCrack = voronoi2D(roadTile * 0.625 + cWarp, 40.0);
                    float sealedAllig = smoothstep(0.42, 0.70, medWeather);
                    float baseAW = mix(0.018, 0.034, sealedAllig);
                    float filtAW = max(baseAW, fwRoadMax * 0.78);
                    float aCov = clamp(baseAW / filtAW, 0.0, 1.0);
                    float aMask = (1.0 - smoothstep(filtAW * 0.45, filtAW * 1.35, vorCrack.y)) * aCov * alligatorZone;
                    crackTar = max(crackTar, aMask * sealedAllig);
                    crackOpen = max(crackOpen, aMask * (1.0 - sealedAllig));
                    crackBump += aMask * mix(-0.24, 0.24, sealedAllig);
                }

                // 3C. Longitudinal edge-fatigue crack along outer wheel track / shoulder margin (pre-filtered by fwU!)
                float edgeCrackZone = smoothstep(0.48, 0.72, fbm2(float2(distAlongRoad * 0.025, 19.7)))
                                    * (1.0 - isBridgeDeck) * (1.0 - patchFill * 0.85);
                if (edgeCrackZone > 0.02 && uAbs > 0.66) {
                    float eWander = (fbm2(float2(distAlongRoad * 0.14, 5.4)) - 0.5) * 0.45;
                    float dLong = abs(abs(uMeters) - (3.55 + eWander));
                    float baseEW = 0.028;
                    float filtEW = max(baseEW, fwU * 1.25);
                    float eCov = clamp(baseEW / filtEW, 0.0, 1.0);
                    float eMask = (1.0 - smoothstep(filtEW * 0.45, filtEW * 1.4, dLong)) * eCov * edgeCrackZone;
                    crackTar = max(crackTar, eMask * 0.85);
                    crackOpen = max(crackOpen, eMask * 0.22);
                    crackBump += eMask * 0.22;
                }
            }

            // Apply open recessed fissures and glossy jet-black rubberized bitumen "tar snakes"
            float3 tarSnakeCol = float3(0.068, 0.072, 0.078);
            asphalt = mix(asphalt, float3(0.088, 0.090, 0.095), clamp(crackOpen, 0.0, 0.88));
            asphalt = mix(asphalt, tarSnakeCol, clamp(crackTar, 0.0, 0.90));
            // Attenuate tar gloss as cracks thin out below pixel scale so distant tar lines never sparkle
            float tarGlossMask = clamp(crackTar, 0.0, 0.90) * (1.0 - smoothstep(0.06, 0.24, fwRoadMax));
            roughness = mix(roughness, 0.24, tarGlossMask);
            roughness = mix(roughness, 0.95, clamp(crackOpen * 0.7, 0.0, 0.7));

            // 4. Crumbling Raveled Asphalt Edge, Inward Grit Drift & Crushed-Granite Shoulder
            float gritDrift = smoothstep(0.80, 0.98, uAbs + (fbm2(wp * 0.55) - 0.5) * 0.15)
                            * (0.42 + 0.58 * medWeather) * (1.0 - isBridgeDeck);
            float3 dustyGrit = float3(0.45, 0.435, 0.395) * (0.90 + 0.20 * fineTex);
            asphalt = mix(asphalt, dustyGrit, gritDrift * 0.46);
            roughness = mix(roughness, 0.94, gritDrift * 0.55);

            // Jagged broken pavement lip (multi-scale scallops + sharp crumble chunks, AA via screen-space derivative!)
            float crumbleEdge = (fbm2(wp * 0.52) - 0.5) * 0.072 + (vnoise2(wp * 3.8) - 0.5) * 0.024 * aggChipFade;
            float uEdge = uAbs + crumbleEdge * (1.0 - isBridgeDeck);
            float edgeAA = max(0.008, fwidth(uEdge) * 1.15);
            float shoulderT = smoothstep(0.975 - edgeAA, 1.005 + edgeAA, uEdge) * (1.0 - isBridgeDeck);
            float brokenLip = (1.0 - smoothstep(0.0, 0.026 + edgeAA, abs(uEdge - 0.99))) * (1.0 - isBridgeDeck);

            float grassT = smoothstep(1.06, 1.29, uEdge) * (1.0 - isBridgeDeck);
            float pebbleFade = 1.0 - smoothstep(0.28, 0.72, fwWP * 13.5);
            float pebbleNoise = mix(0.5, vnoise2Periodic(wpTile32 * 14.0, 448.0), pebbleFade);
            float3 graniteGravel = mix(float3(0.43, 0.42, 0.38), float3(0.56, 0.55, 0.50), pebbleNoise) * (0.91 + 0.18 * fineTex);
            float3 vergeTurf = mix(float3(0.22, 0.44, 0.16), float3(0.34, 0.50, 0.18), macroWeather);
            float3 shoulderCol = mix(graniteGravel, vergeTurf, grassT * (0.68 + 0.32 * medWeather));

            float3 roadAlbedo = mix(asphalt, shoulderCol, shoulderT);
            roadAlbedo *= (1.0 - brokenLip * 0.24);
            roughness = mix(roughness, 0.95, shoulderT);

            // 5. Physically-Plausible Road Bump Normal (subtle mineral texture + wear undulations + true curved edge lip)
            float bEps = max(0.08, fwWP * 1.6);
            float nNearFade = 1.0 - smoothstep(0.05, 0.26, fwWP);
            float gC = medWeather * 0.62 + fineTex * 0.38;
            float gX = fbm2((wp + float2(bEps, 0.0)) * 0.36) * 0.62 + mix(0.5, fbm2((wp + float2(bEps, 0.0)) * 2.2), fineTexFade) * 0.38;
            float gZ = fbm2((wp + float2(0.0, bEps)) * 0.36) * 0.62 + mix(0.5, fbm2((wp + float2(0.0, bEps)) * 2.2), fineTexFade) * 0.38;
            float bumpStr = mix(0.14, 0.36, shoulderT) * (0.28 + 0.72 * nNearFade) * (1.0 - tarGlossMask * 0.70);
            float3 aggPerturb = float3(chipGrad.x, 0.0, chipGrad.y) * (1.0 - shoulderT) * (1.0 - tarGlossMask * 0.85);
            // Pitch-invariant horizontal outward road perpendicular (accurate on climbs, descents, and 33-deg curves)
            float3 roadOutDir = roadRightHoriz * (roadU >= 0.0 ? 1.0 : -1.0);
            float3 lipTilt = roadOutDir * (brokenLip * 0.28);
            float3 roadN = normalize(n + float3((gC - gX) * bumpStr, crackBump * 0.06, (gC - gZ) * bumpStr) + aggPerturb + lipTilt);

            // Photographic 1K mipmapped alpine asphalt + crushed-granite shoulder PBR detail (anti-tiled)
            float asphScale = 0.42;
            WorldPBRSample pbrAsphalt = sampleWorldPBRNoTile(
                worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_ASPHALT,
                wp * asphScale, dPdxW.xz * asphScale, dPdyW.xz * asphScale, macroWeather
            );
            float asphTexW = (1.0 - shoulderT) * (1.0 - clamp(crackTar + crackOpen * 0.75, 0.0, 0.92));
            roadN = perturbHorizontalNormal(roadN, pbrAsphalt.normalTS, 0.56 * asphTexW * (1.0 - tarGlossMask * 0.85));
            roughness = mix(roughness, clamp(pbrAsphalt.roughness * 0.90, 0.46, 0.94), 0.44 * asphTexW * (1.0 - tarGlossMask));
            float roadTexAO = mix(1.0, pbrAsphalt.ao, 0.40 * asphTexW);

            float3 roadLin = srgbToLinear(roadAlbedo);
            float asphLuma = dot(pbrAsphalt.albedo, float3(0.2126, 0.7152, 0.0722));
            float asphMicroDetail = clamp(asphLuma / 0.195, 0.58, 1.48);
            // Blend photographic stone aggregate luminance + subtle true aggregate chroma while keeping tire tracks, patches & tar snakes crisp
            float3 asphEnhanced = mix(roadLin * asphMicroDetail, pbrAsphalt.albedo * 0.42, 0.34);
            roadLin = mix(roadLin, asphEnhanced, asphTexW * 0.88);

            if (shoulderT > 0.02) {
                float shScale = 0.55;
                WorldPBRSample pbrShoulder = sampleWorldPBRNoTile(
                    worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_GRAVEL,
                    wp * shScale, dPdxW.xz * shScale, dPdyW.xz * shScale, medWeather
                );
                float shW = shoulderT * (1.0 - grassT * 0.70);
                roadLin = mix(roadLin, pbrShoulder.albedo * float3(0.95, 0.94, 0.90), shW * 0.58);
                roadN = perturbHorizontalNormal(roadN, pbrShoulder.normalTS, 0.65 * shW);
                roadTexAO *= mix(1.0, pbrShoulder.ao, 0.45 * shW);
            }

            // 6. Dry Worn Asphalt Microfacet Lighting (Linear HDR GGX + Analytical Sky/Mountain Specular IBL!)
            float ndl = max(0.0, dot(roadN, sunD)) * sunVis;
            float ndv = clamp(dot(roadN, viewDir), 0.03, 1.0);
            float3 halfVec = normalize(sunD + viewDir);
            float ndh = max(0.0, dot(roadN, halfVec));
            float vdh = clamp(dot(viewDir, halfVec), 0.0, 1.0);

            float alpha = roughness * roughness;
            float a2 = alpha * alpha;
            float denom = ndh * ndh * (a2 - 1.0) + 1.0;
            float D_ggx = a2 / max(0.001, 3.14159265 * denom * denom);
            float F0 = mix(0.035, 0.058, tarGlossMask);
            float F_sun = F0 + (1.0 - F0) * pow(max(0.0, 1.0 - vdh), 5.0);
            float sunSpec = D_ggx * F_sun * 0.12 * ndl * (1.0 - shoulderT * 0.90);

            // Subtle rare quartz mineral pinpoint glint right near the bike
            float quartzGlint = pow(ndh, 130.0) * chipQuartz * 0.24 * sunVis * (1.0 - tarGlossMask) * (1.0 - shoulderT);

            // Physically grounded dry-tarmac grazing Fresnel using pre-filtered HDR Specular IBL (gated when negligible)
            float F_grazing = F0 + (1.0 - F0) * pow(max(0.0, 1.0 - ndv), 4.6);
            float maxRefl = mix(0.18, 0.34, tarGlossMask);
            float reflStrength = clamp(F_grazing * (1.0 - roughness * 0.78) * 0.68, 0.0, maxRefl)
                               * (1.0 - shoulderT * 0.90) * mix(0.40, 1.0, shadow);
            float3 envSpec = float3(0.0);
            if (reflStrength > 0.004) {
                envSpec = evalSpecularIBL(reflect(-viewDir, roadN), roughness, sunD, true);
            }

            float contactAO = bikeContactAO(roadU, halfRoadM, distAlongRoad, u.rideParams.x, u.wildlifeParams.z, u.wildlifeParams.w);
            float3 roadIBL = evalDiffuseIBL(roadN, true);
            float3 diffuse = roadLin * (roadIBL + sunLight * ndl) * roadTexAO;
            col = (diffuse * (1.0 - reflStrength * 0.45) + envSpec * reflStrength + sunLight * (sunSpec + quartzGlint)) * contactAO;
        } else if (matID == 1) {
            // Smooth High-Alpine Terrain: sunlit alpine meadows -> sub-alpine turf -> weathered granite cliffs -> luminous snow peaks!
            float2 wp = in.worldPos.xz;
            float wetness  = clamp(in.color.r, 0.0, 1.0);
            float gully    = clamp(in.color.g, 0.0, 1.0);
            float sediment = clamp(in.color.b, 0.0, 1.0);
            float ridge    = clamp(in.color.a, 0.0, 1.0);

            float macroPatch = fbm2(wp * 0.025);
            float pebbleTex  = vnoise2(wp * 7.2);
            float fwWP       = max(0.001, max(fwidth(wp.x), fwidth(wp.y)));
            float fw3        = max(0.002, length(fwidth(in.worldPos)));

            // Multi-scale relief normal: angular fractured granite crags & tilted strata benches on peaks + near-field turf
            float rockHint = clamp(max(smoothstep(0.84, 0.48, n.y), smoothstep(10.0, 26.0, relH) * (0.48 + 0.52 * ridge)), 0.0, 1.0) * (1.0 - wetness * 0.65);
            float rockCrevice = 0.5;
            float rockCrack = 0.90;
            float rockBlockTone = 0.5;
            float strataBench = 0.0;
            float3 bumpN = evalTerrainRelief(in.worldPos, n, in.viewDist, rockHint, macroPatch, fw3, rockCrevice, rockCrack, rockBlockTone, strataBench);

            // 1. Rich tufted sunlit alpine pasture & hillside ground cover (tussocks, thatch, dry fescue & heather!)
            float distFromRoad = abs(roadU);
            float3 turfN = bumpN;
            float turfAO = 1.0;
            float3 meadow = evalMeadowTurfDetail(wp, bumpN, relH, wetness, gully, sediment, macroPatch, distFromRoad, fwWP, true, turfN, turfAO);

            // Sweeping distant wildflower & lupine color washes on sunlit meadows + crisp close-up alpine flower flecks!
            if (relH < 16.0 && wetness < 0.25 && n.y > 0.80) {
                float driftNoise = fbm2(wp * 0.055 + float2(3.1, -4.7));
                float driftType  = fbm2(wp * 0.042 + float2(-8.3, 6.2));
                float driftMask  = smoothstep(0.60, 0.78, driftNoise) * smoothstep(16.0, 6.0, relH) * smoothstep(0.80, 0.90, n.y);
                float3 lupineWash = float3(0.36, 0.28, 0.66);
                float3 goldenWash = float3(0.64, 0.56, 0.20);
                float3 roseWash   = float3(0.62, 0.30, 0.42);
                float3 washCol = (driftType < 0.48) ? lupineWash : ((driftType < 0.78) ? goldenWash : roseWash);
                meadow = mix(meadow, washCol, driftMask * 0.26);
            }
            if (distFromRoad < 36.0 && relH < 14.0 && wetness < 0.25 && n.y > 0.85) {
                float2 flwGrid = wp * 4.2;
                float2 flwCell = floor(flwGrid);
                float2 flwLocal = fract(flwGrid) - 0.5;
                float flw = hash12(flwCell);
                if (flw > 0.925) {
                    float dotMask = smoothstep(0.24, 0.07, length(flwLocal));
                    float3 petal = (flw > 0.978) ? float3(0.46, 0.30, 0.88) // lupine violet fleck
                                 : (flw > 0.958) ? float3(0.24, 0.48, 0.96) // alpine gentian blue
                                 : (flw > 0.940) ? float3(0.98, 0.84, 0.22) // golden arnica
                                                 : float3(0.97, 0.97, 0.94); // white edelweiss
                    meadow = mix(meadow, petal, dotMask * 0.68 * smoothstep(36.0, 7.0, distFromRoad));
                }
            }

            // Soft crushed-granite gravel blend right along the road shoulder (4.8..6.4m)
            float vergeGravel = 1.0 - smoothstep(4.8, 6.4, distFromRoad);
            float3 gravelCol = float3(0.46, 0.45, 0.41) * (0.88 + 0.24 * pebbleTex);
            float3 albedo = mix(meadow, gravelCol, vergeGravel * 0.48);

            // 2. Organic glacial cobble shorelines, mossy granite banks & rocky streambeds (zero straight gray curb!)
            float bankBreakup = (fbm2(wp * 0.28 + float2(4.7, -3.1)) - 0.5) * 0.42 + (fbm2(wp * 0.95) - 0.5) * 0.18;
            float cobbleMask = smoothstep(0.22, 0.72, wetness + bankBreakup * (1.0 - smoothstep(0.68, 0.96, wetness)));
            float3 dryCobble = evalRiverCobbleBed(wp, fwWP, true);
            float wetFactor = smoothstep(0.30, 0.82, wetness + bankBreakup * 0.18);
            float3 wetCobble = dryCobble * float3(0.60, 0.63, 0.64);
            float3 bankStone = mix(dryCobble, wetCobble, wetFactor);
            float bankMoss = smoothstep(0.16, 0.52, wetness) * (1.0 - smoothstep(0.56, 0.84, wetness)) * smoothstep(0.38, 0.70, fbm2(wp * 0.55));
            bankStone = mix(bankStone, float3(0.15, 0.34, 0.14), bankMoss * 0.58);
            albedo = mix(albedo, bankStone, cobbleMask * 0.90);

            // 3 & 4. Angular fractured granite/gneiss cliffs + crisp physically driven alpine snowfields & couloirs!
            float rockMask = 0.0;
            float snowMask = 0.0;
            float3 snowN = n;
            float rockAO = 1.0;
            float snowLipShadow = 1.0;
            evalAlpineRockAndSnow(
                in.worldPos, n, bumpN, sunD, relH, gully, sediment, ridge, cobbleMask,
                macroPatch, rockCrevice, rockCrack, rockBlockTone, strataBench, fw3, true, dryCobble,
                albedo, rockMask, snowMask, snowN, rockAO, snowLipShadow
            );

            float grassSurface = clamp((1.0 - rockMask) * (1.0 - cobbleMask) * (1.0 - snowMask), 0.0, 1.0);
            float3 groundN = normalize(mix(bumpN, turfN, grassSurface));
            float3 shadeN  = normalize(mix(groundN, snowN, snowMask));
            float3 albedoLin = srgbToLinear(albedo);
            float pbrTerrainAO = 1.0;
            float snowRoughMod = 1.0;

            // Photographic 1K PBR micro-surface detail (extended out to 280m so alpine hillsides stay richly textured!)
            float grassPBRW = grassSurface * (1.0 - smoothstep(115.0, 280.0, in.viewDist));
            if (grassPBRW > 0.01) {
                float gScale = mix(0.30, 0.14, smoothstep(45.0, 150.0, in.viewDist));
                WorldPBRSample pbrGrass = sampleWorldPBRNoTile(
                    worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_GRASS,
                    wp * gScale, dPdxW.xz * gScale, dPdyW.xz * gScale, macroPatch, in.viewDist < 65.0
                );
                float gLuma = dot(pbrGrass.albedo, float3(0.2126, 0.7152, 0.0722));
                float gDetail = clamp(gLuma / 0.145, 0.58, 1.48);
                // Preserve vibrant sunlit alpine meadow greens while adding real photographic turf blades & soil relief
                float3 grassBlended = mix(albedoLin * gDetail, pbrGrass.albedo * float3(0.70, 1.16, 0.64), 0.22);
                albedoLin = mix(albedoLin, grassBlended, grassPBRW * 0.70);
                shadeN = perturbHorizontalNormal(shadeN, pbrGrass.normalTS, 0.62 * grassPBRW);
                pbrTerrainAO *= mix(1.0, pbrGrass.ao, 0.40 * grassPBRW);
            }
            float rockPBRW = rockMask * (1.0 - smoothstep(220.0, 480.0, in.viewDist));
            if (rockPBRW > 0.01) {
                TriplanarPBRSample pbrRock = sampleWorldPBRTriplanar(
                    worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_ROCK,
                    in.worldPos, dPdxW, dPdyW, n, 0.11
                );
                float rLuma = dot(pbrRock.albedo, float3(0.2126, 0.7152, 0.0722));
                float rDetail = clamp(rLuma / 0.155, 0.48, 1.64);
                // Cool slightly toward high-alpine granite while retaining real fractured rock crevices & warm mineral pockets
                float3 alpineRock = mix(float3(rLuma) * float3(0.92, 0.96, 1.05), pbrRock.albedo, 0.40);
                float3 rockBlended = mix(albedoLin * rDetail, alpineRock, 0.44);
                albedoLin = mix(albedoLin, rockBlended, rockPBRW * 0.78);
                shadeN = normalize(shadeN + pbrRock.worldNormalDelta * (0.74 * rockPBRW));
                pbrTerrainAO *= mix(1.0, pbrRock.ao, 0.52 * rockPBRW);
            }
            float snowPBRW = snowMask * (1.0 - smoothstep(85.0, 240.0, in.viewDist));
            if (snowPBRW > 0.01) {
                float sScale = 0.16;
                WorldPBRSample pbrSnow = sampleWorldPBRNoTile(
                    worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_SNOW,
                    wp * sScale, dPdxW.xz * sScale, dPdyW.xz * sScale, macroPatch, false
                );
                float sLuma = dot(pbrSnow.albedo, float3(0.2126, 0.7152, 0.0722));
                albedoLin *= mix(1.0, clamp(sLuma / 0.46, 0.88, 1.08), 0.50 * snowPBRW);
                shadeN = perturbHorizontalNormal(shadeN, pbrSnow.normalTS, 0.54 * snowPBRW);
                snowRoughMod = clamp(1.24 - pbrSnow.roughness * 0.55, 0.65, 1.25);
            }

            float rawNdl = max(0.0, dot(shadeN, sunD));
            float snowNdl = clamp((dot(shadeN, sunD) + 0.10) / 1.10, 0.0, 1.0);
            float ndl = mix(rawNdl, snowNdl, snowMask) * sunVis;
            float valleyAO = (1.0 - gully * 0.16) * rockAO * snowLipShadow * mix(1.0, turfAO, grassSurface) * pbrTerrainAO;
            float3 halfVec = normalize(sunD + viewDir);
            float wetMask = smoothstep(0.48, 0.90, wetness) * cobbleMask;
            float wetSpec = pow(max(0.0, dot(shadeN, halfVec)), 36.0) * wetMask * 0.28 * shadow;
            float3 wetRefl = float3(0.0);
            if (wetMask > 0.02) {
                float ndvW = clamp(dot(shadeN, viewDir), 0.04, 1.0);
                float fresW = 0.03 + 0.44 * pow(1.0 - ndvW, 4.0);
                wetRefl = evalSpecularIBL(reflect(-viewDir, shadeN), 0.22, sunD, true) * (fresW * wetMask * mix(0.45, 1.0, shadow));
            }
            float glintFade = 1.0 - smoothstep(0.015, 0.06, fw3);
            float snowGlint = pow(max(0.0, dot(shadeN, halfVec)), 54.0) * snowMask * (0.16 + 0.36 * vnoise2(wp * 16.0) * glintFade) * snowRoughMod * shadow;
            // Subtle sunlit velvety grass-tip rim sheen on grassy alpine slopes
            float ndvGrass = clamp(dot(shadeN, viewDir), 0.0, 1.0);
            float3 grassVelvet = float3(0.12, 0.18, 0.028) * pow(max(0.0, 1.0 - ndvGrass), 3.4) * grassSurface * ndl;
            // Cool glacial azure sky-fill on snow shadows vs grounded mountain ambient on dark fractured granite
            float3 terrainIBL = evalDiffuseIBL(shadeN, true);
            float3 snowIBL = terrainIBL * float3(0.76, 1.02, 1.48);
            float3 shadowAmb = mix(terrainIBL, snowIBL, snowMask);
            col = albedoLin * (shadowAmb + sunLight * ndl) * valleyAO + sunLight * (wetSpec + snowGlint) + wetRefl + grassVelvet;
        } else if (matID == 6) {
            // Alpine Glacial Water: crystal turquoise tarns (emissive > 0.5) OR turbulent step-pool meltwater cascades!
            float isLake = step(0.5, emissive);
            float fwW = max(0.002, max(fwidth(in.worldPos.x), fwidth(in.worldPos.z)));
            if (isLake > 0.5) {
                float minRad = max(4.0, in.extra.z);
                col = evalGlacialTarnWater(
                    in.worldPos, abs(roadU), minRad, fwW, t, viewDir, sunD, sunLight, shadow, sunVis,
                    dynamicWaders, waterObsRange.z
                );
            } else {
                float halfW = max(0.16, in.extra.z);
                float fallIn = clamp(in.color.r, 0.0, 1.0);
                float boilIn = clamp(in.color.g, 0.0, 1.0);
                col = evalMountainStreamWater(
                    in.worldPos, n, roadU, distAlongRoad, clamp(relH, 0.14, 1.0), halfW, fallIn, boilIn, 0.0,
                    fwW, t, viewDir, sunD, sunLight, shadow, sunVis, true,
                    waterObstacles, waterObsRange.x, waterObsRange.y,
                    dynamicWaders, waterObsRange.z
                );
            }
        } else if (matID == 7) {
            // Dressed Alpine Granite Stone-Arch Bridge Masonry (coursed ashlar blocks, mortar joints & coping stones!)
            float stoneKind = relH; // 0.0 = masonry wall/vault, 0.5 = arch voussoir ring, 1.0 = coping cap stone
            float2 stUV = in.uv;
            float fineStone = fbm2(in.worldPos.xz * 2.8 + float2(in.worldPos.y * 2.2, 0.0));
            float microGrain = vnoise2(in.worldPos.xz * 14.0 + in.worldPos.y * 12.0);

            float3 stoneCol;
            float mortarMask = 0.0;
            if (stoneKind > 0.75) {
                // Dressed sunlit granite coping slabs capping the parapet walls & corner piers
                float slabJoint = abs(fract(stUV.x * 0.75) - 0.5);
                mortarMask = 1.0 - smoothstep(0.46, 0.495, slabJoint);
                float slabRand = hash12(float2(floor(stUV.x * 0.75), 3.1));
                stoneCol = mix(float3(0.70, 0.69, 0.66), float3(0.84, 0.83, 0.79), slabRand * 0.65 + fineStone * 0.35);
            } else if (stoneKind > 0.25) {
                // Radial carved granite voussoirs framing the stone arch ring
                float vBlock = floor(stUV.x * 1.15);
                float vLocal = abs(fract(stUV.x * 1.15) - 0.5);
                mortarMask = smoothstep(0.44, 0.49, vLocal);
                float vRand = hash12(float2(vBlock, 7.7));
                stoneCol = mix(float3(0.60, 0.60, 0.58), float3(0.78, 0.76, 0.72), vRand * 0.7 + fineStone * 0.3);
            } else {
                // Coursed alpine granite ashlar masonry with alternating row offsets
                float rowIdx = floor(stUV.y * 2.65);
                float rowF = fract(stUV.y * 2.65);
                float colCoord = stUV.x * 1.15 + fmod(abs(rowIdx), 2.0) * 0.5;
                float colIdx = floor(colCoord);
                float colF = fract(colCoord);

                float hJoint = 1.0 - smoothstep(0.04, 0.11, min(rowF, 1.0 - rowF));
                float vJoint = 1.0 - smoothstep(0.03, 0.09, min(colF, 1.0 - colF));
                mortarMask = max(hJoint, vJoint);

                float blockRand = hash12(float2(colIdx, rowIdx));
                float3 coolBlock = float3(0.54, 0.55, 0.57);
                float3 warmBlock = float3(0.73, 0.71, 0.66);
                stoneCol = mix(coolBlock, warmBlock, blockRand * 0.72 + fineStone * 0.28);

                // Subtle damp lichen & weathering darkening lower down near the glacial creek
                float dampLower = smoothstep(-0.8, -3.6, stUV.y);
                stoneCol = mix(stoneCol, float3(0.28, 0.32, 0.28), dampLower * 0.42);
            }

            stoneCol += (microGrain - 0.5) * 0.08;
            float3 mortarCol = float3(0.32, 0.32, 0.31);
            float3 finalStone = mix(stoneCol, mortarCol, mortarMask * 0.72);

            // Photographic 1K coursed stone masonry PBR maps (real chiseled block relief, recessed mortar AO & weathered granite)
            float masonryScale = (stoneKind > 0.75) ? 0.36 : ((stoneKind > 0.25) ? 0.44 : 0.48);
            float2 mUV = float2(stUV.x, -stUV.y) * masonryScale;
            float2 dMUVdx = float2(dUVdxW.x, -dUVdxW.y) * masonryScale;
            float2 dMUVdy = float2(dUVdyW.x, -dUVdyW.y) * masonryScale;
            WorldPBRSample pbrMasonry = sampleWorldPBRGrad(
                worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_MASONRY,
                mUV, dMUVdx, dMUVdy
            );
            // Exact Jacobian cotangent frame aligns masonry normal relief on all 4 walls, coping slabs, voussoirs & vault soffit
            float mStr = (stoneKind > 0.75) ? 0.60 : 0.85;
            float3 bridgeN = perturbNormalCotangent(n, pbrMasonry.normalTS, dPdxW, dPdyW, dMUVdx, dMUVdy, mStr);

            float3 stoneLin = srgbToLinear(finalStone);
            float3 masonryGranite = pbrMasonry.albedo * float3(0.95, 0.97, 1.03);
            float masonryBlend = (stoneKind > 0.75) ? 0.48 : ((stoneKind > 0.25) ? 0.56 : 0.70);
            stoneLin = mix(stoneLin, masonryGranite * mix(1.0, 0.72, mortarMask * 0.5), masonryBlend);
            // Preserve damp creekside darkening lower down near the glacial stream
            if (stoneKind <= 0.25) {
                float dampLow = smoothstep(-0.8, -3.6, stUV.y);
                stoneLin = mix(stoneLin, stoneLin * float3(0.55, 0.62, 0.54), dampLow * 0.42);
            }

            // Darken underside arch barrel vault for realistic ambient occlusion over the stream
            float vaultAO = ((n.y < -0.3) ? 0.58 : 1.0) * mix(1.0, pbrMasonry.ao, 0.62);
            float wrapStoneNdl = clamp((dot(bridgeN, sunD) + 0.22) / 1.22, 0.0, 1.0) * sunVis;
            float3 halfVec = normalize(sunD + viewDir);
            float stoneSpec = pow(max(0.0, dot(bridgeN, halfVec)), mix(30.0, 14.0, pbrMasonry.roughness))
                            * (0.04 + 0.08 * (1.0 - pbrMasonry.roughness)) * (1.0 - mortarMask * 0.7) * shadow;
            float3 bridgeIBL = evalDiffuseIBL(bridgeN, true);
            col = stoneLin * (bridgeIBL + sunLight * wrapStoneNdl * 0.96) * vaultAO + sunLight * stoneSpec;
        } else if (matID == 2) {
            // Clean weathered alpine timber gantry pillars + crisp zone banner crossbar
            float ndl = max(0.0, dot(n, sunD)) * shadow;
            if (emissive > 0.5) {
                float3 bannerLin = srgbToLinear(mix(localZoneCol, float3(0.98), 0.15));
                col = bannerLin * (skyAmb * 0.95 + sunLight * (0.36 + 0.64 * ndl));
            } else {
                float woodGrain = vnoise2(float2(in.worldPos.x * 4.0 + in.worldPos.z * 4.0, in.worldPos.y * 2.5));
                float3 timber = srgbToLinear(mix(float3(0.32, 0.24, 0.17), float3(0.46, 0.36, 0.26), woodGrain));
                col = timber * (skyAmb + sunLight * ndl * 0.92);
            }
        } else {
            // Physically-based Cook-Torrance GGX cyclist & road bike (Alpine High)
            col = evalCyclistPBR(in, n, viewDir, sunD, sunLight, shadow, cloudShadow, activeZoneCol, u, customJerseyTex, true);
        }

        col = alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
    }

    // Keep HDR alpha strictly as pure MSAA rider TAA coverage (0.0 = rider, 1.0 = non-rider) so silhouette edges
    // NEVER collide with water SSR or smear in TAA! Write water class to dedicated R8Unorm attachment 1 (excluding steep falls).
    float riderAlpha = (u.markerParams.z > 0.5) ? 0.0 : 1.0;
    float waterTag = 0.0;
    if (u.markerParams.z <= 0.5 && matID == 6 && n.y > 0.84) {
        waterTag = (emissive > 0.5) ? 1.0 : 0.5;
    }
    SceneFragOut out;
    out.color = float4(col, riderAlpha);
    out.waterMask = waterTag;
    return out;
}
