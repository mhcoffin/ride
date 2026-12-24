// Single-cascade 9-tap Poisson-disk PCF lookup on depth2d_array<float>.
// Outputs shadow [0..1] and border coverage [0..1] for seamless cross-cascade handoff & horizon fade.
float sampleShadowCascade(
    float3 worldPos,
    float3 worldNormal,
    float3 sunD,
    float4x4 lightVP,
    depth2d_array<float> shadowMap,
    uint sliceIdx,
    float normalOffset,
    float depthBiasBase,
    float pcfRadius,
    thread float& outCoverage
) {
    constexpr sampler shadowSampler(
        coord::normalized,
        filter::linear,
        address::clamp_to_edge,
        compare_func::less_equal
    );

    float mapWidth = max(1.0, float(shadowMap.get_width()));
    float mapHeight = max(1.0, float(shadowMap.get_height()));
    // Scale receiver normal & depth bias proportionally when rendering lower-resolution shadow maps (e.g. 1024px in Balanced/Quiet)
    // so sloped terrain and foliage stay acne-free while keeping 2048px High mode bit-for-bit unchanged (texelScale == 1.0).
    float texelScale = 2048.0 / mapWidth;

    float ndl = max(0.0, dot(worldNormal, sunD));
    float3 biasedPos = worldPos + worldNormal * (normalOffset * texelScale * (1.0 - 0.55 * ndl));
    float4 lightClip = lightVP * float4(biasedPos, 1.0);
    float3 ndc = lightClip.xyz / max(lightClip.w, 1e-5);

    float2 uv = float2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
    float edgeDist = min(min(uv.x, 1.0 - uv.x), min(uv.y, 1.0 - uv.y));
    if (edgeDist <= 0.004 || ndc.z <= 0.0002 || ndc.z >= 0.9998) {
        outCoverage = 0.0;
        return 1.0;
    }

    outCoverage = smoothstep(0.004, 0.14, edgeDist);

    float2 texel = float2(1.0 / mapWidth, 1.0 / mapHeight);
    float scaledBias = depthBiasBase * texelScale;
    float depthRef = ndc.z - (scaledBias + scaledBias * 2.8 * (1.0 - ndl));

    const float2 poisson[9] = {
        float2( 0.000,  0.000),
        float2(-0.620, -0.340),
        float2( 0.580, -0.420),
        float2(-0.360,  0.640),
        float2( 0.440,  0.580),
        float2(-0.920,  0.140),
        float2( 0.900, -0.060),
        float2( 0.080, -0.880),
        float2(-0.120,  0.920)
    };

    float sum = 0.0;
    for (int i = 0; i < 9; i++) {
        sum += shadowMap.sample_compare(shadowSampler, uv + poisson[i] * texel * pcfRadius, sliceIdx, depthRef);
    }
    return sum * (1.0 / 9.0);
}

