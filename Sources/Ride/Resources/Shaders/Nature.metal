// MARK: - Instanced Detailed Nature Pass (Trees, Woodland Ferns, Swaying 3D Grass)

vertex NatureOut natureVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device NatureInstance* instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    NatureInstance inst = instances[iid];
    float3 instPos = inst.positionAndScale.xyz;
    float scale = inst.positionAndScale.w;
    float yaw = inst.params.x;
    float hueShift = inst.params.y;
    float phase = inst.params.z;

    float c = cos(yaw);
    float s = sin(yaw);
    float3 p = in.position * scale;
    int matID = int(round(in.extra.x));
    // Non-uniform per-instance rock sculpting turns 1 boulder mesh into varied slabs, blocks & cobble mounds!
    float3 localN = in.normal;
    if (matID == 16) {
        float3 rockStretch = float3(1.0 + hueShift * 0.24, 1.0 - hueShift * 0.16, 1.0 - hueShift * 0.14);
        p *= rockStretch;
        localN = normalize(localN / rockStretch);
    }
    float3 rotPos = float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c);
    float3 rotNorm = normalize(float3(localN.x * c - localN.z * s, localN.y, localN.x * s + localN.z * c));

    float3 tileShift = u.modelMatrix[3].xyz;
    float3 canonPos = instPos + rotPos;
    float3 worldPos = canonPos + tileShift;
    float t = u.cameraPos.w;

    // River traverses need physical-distance fading as well as geographic draw windows.
    bool isSkyWorld = (int(round(u.forwardDir.w)) == 3);
    float skyDist = length(worldPos - u.cameraPos.xyz);
    float aheadDist = int(round(u.forwardDir.w)) == 2 ? skyDist : inst.params.w - u.rideParams.x;
    bool isShrubStem = (matID == 6 && in.extra.w > 1.5);
    float distFade = 1.0;
    if (matID == 11) {
        distFade = isSkyWorld
            ? (1.0 - smoothstep(280.0, 405.0, skyDist))
            : (1.0 - smoothstep(98.0, 168.0, aheadDist));
        // Gently nestle distant grass tips into the matching green meadow turf as they dissolve
        float grassYScale = mix(0.30, 1.0, distFade);
        worldPos.y = (instPos.y + tileShift.y) + rotPos.y * grassYScale;
    } else if (matID == 15) {
        // Low spreading alpine heath & creeping juniper cushions
        distFade = isSkyWorld
            ? (1.0 - smoothstep(380.0, 535.0, skyDist))
            : (1.0 - smoothstep(155.0, 258.0, aheadDist));
        float coverYScale = mix(0.55, 1.0, distFade);
        worldPos.y = (instPos.y + tileShift.y) + rotPos.y * coverYScale;
    } else if (matID == 14 || isShrubStem) {
        // Multi-stemmed woody alpine/woodland shrubs carry 3D silhouette far up the rolling hillsides!
        distFade = isSkyWorld
            ? (1.0 - smoothstep(680.0, 885.0, skyDist))
            : (1.0 - smoothstep(225.0, 345.0, aheadDist));
    } else if (matID == 16) {
        // Solid weathered alpine river & tarn boulders stay crisp out across river valleys!
        distFade = isSkyWorld
            ? (1.0 - smoothstep(720.0, 925.0, skyDist))
            : (1.0 - smoothstep(330.0, 465.0, aheadDist));
    } else if (matID == 12 || matID == 13) {
        // Sweeping lupine spires & wildflower patches stay vivid across distant meadows and dissolve smoothly
        distFade = isSkyWorld
            ? (1.0 - smoothstep(380.0, 535.0, skyDist))
            : (1.0 - smoothstep(145.0, 245.0, aheadDist));
        float flwYScale = mix(0.55, 1.0, distFade);
        worldPos.y = (instPos.y + tileShift.y) + rotPos.y * flwYScale;
    } else if (matID == 10) {
        distFade = isSkyWorld
            ? (1.0 - smoothstep(380.0, 535.0, skyDist))
            : (1.0 - smoothstep(135.0, 230.0, aheadDist));
    } else {
        // Trees (conifers, broadleaves, birches, trunks) stay full height (NO sprouting!) and dissolve softly in mist
        distFade = isSkyWorld
            ? (1.0 - smoothstep(1800.0, 2150.0, skyDist))
            : (1.0 - smoothstep(460.0, 665.0, aheadDist));
    }

    // Organic multi-frequency wind breeze animation (uses canonical pre-shift position for seamless wrap invariance!)
    if (matID == 11 || matID == 12 || matID == 13) {
        // Grass blades, seed-head plumes, lupine spires & meadow wildflowers: roots pinned (extra.y == 0), tops nod in traveling wind waves!
        float tipFactor = pow(clamp(in.extra.y, 0.0, 1.0), (matID == 11) ? 1.55 : 1.45);
        float gust = sin(t * 1.95 + canonPos.x * 0.14 + canonPos.z * 0.11 + phase * 0.40)
                   + 0.36 * sin(t * 4.2 + canonPos.x * 0.52 - canonPos.z * 0.40 + phase);
        float baseAmp = (matID == 12) ? 0.11 : ((matID == 13) ? 0.12 : 0.13);
        float swayAmp = baseAmp * scale * tipFactor * distFade;
        worldPos.x += gust * swayAmp;
        worldPos.z += gust * swayAmp * 0.55;
        worldPos.y -= abs(gust) * swayAmp * 0.16;
    } else if (matID == 15) {
        // Low heath/juniper cushion: subtle gentle breeze flutter at tips
        float tipFactor = clamp(in.extra.y, 0.0, 1.0);
        float gust = sin(t * 1.7 + canonPos.x * 0.18 + canonPos.z * 0.14 + phase);
        worldPos.x += gust * 0.040 * scale * tipFactor * distFade;
        worldPos.z += gust * 0.024 * scale * tipFactor * distFade;
    } else if (matID == 14 || isShrubStem) {
        // Woody mountain shrubs: locked height-matched stem & leaf sway
        float tipFactor = clamp(in.extra.y, 0.0, 1.0);
        float gust = sin(t * 1.45 + instPos.x * 0.11 + instPos.z * 0.09 + phase)
                   + 0.30 * sin(t * 3.1 + canonPos.y * 1.4 + phase);
        float amp = 0.045 * scale * tipFactor * distFade;
        worldPos.x += gust * amp;
        worldPos.z += gust * amp * 0.55;
    } else if (matID == 10) {
        // Woodland ferns: gentle frond flutter
        float tipFactor = clamp(in.extra.w, 0.0, 1.0);
        float gust = sin(t * 1.8 + canonPos.x * 0.20 + phase);
        worldPos.x += gust * 0.07 * scale * tipFactor;
        worldPos.y += cos(t * 2.3 + phase) * 0.03 * scale * tipFactor;
    } else if (matID == 7 || matID == 8) {
        // Tree boughs & leafy crowns: subtle breathing canopy sway
        float swayW = clamp(in.extra.y * in.extra.w, 0.0, 1.0);
        float breeze = sin(t * 1.15 + instPos.x * 0.09 + instPos.z * 0.07 + phase)
                     + 0.35 * sin(t * 2.6 + canonPos.y * 0.7 + phase);
        worldPos.x += breeze * 0.09 * scale * swayW;
        worldPos.z += breeze * 0.05 * scale * swayW;
    }

    NatureOut out;
    out.worldPos = worldPos;
    out.canonPos = canonPos;
    out.localPos = in.position;
    out.worldNormal = rotNorm;
    out.clipPos = u.viewProjection * float4(worldPos, 1.0);
    out.color = in.color;
    out.uv = in.uv;
    out.extra = in.extra;
    out.viewDist = length(worldPos - u.cameraPos.xyz);
    out.hueShift = hueShift;
    out.distFade = distFade;
    return out;
}

