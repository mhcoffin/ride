#include <metal_stdlib>
using namespace metal;

struct RiverValleyFloorProfile {
    float4 originAndStep;
    // Same contiguous scalars as Swift's four column-major float4x4 values.
    float heights[64];
};

struct RideUniforms {
    float4x4 viewProjection;
    float4x4 invViewProjection;
    float4x4 modelMatrix;
    float4x4 lightViewProjection;
    float4x4 shadowLightVP0;
    float4x4 shadowLightVP1;
    float4x4 shadowLightVP2;
    float4 shadowCascadeParams; // x = split0, y = split1, z = split2, w = skyCurrentsProminence (0.5..2.5)
    float4 cameraPos;       // xyz = camera world pos, w = time
    float4 forwardDir;      // xyz = camera forward dir, w = visualStyle (0 = Forest Valley, 1 = Alpine High)
    float4 zoneColor;       // rgb = active PowerZone color, w = powerFraction
    float4 rideParams;      // x = riderDistance, y = speedMS, z = cadenceRPM, w = ergCompliance
    float4 sunDir;          // xyz = normalized sun direction, w = grade
    float4 wildlifeParams;  // x = density (0..1), y = includePrehistoric (0/1), z = riderUnclip (or wildlife mode), w = riderBikeLean (or swingAmp)
    float4 markerParams;    // x = sectionMarkerStyle (0 = roadSign, 1 = overheadGate), y = gateCount, z = riderTAAMask, w = jerseyMode (0 = zone, 1 = customPhoto, 2 = customSolidColor)
    float4 wildlifeLegIK;   // x = frontHipY, y = frontHipZ, z = signedRearHipY (+knee / -hock), w = rearHipZ
    float4 wildlifeGaitParams; // x = walkDuty, y = runDuty, z = runStrideBoost, w = swingAmp
    float4 skyWorkoutParams; // x = workoutEffort [0..1], y = transitionSwell [0..1], z = recoveryCalm [0..1], w = wispPhaseOffset
    float4 skyWeatherFront;  // x = aheadWeatherEffort [0..1], y = frontDistanceMeters, z = frontBandMeters, w = frontIntensity [0..1]
    RiverValleyFloorProfile riverFloorProfile;
};

struct VertexIn {
    float3 position [[attribute(0)]];
    float3 normal   [[attribute(1)]];
    float4 color    [[attribute(2)]];
    float2 uv       [[attribute(3)]];
    float4 extra    [[attribute(4)]];
};

struct WorldOut {
    float4 clipPos [[position]];
    float3 worldPos;
    float3 localPos;
    float3 worldNormal;
    float3 localNormal;
    float4 color;
    float2 uv;
    float4 extra;
    float viewDist;
};

// Dual-target output for main HDR scene pass:
// - color(0): Linear HDR RGB + pure rider TAA alpha (0.0 = rider, 1.0 = non-rider)
// - color(1): Dedicated R8Unorm water mask (0.0 = solid/sky/rider, 0.5 = river, 1.0 = calm tarn)
struct SceneFragOut {
    float4 color     [[color(0)]];
    float  waterMask [[color(1)]];
};

struct NatureInstance {
    float4 positionAndScale; // xyz = world pos, w = scale
    float4 params;           // x = yaw, y = hueShift (-1..1), z = swayPhase, w = courseDist
};

struct NatureOut {
    float4 clipPos [[position]];
    float3 worldPos;
    float3 canonPos;
    float3 localPos;
    float3 worldNormal;
    float4 color;
    float2 uv;
    float4 extra;
    float viewDist;
    float hueShift;
    float distFade;
};

struct SkyOut {
    float4 clipPos [[position]];
    float2 ndc;
};

// MARK: - Helpers

float hash12(float2 p) {
    float3 p3 = fract(float3(p.xyx) * 0.1031);
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.x + p3.y) * p3.z);
}

