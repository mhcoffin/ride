// MARK: - World Geometry Pass

// Sky Island rock clusters store their canonical attachment point in RGB.
// A single scale per cluster keeps every face and tuft welded through the fade.
float3 worldVertexPosition(VertexIn in, constant RideUniforms& u) {
    if (u.forwardDir.w == 3.0 && in.extra.x == 7.0 && in.color.a < 0.0) {
        float d = distance(in.color.xyz + u.modelMatrix[3].xyz, u.cameraPos.xyz);
        return mix(in.position, in.color.xyz, smoothstep(18.0, 38.0, d));
    }
    return in.position;
}

vertex WorldOut worldVertex(VertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
    WorldOut out;
    // Instantly hide overhead crossbeam section gates when Road Sign mode is active (preserving low roadside rails!)
    if (u.markerParams.x < 0.5 && int(round(in.extra.x)) == 2 && in.extra.y > 1.0) {
        out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
        out.worldPos = float3(0);
        out.localPos = float3(0);
        out.worldNormal = float3(0, 1, 0);
        out.localNormal = float3(0, 1, 0);
        out.color = float4(0);
        out.uv = float2(0);
        out.extra = float4(0);
        out.viewDist = 1e6;
        return out;
    }
    float3 local = worldVertexPosition(in, u);
    float4 worldPos = u.modelMatrix * float4(local, 1.0);
    out.worldPos = worldPos.xyz;
    out.localPos = local;
    out.worldNormal = normalize((u.modelMatrix * float4(in.normal, 0.0)).xyz);
    out.localNormal = normalize(in.normal);
    out.clipPos = u.viewProjection * worldPos;
    out.color = in.color;
    out.uv = in.uv;
    out.extra = in.extra;
    out.viewDist = length(worldPos.xyz - u.cameraPos.xyz);
    return out;
}

// MARK: - Bundled Photographic World PBR Texture Array Helpers

constant uint W_MAT_ASPHALT = 0u;
constant uint W_MAT_GRAVEL  = 1u;
constant uint W_MAT_GRASS   = 2u;
constant uint W_MAT_ROCK    = 3u;
constant uint W_MAT_SNOW    = 4u;
constant uint W_MAT_BARK    = 5u;
constant uint W_MAT_MASONRY = 6u;

constant uint F_MAT_CONIFER   = 0u;
constant uint F_MAT_DECIDUOUS = 1u;
constant uint F_MAT_SHRUB     = 2u;

constexpr sampler worldPBRSampler(
    address::repeat,
    filter::linear,
    mip_filter::linear,
    max_anisotropy(4)
);

constexpr sampler worldPBRTrilinearSampler(
    address::repeat,
    filter::linear,
    mip_filter::linear
);

constexpr sampler foliageAnisoSampler(
    address::clamp_to_edge,
    filter::linear,
    mip_filter::linear,
    max_anisotropy(4)
);

constexpr sampler foliageTrilinearSampler(
    address::clamp_to_edge,
    filter::linear,
    mip_filter::linear
);

struct WorldPBRSample {
    float3 albedo;    // Linear RGB (hardware sRGB decoded from .rgba8Unorm_srgb)
    float3 normalTS;  // Tangent-space OpenGL normal in [-1, 1]
    float ao;         // ARM.r
    float roughness;  // ARM.g
};

inline float2 rot2D(float2 v, float c, float s) {
    return float2(c * v.x - s * v.y, s * v.x + c * v.y);
}