// Feathery low alpine heath / creeping juniper / wild thyme sprig cutout in UV [0..1]^2
float evalHeathSprig(float2 uv, thread float& sprigShade, thread float& isWood, thread float& tipMask) {
    float minD = 10.0;
    sprigShade = 1.0;
    isWood = 0.0;
    tipMask = 0.0;

    // 5 feathery radiating branchlets fanning out from the low woody root base (0.5, 0.04)
    const float angles[5] = { -0.58, -0.28, 0.02, 0.30, 0.60 };
    const float lens[5]   = {  0.74,  0.86, 0.92, 0.84, 0.72 };
    const float shades[5] = {  0.86,  0.98, 1.12, 1.00, 0.88 };

    float2 root = float2(0.50, 0.04);
    for (int i = 0; i < 5; i++) {
        float ca = cos(angles[i]);
        float sa = sin(angles[i]);
        float2 d = uv - root;
        // Local coordinates along branchlet (along = y, across = x)
        float along = d.y * ca + d.x * sa;
        float across = abs(d.x * ca - d.y * sa);
        float tLen = along / lens[i];
        if (tLen > -0.02 && tLen < 1.04) {
            float env = sin(clamp(tLen, 0.0, 1.0) * 3.14159) * (1.0 - tLen * 0.24) + 0.08;
            float fineNeedles = 0.45 + 0.55 * pow(abs(sin((tLen - across * 0.35) * 44.0 + float(i) * 1.7)), 0.62);
            float halfW = (0.042 + 0.095 * env * fineNeedles) * smoothstep(1.04, 0.86, tLen);
            float sd = across - halfW;
            if (sd < minD) {
                minD = sd;
                sprigShade = shades[i] * (0.86 + 0.28 * fineNeedles);
                isWood = (across < 0.012 && tLen < 0.55) ? 1.0 : 0.0;
                tipMask = smoothstep(0.58, 0.94, tLen);
            }
        }
    }
    return smoothstep(0.018, -0.014, minD);
}