float hash13(float3 p3) {
    p3 = fract(p3 * 0.1031);
    p3 += dot(p3, p3.zyx + 31.32);
    return fract((p3.x + p3.y) * p3.z);
}

float3 hash33(float3 p3) {
    p3 = fract(p3 * float3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yxz + 33.33);
    return fract((p3.xxy + p3.yxx) * p3.zyx);
}

float2 hash22(float2 p) {
    float3 p3 = fract(float3(p.xyx) * float3(0.1031, 0.1030, 0.0973));
    p3 += dot(p3, p3.yzx + 33.33);
    return fract((p3.xx + p3.yz) * p3.zy);
}

// Returns float4(f1 = dist to nearest cell center, edge = f2 - f1, winHash.x, winHash.y).
// Optional integer `period` > 0 wraps cell indices seamlessly so hash precision stays crisp even at 100+ km!
float4 voronoi2D(float2 p, float period) {
    float2 n = floor(p);
    float2 f = fract(p);
    float md1 = 8.0;
    float md2 = 8.0;
    float2 winHash = float2(0.5);
    for (int j = -1; j <= 1; j++) {
        for (int i = -1; i <= 1; i++) {
            float2 g = float2(float(i), float(j));
            float2 cell = n + g;
            if (period > 0.5) {
                cell = cell - floor(cell / period) * period;
            }
            float2 o = hash22(cell);
            float2 r = g + (0.12 + 0.76 * o) - f;
            float d = dot(r, r);
            if (d < md1) {
                md2 = md1;
                md1 = d;
                winHash = o;
            } else if (d < md2) {
                md2 = d;
            }
        }
    }
    float f1 = sqrt(md1);
    float f2 = sqrt(md2);
    return float4(f1, f2 - f1, winHash.x, winHash.y);
}

float vnoise2(float2 p) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float a = hash12(i);
    float b = hash12(i + float2(1.0, 0.0));
    float c = hash12(i + float2(0.0, 1.0));
    float d = hash12(i + float2(1.0, 1.0));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float vnoise2Periodic(float2 p, float period) {
    float2 i = floor(p);
    float2 f = fract(p);
    float2 u = f * f * (3.0 - 2.0 * f);
    float2 i0 = i - floor(i / period) * period;
    float2 i1 = i0 + 1.0;
    i1 = i1 - floor(i1 / period) * period;
    float a = hash12(float2(i0.x, i0.y));
    float b = hash12(float2(i1.x, i0.y));
    float c = hash12(float2(i0.x, i1.y));
    float d = hash12(float2(i1.x, i1.y));
    return mix(mix(a, b, u.x), mix(c, d, u.x), u.y);
}

float fbm2Periodic(float2 p, float period) {
    float v = 0.0;
    v += 0.60 * vnoise2Periodic(p, period);
    v += 0.40 * vnoise2Periodic(p * 2.0, period * 2.0);
    return v;
}