inline WorldPBRSample sampleWorldPBRGrad(
    texture2d_array<float> albedoArray,
    texture2d_array<float> normalArray,
    texture2d_array<float> armArray,
    uint slice,
    float2 uv,
    float2 dUVdx,
    float2 dUVdy,
    bool useAniso = true
) {
    WorldPBRSample s;
    gradient2d grad = gradient2d(dUVdx, dUVdy);
    if (useAniso) {
        s.albedo = albedoArray.sample(worldPBRSampler, uv, slice, grad).rgb;
        float3 nRaw = normalArray.sample(worldPBRSampler, uv, slice, grad).xyz * 2.0 - 1.0;
        s.normalTS = normalize(float3(nRaw.xy, max(0.15, nRaw.z)));
    } else {
        s.albedo = albedoArray.sample(worldPBRTrilinearSampler, uv, slice, grad).rgb;
        float3 nRaw = normalArray.sample(worldPBRTrilinearSampler, uv, slice, grad).xyz * 2.0 - 1.0;
        s.normalTS = normalize(float3(nRaw.xy, max(0.15, nRaw.z)));
    }
    float3 arm = armArray.sample(worldPBRTrilinearSampler, uv, slice, grad).rgb;
    s.ao = clamp(arm.r, 0.15, 1.0);
    s.roughness = clamp(arm.g, 0.08, 1.0);
    return s;
}

// Dual-octave rotated anti-tiling PBR lookup (explicit gradients -> zero tiling repetition, zero mip seams, skips zero-weight octave)
inline WorldPBRSample sampleWorldPBRNoTile(
    texture2d_array<float> albedoArray,
    texture2d_array<float> normalArray,
    texture2d_array<float> armArray,
    uint slice,
    float2 uv,
    float2 dUVdx,
    float2 dUVdy,
    float blendNoise,
    bool useAniso = true
) {
    float w = smoothstep(0.28, 0.72, blendNoise);
    if (w <= 0.01) {
        return sampleWorldPBRGrad(albedoArray, normalArray, armArray, slice, uv, dUVdx, dUVdy, useAniso);
    }
    // 37-degree irrational-scale second octave eliminates visible repetition on long roads & wide meadows
    constexpr float c37 = 0.7986355;
    constexpr float s37 = 0.6018150;
    constexpr float scaleB = 0.59;
    float2 uvB = rot2D(uv * scaleB, c37, s37) + float2(0.37, 0.71);
    float2 dBdx = rot2D(dUVdx * scaleB, c37, s37);
    float2 dBdy = rot2D(dUVdy * scaleB, c37, s37);
    WorldPBRSample b = sampleWorldPBRGrad(albedoArray, normalArray, armArray, slice, uvB, dBdx, dBdy, useAniso);
    // Un-rotate octave B tangent-space XY normal back into primary UV tangent frame
    float2 nBxy = rot2D(b.normalTS.xy, c37, s37);
    b.normalTS = normalize(float3(nBxy, b.normalTS.z));
    if (w >= 0.99) {
        return b;
    }
    WorldPBRSample a = sampleWorldPBRGrad(albedoArray, normalArray, armArray, slice, uv, dUVdx, dUVdy, useAniso);
    WorldPBRSample out;
    out.albedo = mix(a.albedo, b.albedo, w);
    out.normalTS = normalize(mix(a.normalTS, b.normalTS, w));
    out.ao = mix(a.ao, b.ao, w);
    out.roughness = mix(a.roughness, b.roughness, w);
    return out;
}

// Perturb a mostly-horizontal road/ground normal using an OpenGL tangent-space normal sampled from uv = wp.xz * scale
inline float3 perturbHorizontalNormal(float3 baseN, float3 tsN, float strength) {
    if (strength <= 0.001) { return baseN; }
    float3 tRaw = float3(1.0, 0.0, 0.0) - baseN * baseN.x;
    float tLenSq = dot(tRaw, tRaw);
    float3 T = (tLenSq > 1e-6) ? (tRaw * rsqrt(tLenSq)) : normalize(cross(float3(0.0, 0.0, 1.0), baseN));
    float3 B = normalize(cross(baseN, T)); // points along -Z = -V = OpenGL +Y
    float3 nWorld = T * (tsN.x * strength) + B * (tsN.y * strength) + baseN * mix(1.0, max(0.15, tsN.z), strength);
    return normalize(nWorld);
}

