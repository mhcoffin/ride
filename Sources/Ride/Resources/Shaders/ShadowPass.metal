// MARK: - Directional Sun Shadow Map Pass Shaders

struct ShadowWorldOut {
    float4 clipPos [[position]];
};

vertex ShadowWorldOut shadowWorldVertex(VertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
    ShadowWorldOut out;
    // Never cast bogus shadows from water surfaces (matID == 6) or hidden overhead arches in Road Sign mode
    int matID = int(round(in.extra.x));
    if (matID == 6 || (u.markerParams.x < 0.5 && matID == 2 && in.extra.y > 1.0)) {
        out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
        return out;
    }
    float4 worldPos = u.modelMatrix * float4(worldVertexPosition(in, u), 1.0);
    out.clipPos = u.lightViewProjection * worldPos;
    return out;
}

struct ShadowNatureOut {
    float4 clipPos [[position]];
    float2 uv;
    float4 extra;
};

vertex ShadowNatureOut shadowNatureVertex(
    VertexIn in [[stage_in]],
    constant RideUniforms& u [[buffer(1)]],
    const device NatureInstance* instances [[buffer(2)]],
    uint iid [[instance_id]]
) {
    NatureInstance inst = instances[iid];
    float3 instPos = inst.positionAndScale.xyz;
    float scale = inst.positionAndScale.w;
    float yaw = inst.params.x;
    float phase = inst.params.z;

    float c = cos(yaw);
    float s = sin(yaw);
    float3 p = in.position * scale;
    int matID = int(round(in.extra.x));
    if (matID == 16) {
        float hueShift = inst.params.y;
        p *= float3(1.0 + hueShift * 0.24, 1.0 - hueShift * 0.16, 1.0 - hueShift * 0.14);
    }
    float3 rotPos = float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c);
    float3 canonPos = instPos + rotPos;
    float3 worldPos = canonPos + u.modelMatrix[3].xyz;

    bool isShrubStem = (matID == 6 && in.extra.w > 1.5);
    float t = u.cameraPos.w;
    if (matID == 10) {
        float tipFactor = clamp(in.extra.w, 0.0, 1.0);
        float gust = sin(t * 1.8 + canonPos.x * 0.20 + phase);
        worldPos.x += gust * 0.07 * scale * tipFactor;
        worldPos.y += cos(t * 2.3 + phase) * 0.03 * scale * tipFactor;
    } else if (matID == 14 || isShrubStem) {
        float tipFactor = clamp(in.extra.y, 0.0, 1.0);
        float gust = sin(t * 1.45 + instPos.x * 0.11 + instPos.z * 0.09 + phase)
                   + 0.30 * sin(t * 3.1 + canonPos.y * 1.4 + phase);
        float amp = 0.045 * scale * tipFactor;
        worldPos.x += gust * amp;
        worldPos.z += gust * amp * 0.55;
    } else if (matID == 7 || matID == 8) {
        float swayW = clamp(in.extra.y * in.extra.w, 0.0, 1.0);
        float breeze = sin(t * 1.15 + instPos.x * 0.09 + instPos.z * 0.07 + phase)
                     + 0.35 * sin(t * 2.6 + canonPos.y * 0.7 + phase);
        worldPos.x += breeze * 0.09 * scale * swayW;
        worldPos.z += breeze * 0.05 * scale * swayW;
    }

    ShadowNatureOut out;
    out.clipPos = u.lightViewProjection * float4(worldPos, 1.0);
    out.uv = in.uv;
    out.extra = in.extra;
    return out;
}

fragment void shadowNatureFragment(
    ShadowNatureOut in [[stage_in]],
    texture2d_array<float> foliageAlbedoArray [[texture(0)]]
) {
    int matID = int(round(in.extra.x));
    float2 folUV = float2(in.uv.x, 1.0 - in.uv.y);
    float2 dFUVdx = dfdx(folUV);
    float2 dFUVdy = dfdy(folUV);
    gradient2d fGrad = gradient2d(dFUVdx, dFUVdy);
    // Mip-aware coverage preservation keeps Cascade 1 shadow density aligned with visible canopy density
    float texelFootprint = max(length(dFUVdx), length(dFUVdy)) * 1024.0;
    float mipApprox = max(0.0, log2(max(1.0, texelFootprint)));
    float shadowBoost = 1.0 + clamp(mipApprox * 0.14, 0.0, 0.85);
    if (matID == 7) {
        // Photographic spruce/fir bough needle shadow cutout
        float a = foliageAlbedoArray.sample(foliageTrilinearSampler, folUV, F_MAT_CONIFER, fGrad).a;
        if (a * shadowBoost < 0.28) { discard_fragment(); }
    } else if (matID == 8 && in.extra.w > 0.5) {
        // Photographic broadleaf/birch leaf spray shadow cutout
        float a = foliageAlbedoArray.sample(foliageTrilinearSampler, folUV, F_MAT_DECIDUOUS, fGrad).a;
        if (a * shadowBoost < 0.28) { discard_fragment(); }
    } else if (matID == 14) {
        // Photographic woody shrub spray shadow cutout
        float a = foliageAlbedoArray.sample(foliageTrilinearSampler, folUV, F_MAT_SHRUB, fGrad).a;
        if (a * shadowBoost < 0.28) { discard_fragment(); }
    } else if (matID == 10) {
        // Pinnate fern frond shadow cutout
        float cx = abs(in.uv.x - 0.5) * 2.0;
        float vy = clamp(in.uv.y, 0.0, 1.0);
        float env = sin(clamp(vy, 0.03, 0.98) * 3.14159) * (1.0 - vy * 0.25) + 0.10;
        float pinna = pow(abs(sin((vy - cx * 0.10) * 38.0)), 0.55);
        float fernWidth = max(0.08, env * (0.18 + 0.86 * pinna));
        if (cx > fernWidth) { discard_fragment(); }
    }
}