fragment SceneFragOut natureFragment(
    NatureOut in [[stage_in]],
    constant RideUniforms& u [[buffer(0)]],
    depth2d_array<float> shadowMap [[texture(0)]],
    texture2d_array<float> worldAlbedoArray [[texture(1)]],
    texture2d_array<float> worldNormalArray [[texture(2)]],
    texture2d_array<float> worldArmArray [[texture(3)]],
    texture2d_array<float> foliageAlbedoArray [[texture(4)]],
    texture2d_array<float> foliageNormalArray [[texture(5)]],
    texture2d_array<float> foliageArmArray [[texture(6)]],
    texture3d<float> skyCloudDeckLightTex [[texture(8)]],
    texture3d<float> skyCloudPuffLightTex [[texture(9)]]
) {
    int style = int(round(u.forwardDir.w));
    bool isAlpine = (style == 1);
    bool isSkyIslands = (style == 3);
    int matID = int(round(in.extra.x));
    float hNorm = clamp(in.extra.y, 0.0, 1.0);
    float ao = clamp(in.extra.z, 0.2, 1.15);
    float flagW = in.extra.w;
    float t = u.cameraPos.w;
    float3 dPdxN = dfdx(in.worldPos);
    float3 dPdyN = dfdy(in.worldPos);
    float2 dUVdxN = dfdx(in.uv);
    float2 dUVdyN = dfdy(in.uv);
    // Skip fully dissolved River foliage before its lighting and texture work.
    if (style == 2 && in.distFade <= 0.004) { discard_fragment(); }

    float3 n = normalize(in.worldNormal);
    float3 sunD = normalize(u.sunDir.xyz);
    float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
    // Use wrap-invariant canonical world coordinates for procedural foliage/boulder noise in Sky Islands!
    float3 matPos = isSkyIslands ? in.canonPos : in.worldPos;
    bool useAlpineIBL = isAlpine || isSkyIslands;
    float skyWeather = isSkyIslands
        ? evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz)
        : 0.0;
    float3 sunLight = isSkyIslands ? evalSkySunLight(skyWeather) : (isAlpine ? float3(3.35, 3.18, 2.82) : float3(3.25, 2.92, 2.24));
    float3 skyAmb = isSkyIslands ? (evalDiffuseIBL(n, true) * evalSkyAmbientTint(skyWeather)) : evalDiffuseIBL(n, isAlpine);
    float dapple = isSkyIslands ? evalSkyIslandsCloudShadow(in.worldPos, t, skyCloudDeckLightTex, skyCloudPuffLightTex) : evalWorldCloudShadow(in.worldPos, sunD, t, isAlpine);
    // Foliage gets softer normal-offset shadow lookup so translucent leaves/needles never self-shadow harshly
    float shadowNormOff = (matID == 11 || matID == 12 || matID == 13 || matID == 15) ? 0.06 : 0.16;
    float rawShadow = sampleShadow(in.worldPos, (matID == 11 || matID == 12 || matID == 13 || matID == 15) ? float3(0, 1, 0) : n, sunD, in.viewDist, u, shadowMap, shadowNormOff);
    // Translucent tree foliage transmits soft scattered sunlight; ground cover & grass receive crisp tree shadows!
    float foliageShadow = (matID == 11 || matID == 15 || matID == 16 || matID == 6 || matID == 9) ? rawShadow : mix(0.32, 1.0, rawShadow);
    float sunVis = dapple * foliageShadow;

    float3 col = float3(0.0);
    float alpha = 1.0;

    if (matID == 6) {
        // Furrowed Scots pine / cedar / oak bark with photographic 1K PBR bark maps + mossy lower roots
        float furrow = fbm2(float2(in.uv.x * 16.0, in.localPos.y * 2.2));
        float fineBark = vnoise2(float2(in.uv.x * 38.0, in.localPos.y * 8.0));
        float3 darkBark = float3(0.18, 0.12, 0.08);
        float3 warmBark = float3(0.36, 0.25, 0.16);
        float3 bark = mix(darkBark, warmBark, furrow * 0.75 + fineBark * 0.25);
        float mossTop = (flagW > 1.5) ? 0.22 : 1.6;
        float mossMask = (1.0 - smoothstep(0.0, mossTop, in.localPos.y)) * smoothstep(0.35, 0.72, furrow);

        // Integer circumferential wrap (zero vertical UV seam) + arc-length in.uv.y (zero branch smearing)
        float barkUScale = (flagW > 1.5) ? 1.0 : 2.0;
        float barkVScale = (flagW > 1.5) ? 1.4 : 0.52;
        float2 barkUV = float2(in.uv.x * barkUScale, -in.uv.y * barkVScale);
        float2 dBarkUVdx = float2(dUVdxN.x * barkUScale, -dUVdxN.y * barkVScale);
        float2 dBarkUVdy = float2(dUVdyN.x * barkUScale, -dUVdyN.y * barkVScale);
        float barkPBRW = 1.0 - smoothstep(95.0, 165.0, in.viewDist);
        float3 barkN = n;
        float3 barkLin = srgbToLinear(bark);
        float barkTexAO = 1.0;
        if (barkPBRW > 0.01) {
            WorldPBRSample pbrBark = sampleWorldPBRGrad(
                worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_BARK,
                barkUV, dBarkUVdx, dBarkUVdy, false
            );
            float barkNStr = ((flagW > 1.5) ? 0.52 : 0.78) * barkPBRW;
            barkN = perturbNormalCotangent(n, pbrBark.normalTS, dPdxN, dPdyN, dBarkUVdx, dBarkUVdy, barkNStr);
            barkLin = mix(barkLin, pbrBark.albedo * float3(0.84, 0.78, 0.72), 0.74 * barkPBRW);
            barkTexAO = mix(1.0, pbrBark.ao, 0.55 * barkPBRW);
        }
        barkLin = mix(barkLin, srgbToLinear(float3(0.16, 0.28, 0.12)), mossMask * (flagW > 1.5 ? 0.35 : 0.65));

        float ndl = max(0.0, dot(barkN, sunD)) * sunVis;
        float baseAO = ((flagW > 1.5)
            ? (smoothstep(-0.08, 0.45, in.localPos.y) * 0.38 + 0.62)
            : (smoothstep(-0.3, 1.4, in.localPos.y) * 0.45 + 0.55)) * barkTexAO;
        float3 barkIBL = evalDiffuseIBL(barkN, useAlpineIBL);
        col = barkLin * (barkIBL * 0.94 + sunLight * ndl * 0.92) * baseAO;
    } else if (matID == 9) {
        // Silver birch pale weathered bark with realistic lenticels, PBR bark relief & grounded root AO!
        float band = vnoise2(float2(in.uv.x * 4.5, in.localPos.y * 6.8));
        float finePeel = fbm2(float2(in.uv.x * 11.0, in.localPos.y * 14.0));
        float darkStripe = smoothstep(0.72, 0.88, band) * (0.65 + 0.35 * finePeel);
        float3 birchPale = mix(float3(0.76, 0.74, 0.69), float3(0.84, 0.81, 0.76), finePeel);
        float3 birchDark = float3(0.24, 0.22, 0.19);
        float baseRough = 1.0 - smoothstep(0.05, 1.35, in.localPos.y);
        float3 bark = mix(birchPale, birchDark, max(darkStripe * 0.66, baseRough * 0.78));

        float2 bUV = float2(in.uv.x * 2.0, -in.uv.y * 0.55);
        float2 dBUVdx = float2(dUVdxN.x * 2.0, -dUVdxN.y * 0.55);
        float2 dBUVdy = float2(dUVdyN.x * 2.0, -dUVdyN.y * 0.55);
        float barkPBRW = 1.0 - smoothstep(80.0, 155.0, in.viewDist);
        float3 birchN = n;
        float birchTexAO = 1.0;
        if (barkPBRW > 0.01) {
            WorldPBRSample pbrBark = sampleWorldPBRGrad(
                worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_BARK,
                bUV, dBUVdx, dBUVdy, false
            );
            birchN = perturbNormalCotangent(n, pbrBark.normalTS, dPdxN, dPdyN, dBUVdx, dBUVdy, (0.36 + 0.42 * baseRough) * barkPBRW);
            birchTexAO = mix(1.0, pbrBark.ao, 0.45 * barkPBRW);
        }
        float baseAO = (smoothstep(-0.25, 1.30, in.localPos.y) * 0.48 + 0.52) * birchTexAO;
        float ndl = max(0.0, dot(birchN, sunD)) * sunVis;
        float3 birchIBL = evalDiffuseIBL(birchN, useAlpineIBL);
        col = srgbToLinear(bark) * (birchIBL * 0.92 + sunLight * ndl * 0.90) * baseAO;
    } else if (matID == 7) {
        // Photographic 1K CC0 Douglas Fir / Alpine Spruce boughs (real scanned pine needles, woody stems, normal & ARM!)
        float2 folUV = float2(in.uv.x, 1.0 - in.uv.y);
        float2 dFUVdx = float2(dUVdxN.x, -dUVdxN.y);
        float2 dFUVdy = float2(dUVdyN.x, -dUVdyN.y);
        gradient2d fGrad = gradient2d(dFUVdx, dFUVdy);
        float4 folAlb = foliageAlbedoArray.sample(foliageAnisoSampler, folUV, F_MAT_CONIFER, fGrad);
        // Distance coverage preservation keeps distant spruce silhouettes full & lush while staying needle-sharp up close
        float mipBoost = 1.0 + clamp(in.viewDist * 0.0055, 0.0, 1.05);
        float rawAlpha = folAlb.a * mipBoost;
        if (rawAlpha < 0.20) { discard_fragment(); }
        alpha = clamp((rawAlpha - 0.16) / 0.52, 0.0, 1.0);

        float3 folN = n;
        float folAO = 1.0;
        float folRough = 0.66;
        float detailFade = 1.0 - smoothstep(110.0, 220.0, in.viewDist);
        if (detailFade > 0.01) {
            float3 nRaw = foliageNormalArray.sample(foliageTrilinearSampler, folUV, F_MAT_CONIFER, fGrad).xyz * 2.0 - 1.0;
            float3 tsN = normalize(float3(nRaw.xy, max(0.15, nRaw.z)));
            folN = perturbNormalCotangent(n, tsN, dPdxN, dPdyN, dFUVdx, dFUVdy, 0.72 * detailFade);
            float3 arm = foliageArmArray.sample(foliageTrilinearSampler, folUV, F_MAT_CONIFER, fGrad).rgb;
            folAO = mix(1.0, clamp(arm.r, 0.25, 1.0), 0.58 * detailFade);
            folRough = clamp(arm.g, 0.25, 0.92);
        }

        // Preserve per-branch inner-to-tip sunlit gradient & per-tree hue variety on top of real scanned spruce needles
        float vy = clamp(in.uv.y, 0.0, 1.0);
        float macroVar = 0.86 + 0.28 * fbm3(matPos * 1.4);
        float3 hueTint = float3(1.0 + in.hueShift * 0.12, 1.0 + in.hueShift * 0.08, 1.0 - in.hueShift * 0.10);
        float branchGrad = mix(0.66, 1.24, vy) * macroVar;
        float3 needleLin = folAlb.rgb * hueTint * branchGrad;

        float wrapNdl = clamp((dot(folN, sunD) + 0.42) / 1.42, 0.0, 1.0) * sunVis;
        float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.8) * ao * 0.48 * foliageShadow;
        float3 sssCol = float3(0.18, 0.44, 0.05) * backLit * sunLight;
        float3 halfVec = normalize(sunD + viewDir);
        float needleSpec = pow(max(0.0, dot(folN, halfVec)), mix(28.0, 12.0, folRough)) * (0.04 + 0.05 * (1.0 - folRough)) * ao * sunVis;
        float3 folIBL = evalDiffuseIBL(folN, useAlpineIBL);

        col = needleLin * (folIBL * 1.05 + sunLight * wrapNdl * 0.98) * (ao * folAO) + sssCol + sunLight * needleSpec;
    } else if (matID == 8) {
        // Broadleaf Oak / Maple / Silver Birch: photographic 1K veined leaf spray cards (layered interior & sunlit crown)!
        float2 folUV = float2(in.uv.x, 1.0 - in.uv.y);
        float2 dFUVdx = float2(dUVdxN.x, -dUVdxN.y);
        float2 dFUVdy = float2(dUVdyN.x, -dUVdyN.y);
        gradient2d fGrad = gradient2d(dFUVdx, dFUVdy);

        float4 folAlb = foliageAlbedoArray.sample(foliageAnisoSampler, folUV, F_MAT_DECIDUOUS, fGrad);
        float mipBoost = 1.0 + clamp(in.viewDist * 0.0055, 0.0, 1.05);
        float rawAlpha = folAlb.a * mipBoost;
        if (rawAlpha < 0.20) { discard_fragment(); }
        alpha = clamp((rawAlpha - 0.16) / 0.50, 0.0, 1.0);

        float3 leafCol = in.color.rgb;
        float warmShift = max(0.0, in.hueShift);
        float coolShift = max(0.0, -in.hueShift);
        leafCol = mix(leafCol, leafCol * float3(1.26, 1.10, 0.72), warmShift * 0.62);
        leafCol = mix(leafCol, leafCol * float3(0.80, 0.96, 1.10), coolShift * 0.52);

        float3 folN = n;
        float folAO = 1.0;
        float folRough = 0.52;
        float detailFade = 1.0 - smoothstep(115.0, 230.0, in.viewDist);
        if (detailFade > 0.01) {
            float3 nRaw = foliageNormalArray.sample(foliageTrilinearSampler, folUV, F_MAT_DECIDUOUS, fGrad).xyz * 2.0 - 1.0;
            float3 tsN = normalize(float3(nRaw.xy, max(0.15, nRaw.z)));
            folN = perturbNormalCotangent(n, tsN, dPdxN, dPdyN, dFUVdx, dFUVdy, 0.88 * detailFade);
            float3 arm = foliageArmArray.sample(foliageTrilinearSampler, folUV, F_MAT_DECIDUOUS, fGrad).rgb;
            folAO = mix(1.0, clamp(arm.r, 0.25, 1.0), 0.78 * detailFade);
            folRough = clamp(arm.g, 0.22, 0.92);
        }

        // Preserve bright birch vs rich oak/maple vertex hue while infusing real photographic veins, leaf variation & twigs
        float3 leafLin = srgbToLinear(leafCol);
        float fLuma = dot(folAlb.rgb, float3(0.2126, 0.7152, 0.0722));
        float fDetail = clamp(fLuma / 0.115, 0.42, 1.85);
        float3 fChroma = clamp(folAlb.rgb / max(0.025, fLuma), 0.52, 1.55);
        float isWoodyTwig = smoothstep(0.015, -0.005, folAlb.g - folAlb.r);
        float macroCluster = 0.84 + 0.30 * fbm3(matPos * 1.6);
        // Gently tame hyper-saturated neon lime vertex greens so birch/broadleaf canopies read naturally photographic
        float vLuma = dot(leafLin, float3(0.2126, 0.7152, 0.0722));
        float3 natLeafBase = mix(leafLin, float3(vLuma) * float3(0.90, 1.08, 0.78), 0.20) * 0.88;
        float3 veinedLeaf = natLeafBase * fDetail * mix(float3(1.0), fChroma, 0.56) * macroCluster;
        leafLin = mix(veinedLeaf, folAlb.rgb * 0.92, isWoodyTwig * 0.85);

        float wrapNdl = clamp((dot(folN, sunD) + 0.48) / 1.48, 0.0, 1.0) * sunVis;
        // Thin translucent leaves transmit warm-green sunlight & sky light through the underside when looking up into a crown
        float underMask = smoothstep(0.25, -0.75, folN.y);
        float leafTrans = clamp((dot(-folN, sunD) + 0.35) / 1.35, 0.0, 1.0) * (0.28 + 0.22 * underMask) * sunVis;
        float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.4) * (0.35 + 0.65 * hNorm) * 0.48 * foliageShadow;
        float3 sss = float3(0.24, 0.44, 0.04) * backLit * ao * sunLight;

        float3 halfVec = normalize(sunD + viewDir);
        float spec = pow(max(0.0, dot(folN, halfVec)), mix(38.0, 14.0, folRough)) * (0.04 + 0.09 * (1.0 - folRough)) * ao * sunVis;
        float3 folIBL = mix(
            evalDiffuseIBL(folN, useAlpineIBL),
            evalDiffuseIBL(float3(0.0, 1.0, 0.0), useAlpineIBL) * float3(0.68, 0.88, 0.42),
            0.38 * underMask
        );

        col = leafLin * (folIBL * 1.06 + sunLight * (wrapNdl * 0.98 + leafTrans * 0.65)) * max(ao * folAO, 0.32) + sss + sunLight * spec;
    } else if (matID == 10) {
        // Pinnate Woodland Ferns: crisp serrated botanical leaflets (pinnae) carved via UV!
        float cx = abs(in.uv.x - 0.5) * 2.0;
        float vy = clamp(in.uv.y, 0.0, 1.0);
        float env = sin(clamp(vy, 0.03, 0.98) * 3.14159) * (1.0 - vy * 0.25) + 0.10;
        float pinna = pow(abs(sin((vy - cx * 0.10) * 38.0)), 0.55);
        float fernWidth = max(0.08, env * (0.18 + 0.86 * pinna));
        alpha = smoothstep(fernWidth + 0.055, fernWidth - 0.055, cx);
        if (alpha < 0.20) { discard_fragment(); }

        float frondTex = fbm3(matPos * 3.8);
        float midRib = 1.0 - smoothstep(0.0, 0.09, cx);
        float3 fernCol = in.color.rgb * (0.82 + 0.34 * frondTex);
        fernCol += float3(0.07, 0.11, 0.02) * midRib;
        fernCol += float3(in.hueShift * 0.03, in.hueShift * 0.04, 0.0);

        float wrapNdl = clamp((dot(n, sunD) + 0.45) / 1.45, 0.0, 1.0) * sunVis;
        float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.3) * hNorm * 0.50 * foliageShadow;
        col = srgbToLinear(fernCol) * (skyAmb * 1.02 + sunLight * wrapNdl) * ao + float3(0.22, 0.45, 0.04) * backLit * sunLight;
    } else if (matID == 12) {
        // Tall Alpine Lupine Clusters: palmate green rosettes + spiraling violet/indigo/lavender raceme spires!
        float wrapNdl = clamp((dot(n, sunD) + 0.48) / 1.48, 0.0, 1.0) * sunVis;
        float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.2) * (0.35 + 0.65 * hNorm) * 0.46 * foliageShadow;
        if (flagW > 0.5) {
            float grad = clamp(in.extra.z, 0.0, 1.0); // 0 = lower open florets, 1 = deep apex buds
            float3 deepCol;
            float3 midCol;
            float3 keelCol;
            if (in.hueShift < -0.32) {
                // Rich Mountain Indigo-Blue Lupine
                deepCol = float3(0.18, 0.22, 0.68);
                midCol  = float3(0.32, 0.38, 0.88);
                keelCol = float3(0.76, 0.82, 0.98);
            } else if (in.hueShift < 0.35) {
                // Iconic Royal Violet-Purple Alpine Lupine
                deepCol = float3(0.30, 0.16, 0.66);
                midCol  = float3(0.50, 0.28, 0.88);
                keelCol = float3(0.86, 0.78, 0.98);
            } else if (in.hueShift < 0.74) {
                // Soft Periwinkle-Lavender Lupine
                deepCol = float3(0.36, 0.28, 0.74);
                midCol  = float3(0.62, 0.50, 0.94);
                keelCol = float3(0.94, 0.92, 0.99);
            } else {
                // Wild Rose-Amethyst / Magenta Lupine
                deepCol = float3(0.48, 0.16, 0.56);
                midCol  = float3(0.74, 0.32, 0.76);
                keelCol = float3(0.96, 0.84, 0.94);
            }
            // Preserve vertex creamy-keel accents & deep bud tips encoded in in.color!
            float lumHint = dot(in.color.rgb, float3(0.333));
            float3 petal = mix(deepCol, midCol, smoothstep(0.34, 0.58, lumHint));
            petal = mix(petal, keelCol, smoothstep(0.62, 0.82, lumHint) * (1.0 - grad * 0.65));
            petal = mix(petal, deepCol * 0.86, smoothstep(0.70, 1.0, grad) * 0.55);
            float petalVar = 0.90 + 0.18 * vnoise3(matPos * 14.0);
            float3 petalLin = srgbToLinear(petal * petalVar);
            float3 sss = srgbToLinear(midCol) * backLit * 0.85 * sunLight;
            col = petalLin * (skyAmb * 1.05 + sunLight * wrapNdl * 0.96) + sss;
        } else {
            // Lupine palmate compound foliage & stems (slightly cool silvery-emerald alpine green)
            float3 leaf = in.color.rgb * (0.86 + 0.26 * vnoise3(matPos * 8.0));
            float rootAO = 0.56 + 0.48 * smoothstep(0.0, 0.45, hNorm);
            col = srgbToLinear(leaf) * (skyAmb * 0.96 + sunLight * wrapNdl) * rootAO + float3(0.15, 0.34, 0.04) * backLit * 0.65 * sunLight;
        }
    } else if (matID == 13) {
        // Sweeping Mixed Alpine Wildflower Patches (Indian Paintbrush, Golden Arnica, Daisies, Gentians & Fireweed!)
        float wrapNdl = clamp((dot(n, sunD) + 0.50) / 1.50, 0.0, 1.0) * sunVis;
        float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.2) * 0.42 * foliageShadow;
        if (flagW > 1.5) {
            // Warm golden/amber pollen center disk
            float3 center = in.color.rgb * (0.92 + 0.16 * vnoise3(matPos * 16.0));
            col = srgbToLinear(center) * (skyAmb + sunLight * wrapNdl * 0.96);
        } else if (flagW > 0.5) {
            float role = in.extra.z; // 0 = primary patch bloom, 0.5 = companion bloom, 1.0 = white/cream accent
            float3 primary;
            float3 companion;
            float3 accent = float3(0.98, 0.98, 0.95); // crisp mountain daisy / edelweiss white
            if (in.hueShift < -0.45) {
                // Coral-Scarlet Indian Paintbrush + Sunny Golden Arnica
                primary   = float3(0.94, 0.26, 0.18);
                companion = float3(0.98, 0.82, 0.16);
            } else if (in.hueShift < 0.05) {
                // Golden Buttercup / Arnica + Crisp White Oxeye Daisies
                primary   = float3(0.99, 0.84, 0.18);
                companion = float3(0.98, 0.97, 0.93);
                accent    = float3(0.96, 0.62, 0.14); // warm calendula/orange hawkweed accent
            } else if (in.hueShift < 0.55) {
                // Deep Cobalt Alpine Gentian + Soft Lavender Asters
                primary   = float3(0.20, 0.44, 0.96);
                companion = float3(0.66, 0.48, 0.95);
            } else {
                // Wild Rose-Pink Fireweed / Alpenrose + Creamy Mountain Yarrow
                primary   = float3(0.92, 0.34, 0.62);
                companion = float3(0.98, 0.92, 0.72);
            }
            float3 petal = (role > 0.75) ? accent : ((role > 0.25) ? companion : primary);
            float tex = 0.90 + 0.18 * vnoise3(matPos * 14.0);
            float3 petalLin = srgbToLinear(petal * tex);
            col = petalLin * (skyAmb * 1.06 + sunLight * wrapNdl * 0.96) + petalLin * backLit * 0.65 * sunLight;
        } else {
            // Flower stalks & basal meadow leaves
            float3 stalk = in.color.rgb;
            float rootAO = 0.54 + 0.50 * smoothstep(0.0, 0.55, hNorm);
            col = srgbToLinear(stalk) * (skyAmb * 0.94 + sunLight * wrapNdl) * rootAO + float3(0.18, 0.40, 0.04) * backLit * 0.55 * sunLight;
        }
    } else if (matID == 14) {
        // Multi-Stemmed Woody Alpine & Woodland Shrubs with photographic 1K fine-leaf PBR spray maps!
        float2 folUV = float2(in.uv.x, 1.0 - in.uv.y);
        float2 dFUVdx = float2(dUVdxN.x, -dUVdxN.y);
        float2 dFUVdy = float2(dUVdyN.x, -dUVdyN.y);
        gradient2d fGrad = gradient2d(dFUVdx, dFUVdy);
        float4 folAlb = foliageAlbedoArray.sample(foliageAnisoSampler, folUV, F_MAT_SHRUB, fGrad);
        float mipBoost = 1.0 + clamp(in.viewDist * 0.006, 0.0, 1.10);
        float rawAlpha = folAlb.a * mipBoost;
        if (rawAlpha < 0.20) { discard_fragment(); }
        alpha = clamp((rawAlpha - 0.16) / 0.50, 0.0, 1.0);

        float3 folN = n;
        float folAO = 1.0;
        float folRough = 0.56;
        float detailFade = 1.0 - smoothstep(85.0, 180.0, in.viewDist);
        if (detailFade > 0.01) {
            float3 nRaw = foliageNormalArray.sample(foliageTrilinearSampler, folUV, F_MAT_SHRUB, fGrad).xyz * 2.0 - 1.0;
            float3 tsN = normalize(float3(nRaw.xy, max(0.15, nRaw.z)));
            folN = perturbNormalCotangent(n, tsN, dPdxN, dPdyN, dFUVdx, dFUVdy, 0.72 * detailFade);
            float3 arm = foliageArmArray.sample(foliageTrilinearSampler, folUV, F_MAT_SHRUB, fGrad).rgb;
            folAO = mix(1.0, clamp(arm.r, 0.28, 1.0), 0.58 * detailFade);
            folRough = clamp(arm.g, 0.24, 0.92);
        }

        float shrubTex = fbm3(matPos * 3.2);
        float3 leafCol = in.color.rgb;
        if (in.hueShift < -0.30) {
            // Cool Evergreen Alpine Juniper / Mountain Boxwood
            leafCol = mix(float3(0.11, 0.28, 0.15), float3(0.20, 0.39, 0.21), clamp(hNorm * 0.7 + shrubTex * 0.3, 0.0, 1.0));
        } else if (in.hueShift < 0.38) {
            // Lush Bilberry / Wild Berry Bush (warm sunlit olive-emerald + occasional subtle bronze tip)
            leafCol = mix(float3(0.15, 0.34, 0.11), float3(0.34, 0.48, 0.15), clamp(hNorm * 0.65 + shrubTex * 0.35, 0.0, 1.0));
            if (in.hueShift > 0.12) {
                leafCol = mix(leafCol, float3(0.46, 0.34, 0.14), smoothstep(0.68, 0.96, hNorm) * 0.32);
            }
        } else {
            // Silvery-Sage Mountain Willow / Alpenrose Shrub
            leafCol = mix(float3(0.18, 0.33, 0.19), float3(0.32, 0.45, 0.27), clamp(hNorm * 0.65 + shrubTex * 0.35, 0.0, 1.0));
        }

        float fLuma = dot(folAlb.rgb, float3(0.2126, 0.7152, 0.0722));
        float fDetail = clamp(fLuma / 0.115, 0.46, 1.80);
        float3 fChroma = clamp(folAlb.rgb / max(0.025, fLuma), 0.58, 1.50);
        float isWoodyTwig = smoothstep(0.015, -0.005, folAlb.g - folAlb.r);
        float3 leafLin = srgbToLinear(leafCol) * fDetail * mix(float3(1.0), fChroma, 0.48) * (0.86 + 0.28 * shrubTex);
        leafLin = mix(leafLin, folAlb.rgb * 0.92, isWoodyTwig * 0.85);

        float wrapNdl = clamp((dot(folN, sunD) + 0.46) / 1.46, 0.0, 1.0) * sunVis;
        float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.5) * (0.30 + 0.70 * hNorm) * 0.44 * foliageShadow;
        float3 sss = float3(0.20, 0.38, 0.04) * backLit * ao * sunLight;
        float3 halfVec = normalize(sunD + viewDir);
        float spec = pow(max(0.0, dot(folN, halfVec)), mix(34.0, 14.0, folRough)) * (0.03 + 0.07 * (1.0 - folRough)) * ao * sunVis;
        float3 folIBL = evalDiffuseIBL(folN, useAlpineIBL);
        col = leafLin * (folIBL * 1.02 + sunLight * wrapNdl * 0.98) * max(ao * folAO, 0.34) + sss + sunLight * spec;
    } else if (matID == 15) {
        // Low Spreading Ground Cover (Alpine Heath, Creeping Juniper & Woodland Thyme Cushion!)
        float sprigShade = 1.0;
        float isWood = 0.0;
        float tipMask = 0.0;
        alpha = evalHeathSprig(in.uv, sprigShade, isWood, tipMask);
        if (alpha < 0.20) { discard_fragment(); }

        float macroHarmony = fbm2(matPos.xz * 0.026);
        float microTex = vnoise3(matPos * 10.0);
        float3 baseCol;
        if (in.hueShift < -0.32) {
            // Deep Evergreen Creeping Juniper / Bearberry Mat
            baseCol = mix(float3(0.12, 0.27, 0.14), float3(0.22, 0.38, 0.18), tipMask);
        } else if (in.hueShift < 0.36) {
            // Warm Olive-Bronze Alpine Heather (subtle muted heather-rose tips!)
            baseCol = mix(float3(0.19, 0.30, 0.13), float3(0.34, 0.40, 0.17), tipMask);
            float heathFlush = smoothstep(0.62, 0.96, tipMask) * smoothstep(0.0, 0.36, in.hueShift);
            baseCol = mix(baseCol, float3(0.56, 0.34, 0.48), heathFlush * 0.42);
        } else {
            // Lush Mossy Woodland Thyme / Bilberry Ground Cushion
            baseCol = mix(float3(0.15, 0.33, 0.13), float3(0.29, 0.46, 0.17), tipMask);
        }
        baseCol = mix(baseCol, baseCol * float3(1.12, 1.04, 0.86), macroHarmony * 0.35);
        baseCol *= sprigShade * (0.86 + 0.28 * microTex);
        if (isWood > 0.5) {
            baseCol = float3(0.24, 0.18, 0.12);
        }

        float wrapNdl = clamp((dot(n, sunD) + 0.48) / 1.48, 0.0, 1.0) * sunVis;
        float rootAO = 0.64 + 0.38 * smoothstep(0.0, 0.65, hNorm);
        float coverAO = clamp(rootAO * (0.78 + 0.24 * ao), 0.56, 1.05);
        float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.4) * hNorm * 0.36 * rawShadow;
        col = srgbToLinear(baseCol) * (skyAmb * 1.02 + sunLight * wrapNdl) * coverAO + float3(0.18, 0.32, 0.04) * backLit * sunLight;
    } else if (matID == 16) {
        // Weathered Water-Worn Alpine Granite River & Tarn Boulders (wet splash base with Specular IBL + mossy flanks!)
        float rockMacro = fbm3(matPos * 1.45);
        float rockFine  = vnoise3(matPos * 7.5);
        float3 darkGneiss  = float3(0.24, 0.26, 0.29);
        float3 paleGranite = isAlpine ? float3(0.62, 0.62, 0.60) : float3(0.55, 0.52, 0.47);
        float tone = clamp(rockMacro * 0.65 + rockFine * 0.35 + in.hueShift * 0.14, 0.0, 1.0);
        float3 stone = mix(darkGneiss, paleGranite, tone);

        // Damp waterline splash darkening & glossy wet rock sheen near the base
        float wetZone = 1.0 - smoothstep(0.18, 0.42 + rockMacro * 0.14, hNorm);
        stone = mix(stone, stone * float3(0.48, 0.52, 0.54), wetZone * 0.80);

        // Subtle fine frothy splash collar right at the waterline where rushing water laps the boulder
        float splashRing = (1.0 - smoothstep(0.10, 0.22, hNorm)) * smoothstep(0.46, 0.78, rockFine);
        stone = mix(stone, float3(0.86, 0.92, 0.96), splashRing * 0.36);

        // Velvety damp river moss clinging to sheltered upward mid-flanks just above the splash line
        float mossMask = smoothstep(0.24, 0.46, hNorm) * (1.0 - smoothstep(0.60, 0.86, hNorm))
                       * smoothstep(0.36, 0.72, n.y) * smoothstep(0.36, 0.68, rockMacro);
        stone = mix(stone, float3(0.15, 0.34, 0.13), mossMask * 0.72);

        // Subtle dry alpine lichen speckle on sunlit crown
        float lichen = smoothstep(0.68, 0.92, hNorm) * smoothstep(0.55, 0.82, rockFine) * smoothstep(0.45, 0.80, n.y);
        stone = mix(stone, float3(0.44, 0.48, 0.34), lichen * 0.32);

        // Triplanar 1K fractured granite PBR detail on boulders (zero UV stretching at any rock angle!)
        TriplanarPBRSample pbrBoulder = sampleWorldPBRTriplanar(
            worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_ROCK,
            matPos, dPdxN, dPdyN, n, 0.42
        );
        float bLuma = dot(pbrBoulder.albedo, float3(0.2126, 0.7152, 0.0722));
        float bDetail = clamp(bLuma / 0.155, 0.52, 1.58);
        float3 boulderGranite = mix(float3(bLuma) * (isAlpine ? float3(0.94, 0.97, 1.04) : float3(0.98, 0.95, 0.90)), pbrBoulder.albedo, 0.45);
        float3 stoneLin = srgbToLinear(stone);
        float dryRockMask = (1.0 - mossMask * 0.65) * (1.0 - splashRing * 0.75);
        stoneLin = mix(stoneLin, mix(stoneLin * bDetail, boulderGranite * mix(1.0, 0.42, wetZone * 0.75), 0.48), dryRockMask * 0.80);

        float3 boulderN = normalize(n + pbrBoulder.worldNormalDelta * (0.72 * (1.0 - mossMask * 0.50)));
        float boulderAO = ao * mix(1.0, pbrBoulder.ao, 0.50);
        float ndl = max(0.0, dot(boulderN, sunD)) * sunVis;
        float3 halfVec = normalize(sunD + viewDir);
        float wetSpec = pow(max(0.0, dot(boulderN, halfVec)), 48.0) * wetZone * 0.55 * sunVis;
        float3 wetRefl = float3(0.0);
        if (wetZone > 0.02) {
            float ndvW = clamp(dot(boulderN, viewDir), 0.04, 1.0);
            float fresW = 0.03 + 0.48 * pow(1.0 - ndvW, 4.2);
            wetRefl = evalSpecularIBL(reflect(-viewDir, boulderN), 0.18, sunD, useAlpineIBL) * (fresW * wetZone * mix(0.48, 1.0, rawShadow));
        }
        float3 boulderIBL = evalDiffuseIBL(boulderN, useAlpineIBL);
        col = stoneLin * (boulderIBL + sunLight * ndl * 0.96) * boulderAO + sunLight * wetSpec + wetRefl;
    } else {
        // Fine 3D Swaying Meadow Grass Blades, Golden Seed-Head Plumes & Tiny Roadside Blossoms (matID == 11)
        // Subtle V-fold midrib normal twist across blade width gives fine blades crisp 3D highlights!
        float bladeFold = (in.uv.x - 0.5) * 0.55;
        float3 bladeN = normalize(n + float3(-n.z * bladeFold, 0.0, n.x * bladeFold));
        float wrapNdl = clamp((dot(bladeN, sunD) + 0.52) / 1.52, 0.0, 1.0) * sunVis;

        if (flagW > 1.5) {
            // Feathered golden-wheat / oat grass seed-head plume with luminous HDR backlit glow!
            float plumeTex = 0.86 + 0.28 * vnoise3(matPos * 18.0);
            float3 plume = mix(float3(0.62, 0.53, 0.26), float3(0.86, 0.76, 0.44), smoothstep(0.15, 0.95, in.uv.y)) * plumeTex;
            float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.2) * 0.76 * rawShadow;
            col = srgbToLinear(plume) * (skyAmb + sunLight * wrapNdl) + float3(0.56, 0.42, 0.08) * backLit * sunLight;
        } else if (flagW > 0.5) {
            float3 petal = in.color.rgb;
            if (isAlpine) {
                if (in.hueShift > 0.35) {
                    petal = float3(0.24, 0.46, 0.96); // vivid alpine gentian blue
                } else if (in.hueShift < -0.35) {
                    petal = float3(0.98, 0.84, 0.20); // golden alpine arnica
                } else {
                    petal = float3(0.97, 0.98, 0.95); // crisp white edelweiss
                }
            } else if (in.hueShift > 0.45) {
                petal = mix(petal, float3(0.84, 0.78, 0.98), 0.75);
            }
            col = srgbToLinear(petal) * (skyAmb + sunLight * wrapNdl * 0.96);
        } else {
            // Harmonize 3D blade hue with underlying world-space meadow macro patches for seamless terrain fusion
            float meadowMacro = fbm2(matPos.xz * (isAlpine ? 0.025 : 0.028));
            float3 blade = in.color.rgb;
            float warmTint = clamp(in.hueShift * 0.38 + meadowMacro * 0.55, 0.0, 1.0);
            blade = mix(blade, blade * float3(1.24, 1.06, 0.72), warmTint * 0.50);
            // Crisp longitudinal blade-vein contrast
            float midRib = 1.0 - abs(in.uv.x - 0.5) * 2.0;
            blade *= (0.92 + 0.14 * midRib);
            float rootAO = 0.38 + 0.66 * smoothstep(0.0, 0.66, hNorm);
            float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.2) * hNorm * 0.56 * rawShadow;
            float3 tipSun = float3(0.24, 0.42, 0.04) * backLit * sunLight;
            col = srgbToLinear(blade) * (skyAmb * 0.90 + sunLight * wrapNdl * 1.02) * rootAO + tipSun;
        }
    }

    // Smooth stochastic + alpha-to-coverage distance dissolve so distant trees/ferns/grass never pop in!
    float fade = clamp(in.distFade, 0.0, 1.0);
    if (fade <= 0.004) { discard_fragment(); }
    if (fade < 0.995) {
        float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
        if (alpha * fade < ign * 0.86 + 0.06) {
            discard_fragment();
        }
        alpha *= fade;
    }

    col = isSkyIslands
        ? skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, skyWeather)
        : (isAlpine
            ? alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD)
            : naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, style == 2, u.riverFloorProfile, u.cameraPos.w, in.clipPos.xy));
    SceneFragOut out;
    out.color = float4(col, alpha);
    out.waterMask = 0.0;
    return out;
}