// Evaluates deterministic weathered asphalt repair patches & lane resurfacings in road-space meters.
// Uses screen-space derivatives (fwU, fwS) for shimmer-free grazing-angle anti-aliasing.
// Returns float3(patchFill, tarPerimeterSeam, patchAge).
float3 evalAsphaltRepairPatch(float uMeters, float distAlong, float halfRoad, float bridgeBlend, float fwU, float fwS) {
    float roadMask = 1.0 - smoothstep(0.05, 0.85, bridgeBlend);
    if (roadMask <= 0.005) { return float3(0.0); }
    float zoneLen = 34.0;
    float zoneIdx = floor(distAlong / zoneLen);
    float zoneLocal = distAlong - zoneIdx * zoneLen;

    float rndExist = hash12(float2(zoneIdx * 1.73, 19.4));
    if (rndExist < 0.54) { return float3(0.0); }

    float rndSide  = hash12(float2(zoneIdx * 3.17, 7.3));
    float rndType  = hash12(float2(zoneIdx * 5.41, 41.9));
    float rndLen   = hash12(float2(zoneIdx * 7.87, 13.1));
    float rndStart = hash12(float2(zoneIdx * 11.2, 29.7));
    float patchAge = hash12(float2(zoneIdx * 13.7, 53.3));

    float sideSign = (rndSide < 0.5) ? -1.0 : 1.0;
    float sLen = (rndType > 0.62) ? (13.0 + rndLen * 11.0) : (4.8 + rndLen * 7.5);
    float sStart = 3.0 + rndStart * max(1.0, zoneLen - sLen - 6.0);
    float sCenter = sStart + sLen * 0.5;
    float sHalf = sLen * 0.5;

    // Either a full single-lane milled strip or a narrower utility/pothole repair cutout
    float uInner = (rndType > 0.62) ? 0.08 : (0.35 + rndLen * 1.15);
    float uOuter = (rndType > 0.62) ? (halfRoad - 0.25) : min(halfRoad - 0.28, uInner + 1.55 + rndStart * 1.35);
    float uCenter = sideSign * 0.5 * (uInner + uOuter);
    float uHalf = 0.5 * (uOuter - uInner);

    // Subtle organic saw-cut wander along patch boundaries
    float edgeWander = (vnoise2(float2(uMeters * 0.85, distAlong * 0.42)) - 0.5) * 0.14;
    float dU = abs(uMeters - uCenter) - uHalf + edgeWander;
    float dS = abs(zoneLocal - sCenter) - sHalf + edgeWander;
    float boxSDF = max(dU, dS);

    // Use directional screen-space pixel footprint along whichever patch edge (lateral vs longitudinal) is closest!
    float edgeFW = (dU > dS) ? fwU : fwS;
    float aa = max(0.022, edgeFW * 1.15);
    float fill = (1.0 - smoothstep(-aa, aa, boxSDF)) * roadMask;

    // Energy-conserving pre-filtered 5cm glossy black rubberized tar perimeter seal (zero grazing shimmer!)
    float baseSeamW = 0.036;
    float filtSeamW = max(baseSeamW, edgeFW * 1.20);
    float seamCoverage = clamp(baseSeamW / filtSeamW, 0.0, 1.0);
    float seam = (1.0 - smoothstep(filtSeamW * 0.45, filtSeamW * 1.40, abs(boxSDF))) * seamCoverage * roadMask;
    return float3(fill, seam, patchAge);
}

float fbm2(float2 p) {
    float v = 0.0;
    float amp = 0.5;
    for (int i = 0; i < 4; i++) {
        v += amp * vnoise2(p);
        p = p * 2.04 + float2(17.1, 31.7);
        amp *= 0.5;
    }
    return v;
}

float vnoise3(float3 p) {
    float3 i = floor(p);
    float3 f = fract(p);
    float3 u = f * f * (3.0 - 2.0 * f);
    float n000 = hash13(i + float3(0, 0, 0));
    float n100 = hash13(i + float3(1, 0, 0));
    float n010 = hash13(i + float3(0, 1, 0));
    float n110 = hash13(i + float3(1, 1, 0));
    float n001 = hash13(i + float3(0, 0, 1));
    float n101 = hash13(i + float3(1, 0, 1));
    float n011 = hash13(i + float3(0, 1, 1));
    float n111 = hash13(i + float3(1, 1, 1));
    float nx00 = mix(n000, n100, u.x);
    float nx10 = mix(n010, n110, u.x);
    float nx01 = mix(n001, n101, u.x);
    float nx11 = mix(n011, n111, u.x);
    return mix(mix(nx00, nx10, u.y), mix(nx01, nx11, u.y), u.z);
}

float fbm3(float3 p) {
    float v = 0.0;
    float amp = 0.55;
    for (int i = 0; i < 3; i++) {
        v += amp * vnoise3(p);
        p = p * 2.12 + float3(11.3, 23.7, 7.9);
        amp *= 0.48;
    }
    return v;
}