// Exact screen-space Jacobian cotangent frame for OpenGL tangent-space normal maps (+X = +U, +Y = -V, +Z = +N).
// Automatically handles arbitrary orientations, cylindrical tubes/branches, and mirrored UVs with zero NaN risk.
inline float3 perturbNormalCotangent(
    float3 baseN,
    float3 tsN,
    float3 dPdx,
    float3 dPdy,
    float2 dUVdx,
    float2 dUVdy,
    float strength
) {
    if (strength <= 0.001) { return baseN; }
    float det = dUVdx.x * dUVdy.y - dUVdx.y * dUVdy.x;
    if (abs(det) < 1e-10) { return baseN; }
    float invDet = 1.0 / det;
    // dP/du along +U, dP/dv along +V; OpenGL +Y bitangent points along -V
    float3 tRaw = (dPdx * dUVdy.y - dPdy * dUVdx.y) * invDet;
    float3 bRaw = (dPdx * dUVdy.x - dPdy * dUVdx.x) * invDet; // = -dP/dv = +(-V)
    tRaw -= baseN * dot(tRaw, baseN);
    bRaw -= baseN * dot(bRaw, baseN);
    float tLenSq = dot(tRaw, tRaw);
    float bLenSq = dot(bRaw, bRaw);
    if (tLenSq < 1e-10 || bLenSq < 1e-10) { return baseN; }
    float3 T = tRaw * rsqrt(tLenSq);
    float3 B = bRaw * rsqrt(bLenSq);
    float3 nWorld = T * (tsN.x * strength) + B * (tsN.y * strength) + baseN * mix(1.0, max(0.15, tsN.z), strength);
    return normalize(nWorld);
}

// Derivative-safe world-space triplanar PBR sampler (skips negligible planes via explicit gradients!)
struct TriplanarPBRSample {
    float3 albedo;
    float3 worldNormalDelta;
    float ao;
    float roughness;
};

inline TriplanarPBRSample sampleWorldPBRTriplanar(
    texture2d_array<float> albedoArray,
    texture2d_array<float> normalArray,
    texture2d_array<float> armArray,
    uint slice,
    float3 worldPos,
    float3 dPdx,
    float3 dPdy,
    float3 baseN,
    float scale
) {
    float3 w = pow(abs(baseN), 4.0);
    w = max(w - 0.04, float3(0.0));
    w /= max(1e-5, w.x + w.y + w.z);
    float3 p = worldPos * scale;
    float3 dx = dPdx * scale;
    float3 dy = dPdy * scale;

    TriplanarPBRSample out;
    out.albedo = float3(0.0);
    out.worldNormalDelta = float3(0.0);
    out.ao = 0.0;
    out.roughness = 0.0;

    if (w.x > 0.0) {
        WorldPBRSample sx = sampleWorldPBRGrad(albedoArray, normalArray, armArray, slice, float2(p.z, -p.y), float2(dx.z, -dx.y), float2(dy.z, -dy.y), false);
        out.albedo += sx.albedo * w.x;
        out.ao += sx.ao * w.x;
        out.roughness += sx.roughness * w.x;
        out.worldNormalDelta += float3(0.0, sx.normalTS.y, sx.normalTS.x) * w.x;
    }
    if (w.y > 0.0) {
        WorldPBRSample sy = sampleWorldPBRGrad(albedoArray, normalArray, armArray, slice, float2(p.x,  p.z), float2(dx.x,  dx.z), float2(dy.x,  dy.z), false);
        out.albedo += sy.albedo * w.y;
        out.ao += sy.ao * w.y;
        out.roughness += sy.roughness * w.y;
        out.worldNormalDelta += float3(sy.normalTS.x, 0.0, -sy.normalTS.y) * w.y;
    }
    if (w.z > 0.0) {
        WorldPBRSample sz = sampleWorldPBRGrad(albedoArray, normalArray, armArray, slice, float2(p.x, -p.y), float2(dx.x, -dx.y), float2(dy.x, -dy.y), false);
        out.albedo += sz.albedo * w.z;
        out.ao += sz.ao * w.z;
        out.roughness += sz.roughness * w.z;
        out.worldNormalDelta += float3(sz.normalTS.x, sz.normalTS.y, 0.0) * w.z;
    }
    return out;
}