// 3-Cascade Directional Sun Shadow Map lookup with projection-aware cascade handoff & smooth split blending:
// - Cascade 0 (Near Hero, ~2.15 cm/texel): razor-sharp bike spokes, limbs, road signs & roadside detail (0..32m)
// - Cascade 1 (Mid Valley, ~7.8 cm/texel): crisp forest canopies, stone bridges, wildlife & dinosaurs (32..132m)
// - Cascade 2 (Far Mountains, ~24.4 cm/texel): dramatic alpine peaks & valley ridges out to ~445m!
float sampleShadow(
    float3 worldPos,
    float3 worldNormal,
    float3 sunD,
    float viewDist,
    constant RideUniforms& u,
    depth2d_array<float> shadowMap,
    float baseNormalOffset
) {
    float split0 = u.shadowCascadeParams.x;
    float split1 = u.shadowCascadeParams.y;
    float split2 = u.shadowCascadeParams.z;
    if (viewDist >= split2) {
        return 1.0;
    }

    if (viewDist < split0) {
        float cov0 = 0.0;
        float s0 = sampleShadowCascade(worldPos, worldNormal, sunD, u.shadowLightVP0, shadowMap, 0u, baseNormalOffset * 0.38, 0.00014, 1.55, cov0);
        float w0 = cov0 * (1.0 - smoothstep(split0 * 0.78, split0, viewDist));
        if (w0 >= 0.998) {
            return s0;
        }
        float cov1 = 0.0;
        float s1 = sampleShadowCascade(worldPos, worldNormal, sunD, u.shadowLightVP1, shadowMap, 1u, baseNormalOffset * 1.15, 0.00020, 1.65, cov1);
        float sFallback = s1;
        if (cov1 < 0.998) {
            float cov2 = 0.0;
            float s2 = sampleShadowCascade(worldPos, worldNormal, sunD, u.shadowLightVP2, shadowMap, 2u, baseNormalOffset * 3.20, 0.00028, 1.80, cov2);
            sFallback = mix(mix(1.0, s2, cov2), s1, cov1);
        }
        return mix(sFallback, s0, w0);
    }

    if (viewDist < split1) {
        float cov1 = 0.0;
        float s1 = sampleShadowCascade(worldPos, worldNormal, sunD, u.shadowLightVP1, shadowMap, 1u, baseNormalOffset * 1.15, 0.00020, 1.65, cov1);
        float w1 = cov1 * (1.0 - smoothstep(split1 * 0.80, split1, viewDist));
        if (w1 >= 0.998) {
            return s1;
        }
        float cov2 = 0.0;
        float s2 = sampleShadowCascade(worldPos, worldNormal, sunD, u.shadowLightVP2, shadowMap, 2u, baseNormalOffset * 3.20, 0.00028, 1.80, cov2);
        float s2Faded = mix(1.0, s2, cov2);
        return mix(s2Faded, s1, w1);
    }

    float cov2 = 0.0;
    float s2 = sampleShadowCascade(worldPos, worldNormal, sunD, u.shadowLightVP2, shadowMap, 2u, baseNormalOffset * 3.20, 0.00028, 1.80, cov2);
    float distFade2 = 1.0 - smoothstep(split2 * 0.84, split2, viewDist);
    return mix(1.0, s2, cov2 * distFade2);
}

// Soft ambient contact occlusion on the road directly beneath both bicycle tires & the unclipped planted right shoe!
// Eliminates any thin-caster shadow-map gap so the tires & shoe look firmly weighted onto the asphalt.
float bikeContactAO(float roadU, float halfRoad, float distAlongRoad, float riderDist, float unclip, float lean) {
    float dz = distAlongRoad - riderDist;
    if (abs(dz) > 1.45) { return 1.0; }
    float dx = roadU * halfRoad;
    if (abs(dx) > 1.35) { return 1.0; }

    // Rear tire contact patch (dz = -0.59m) & Front tire contact patch (dz = +0.61m)
    float dRear  = length(float2(dx / 0.14, (dz + 0.59) / 0.24));
    float dFront = length(float2(dx / 0.14, (dz - 0.61) / 0.24));
    float rearContact  = exp(-dRear * dRear * 2.1);
    float frontContact = exp(-dFront * dFront * 2.1);

    // Soft diffused bike-frame & rider shadow pool directly under the wheelbase
    float dBelly = length(float2((dx - lean * 0.45) / 0.34, dz / 0.78));
    float bellyAO = exp(-dBelly * dBelly * 1.4) * 0.26;

    // Crisp grounded shoe-sole contact shadow under the unclipped right foot (heel-to-toe centered at dx = +0.41m, dz = +0.01m)
    float shoeContact = 0.0;
    if (unclip > 0.01) {
        float dShoeTight = length(float2((dx - 0.41) / 0.085, (dz - 0.01) / 0.165));
        float dShoeSoft  = length(float2((dx - 0.41) / 0.17,  (dz - 0.01) / 0.25));
        shoeContact = (exp(-dShoeTight * dShoeTight * 2.2) * 0.64 + exp(-dShoeSoft * dShoeSoft * 1.4) * 0.24) * unclip;
    }

    float occ = clamp(max(max(rearContact, frontContact) * 0.62, shoeContact) + bellyAO, 0.0, 0.78);
    return 1.0 - occ;
}
