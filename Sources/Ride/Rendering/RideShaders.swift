import Foundation

public enum RideShaders {
    public static let source: String = """
    #include <metal_stdlib>
    using namespace metal;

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
        bool isAlpine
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

        const int STEPS = 24;
        float totalLen = tEnd - tStart;
        float stepLen = totalLen / float(STEPS);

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

        for (int i = 0; i < STEPS; i++) {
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
        float poolSpeed = mix(0.65, 2.45, energy * (1.0 - 0.50 * poolMask)) * (0.65 + 0.45 * centerVel) * (1.0 - 0.62 * rockEddyMask);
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

    // Linear HDR atmospheric perspective & seamless dissolve into physical sky + multi-km alpine backdrop (Forest & River Valley)
    float3 naturalAtmosphericFog(float3 col, float viewDist, float3 worldPos, float3 cameraPos, float3 sunDir, bool isRiverValley = false) {
        float3 rayDir = normalize(worldPos - cameraPos);
        float sunAmt = max(0.0, dot(rayDir, sunDir));
        float3 coolMist = float3(0.410, 0.575, 0.755);
        float3 warmMist = float3(0.920, 0.740, 0.490);
        float3 fogColor = mix(coolMist, warmMist, pow(sunAmt, 3.0) * 0.58);

        // Gentle valley height fog + crisp aerial perspective
        float heightFade = exp(-max(0.0, worldPos.y - cameraPos.y + 8.0) * 0.013);
        float fogDensity = 0.00165 * (0.72 + 0.40 * heightFade);
        float fog = 1.0 - exp(-pow(viewDist * fogDensity, 1.38));
        float3 fogged = mix(col, fogColor, clamp(fog, 0.0, 0.84));

        // Smoothly dissolve into exact physical sky + distant multi-km alpine ranges before farZ (1150m) -> ZERO pop-in!
        float horizonDissolve = smoothstep(760.0, 1110.0, viewDist);
        if (horizonDissolve > 0.001) {
            float3 exactSky = evalForestSkyBase(rayDir, sunDir);
            float3 backdrop = evalDistantAlpineRanges(exactSky, rayDir, cameraPos, sunDir, false, isRiverValley);
            return mix(fogged, backdrop, horizonDissolve);
        }
        return fogged;
    }

    // Linear HDR atmospheric perspective & seamless dissolve into physical sky + multi-km alpine backdrop (Alpine High)
    float3 alpineAtmosphericFog(float3 col, float viewDist, float3 worldPos, float3 cameraPos, float3 sunDir) {
        float3 rayDir = normalize(worldPos - cameraPos);
        float sunAmt = max(0.0, dot(rayDir, sunDir));
        float3 crispBlue = float3(0.450, 0.665, 0.905);
        float3 warmSun   = float3(0.950, 0.845, 0.660);
        float3 fogColor  = mix(crispBlue, warmSun, pow(sunAmt, 4.0) * 0.48);

        // High-altitude crisp air: clear foreground/midground depth with smooth atmospheric veil
        float heightFade = exp(-max(0.0, worldPos.y - cameraPos.y + 12.0) * 0.015);
        float fogDensity = 0.00125 * (0.74 + 0.34 * heightFade);
        float fog = 1.0 - exp(-pow(viewDist * fogDensity, 1.45));
        float3 fogged = mix(col, fogColor, clamp(fog, 0.0, 0.80));

        // Smoothly dissolve into exact physical alpine sky + distant multi-km ranges before farZ (1150m) -> ZERO pop-in!
        float horizonDissolve = smoothstep(780.0, 1115.0, viewDist);
        if (horizonDissolve > 0.001) {
            float3 exactSky = evalAlpineSkyBase(rayDir, sunDir);
            float3 backdrop = evalDistantAlpineRanges(exactSky, rayDir, cameraPos, sunDir, true, false);
            return mix(fogged, backdrop, horizonDissolve);
        }
        return fogged;
    }

    inline float evalSkyWorkoutEnergy(float4 skyWorkoutParams) {
        return clamp(skyWorkoutParams.x + skyWorkoutParams.y * 0.28 - skyWorkoutParams.z * 0.22, 0.0, 1.15);
    }

    // Evaluates spatially continuous atmospheric weather severity [0..1] across an approaching horizon front:
    //   0.0 = radiant sunlit calm (Recovery)
    //   0.5 = crisp high-contrast mountain wind (Tempo / Sweet Spot)
    //   1.0 = brooding high-altitude storm squall (Threshold / VO2 / Anaerobic)
    inline float evalSkySpatialWeather(float localEnergy, float4 weatherFront, float forwardDist) {
        float localW = clamp(localEnergy, 0.0, 1.0);
        float aheadW = clamp(weatherFront.x, 0.0, 1.0);
        if (abs(aheadW - localW) <= 1e-4) {
            return localW;
        }
        float frontDist = max(0.0, weatherFront.y);
        float frontBand = max(35.0, weatherFront.z);
        float mask = smoothstep(frontDist - frontBand, frontDist + frontBand, forwardDist);
        return mix(localW, aheadW, mask);
    }

    inline float evalSkyPointWeather(float localEnergy, float4 weatherFront, float3 worldPos, float3 cameraPos, float3 forwardDir) {
        float2 fwdXZ = forwardDir.xz;
        float fwdLen = length(fwdXZ);
        float2 camFwdH = (fwdLen > 1e-4) ? (fwdXZ / fwdLen) : float2(0.0, -1.0);
        float fwdDist = max(0.0, dot(worldPos.xz - cameraPos.xz, camFwdH));
        return evalSkySpatialWeather(localEnergy, weatherFront, fwdDist);
    }

    inline float evalSkyDomeWeather(float localEnergy, float4 weatherFront, float3 rayDir, float3 forwardDir) {
        float2 fwdXZ = forwardDir.xz;
        float fwdLen = length(fwdXZ);
        float2 camFwdH = (fwdLen > 1e-4) ? (fwdXZ / fwdLen) : float2(0.0, -1.0);
        float2 rayXZ = rayDir.xz;
        float rayLen = length(rayXZ);
        float2 rayH = (rayLen > 1e-4) ? (rayXZ / rayLen) : camFwdH;
        float fwdAlign = max(0.0, dot(rayH, camFwdH));
        float skyForwardDist = (220.0 / max(0.035, max(0.0, rayDir.y))) * (0.55 + 0.45 * fwdAlign);
        return evalSkySpatialWeather(localEnergy, weatherFront, skyForwardDist);
    }

    inline float3 evalSkySunLight(float weather) {
        float w = pow(clamp(weather, 0.0, 1.0), 0.92);
        return mix(float3(3.52, 3.40, 3.08), float3(1.52, 1.66, 1.96), w);
    }

    inline float3 evalSkyAmbientTint(float weather) {
        float w = pow(clamp(weather, 0.0, 1.0), 0.92);
        return mix(float3(1.06, 1.09, 1.13), float3(0.46, 0.56, 0.80), w);
    }

    // Dynamic high-altitude Sky Islands sky dome:
    // radiant warm summer cerulean in Recovery (0) -> dramatic brooding thunderhead slate-indigo in Threshold/VO2 (1)!
    float3 evalSkyIslandsSkyBase(float3 rayDir, float3 sunD, float skyWeather = 0.0) {
        float h = clamp(rayDir.y, -0.45, 1.0);
        float sinE = max(0.0, h);
        float cosTheta = dot(rayDir, sunD);
        float sunDot = max(0.0, cosTheta);
        float w = pow(clamp(skyWeather, 0.0, 1.0), 0.88);

        float3 zenithCol   = mix(float3(0.014, 0.108, 0.585), float3(0.010, 0.022, 0.088), w);
        float3 midSkyCol   = mix(float3(0.062, 0.305, 0.875), float3(0.034, 0.068, 0.162), w);
        float3 paleHoriz   = mix(float3(0.505, 0.735, 0.985), float3(0.135, 0.195, 0.295), w);
        float3 sunAureole  = mix(float3(0.980, 0.950, 0.840), float3(0.620, 0.680, 0.780), w);

        float3 col = mix(paleHoriz, midSkyCol, smoothstep(0.008, 0.20, pow(sinE, 0.72)));
        col = mix(col, zenithCol, smoothstep(0.16, 0.74, sinE));

        // Radiant warm solar aureole in recovery -> muted storm-break silver glare in hard intervals
        float horizonGlow = exp(-sinE * 5.0);
        col += sunAureole * pow(sunDot, 7.0) * (0.15 + 0.24 * horizonGlow) * mix(1.05, 0.45, w);
        col += mix(float3(1.62, 1.52, 1.32), float3(0.82, 0.86, 0.94), w) * pow(sunDot, 44.0) * mix(0.76, 0.36, w);

        // Bright sunlit azure-white horizon haze -> deep brooding storm chasm below rifts during hard efforts
        if (h < 0.0) {
            float3 lowerTop = mix(float3(0.49, 0.71, 0.96), float3(0.12, 0.18, 0.28), w);
            float3 lowerBot = mix(float3(0.08, 0.23, 0.56), float3(0.02, 0.04, 0.10), w);
            float3 lowerCloudMist = mix(lowerTop, lowerBot, smoothstep(0.0, -0.38, h));
            lowerCloudMist += mix(float3(0.24, 0.25, 0.26), float3(0.08, 0.10, 0.14), w) * pow(sunDot, 4.0) * 0.30;
            col = mix(col, lowerCloudMist, smoothstep(0.0, -0.18, h));
        }
        return max(col, float3(0.0));
    }

    // Dynamic aerial perspective for Sky Islands: crystal-clear sunlit azure haze in Recovery -> moody slate storm mist in VO2,
    // dissolving seamlessly into exact physical sky before 4200 m maxDist / 4500 m farZ -> ZERO pop-in!
    float3 skyIslandsAtmosphericFog(float3 col, float viewDist, float3 worldPos, float3 cameraPos, float3 sunDir, float skyWeather = 0.0) {
        float3 rayDir = normalize(worldPos - cameraPos);
        float sunAmt = max(0.0, dot(rayDir, sunDir));
        float w = pow(clamp(skyWeather, 0.0, 1.0), 0.88);
        float3 coolHaze = mix(float3(0.490, 0.720, 0.975), float3(0.130, 0.188, 0.288), w);
        float3 sunHaze  = mix(float3(0.880, 0.940, 1.000), float3(0.320, 0.380, 0.480), w);
        float3 fogColor = mix(coolHaze, sunHaze, 0.34 + pow(sunAmt, 3.0) * mix(0.56, 0.32, w));

        float fogDensity = mix(0.00038, 0.00058, w);
        float fog = 1.0 - exp(-pow(viewDist * fogDensity, 1.28));
        float3 fogged = mix(col, fogColor, clamp(fog, 0.0, 0.82));

        float horizonDissolve = smoothstep(2950.0, 4150.0, viewDist);
        if (horizonDissolve > 0.001) {
            float3 exactSky = evalSkyIslandsSkyBase(rayDir, sunDir, skyWeather);
            return mix(fogged, exactSky, horizonDissolve);
        }
        return fogged;
    }

    // Fast 2-octave 2D FBM helper for smooth macro weather & cirrus envelopes (2x faster than 4-octave fbm2).
    inline float fbm2Fast2(float2 p) {
        return 0.64 * vnoise2(p) + 0.36 * vnoise2(p * 2.06 + float2(17.1, 31.7));
    }

    // Sweeping, wind-combed fibrous high-altitude cirrus (serene white sunlit wisps -> brooding wind-sheared storm anvil!).
    float3 evalSkyIslandsSkyWithCirrus(float3 rayDir, float3 camPos, float3 sunD, float t, float skyWeather = 0.0, float wispOffset = 0.0) {
        float3 col = evalSkyIslandsSkyBase(rayDir, sunD, skyWeather);
        float h = rayDir.y;
        if (h <= 0.010) { return col; }

        float cosTheta = dot(rayDir, sunD);
        float sunDot = max(0.0, cosTheta);
        float w = pow(clamp(skyWeather, 0.0, 1.0), 0.88);

        // Curved-atmosphere projection onto high-altitude cirrus deck (~9.5 km); omits camPos.xz so ±3200 m wrap has zero jump!
        float cDist = 9500.0 / (h + 0.072);
        const float2 windDir  = float2(0.80, -0.60);
        const float2 windPerp = float2(0.60,  0.80);
        float2 worldXZ = rayDir.xz * cDist + windDir * (t * 24.0 + wispOffset * 28.0);
        float2 pBase = worldXZ * 0.000105;

        // Wind-aligned basis with gentle sweeping jet-stream curvature
        float2 pWind = float2(dot(pBase, windDir), dot(pBase, windPerp));
        float2 sweepWarp = float2(
            fbm2Fast2(pBase * 0.72 + float2(3.7, -5.2)) - 0.5,
            fbm2Fast2(pBase * 0.72 + float2(-6.1, 4.4)) - 0.5
        );
        float2 pFlow = pWind + float2(sweepWarp.x * 0.62, sweepWarp.y * 0.44);

        // Broad broken cirrus patch envelope leaving open cobalt-azure sky windows between sweeping fibrous plumes
        float plumePatchA = smoothstep(0.28, 0.74, fbm2Fast2(float2(pFlow.x * 0.36, pFlow.y * 0.68) + float2(-4.2, 9.1)));
        float plumePatchB = smoothstep(0.26, 0.76, fbm2Fast2(float2(pFlow.x * 0.58 + 7.3, pFlow.y * 1.05 - 3.8)));

        // Layer A: Primary windswept feathery cirrus fibratus plumes (anisotropic multi-octave fibrous strands)
        float2 pFibA = float2(pFlow.x * 0.58, pFlow.y * 2.15);
        float2 combWarpA = float2(
            vnoise2(float2(pFlow.x * 1.4, pFlow.y * 3.8) + float2(8.3, -2.7)) - 0.5,
            vnoise2(float2(pFlow.x * 1.4, pFlow.y * 3.8) + float2(-5.4, 6.1)) - 0.5
        );
        float2 pFibAWarped = pFibA + float2(combWarpA.x * 0.42, combWarpA.y * 0.52);
        float strandA = fbm2(pFibAWarped);
        float hairA   = fbm2Fast2(float2(pFlow.x * 1.25, pFlow.y * 6.8) + combWarpA * 0.95);
        // Band-limit high-frequency cirrus strands near the horizon (h < 0.16) to prevent sub-pixel yaw shimmer
        float fineCirrusFade = smoothstep(0.06, 0.16, h);
        float tuftA   = mix(0.5, vnoise2(float2(pFlow.x * 2.8, pFlow.y * 13.5) + float2(3.1, -9.4)), fineCirrusFade);
        float fibA    = strandA * 0.50 + hairA * 0.34 + tuftA * 0.16;
        float coreA   = smoothstep(0.43, 0.78, fibA);
        float veilA   = smoothstep(0.30, 0.68, strandA) * 0.42;
        float cirrusA = max(coreA, veilA) * plumePatchA * (0.45 + 0.55 * plumePatchB);

        // Layer B: Secondary sheared feathery mare's-tail cross-wisps (~18 deg rotated for natural layered altitude)
        float2 pRotB = float2(pFlow.x * 0.951 - pFlow.y * 0.309, pFlow.x * 0.309 + pFlow.y * 0.951);
        float2 pFibB = float2(pRotB.x * 0.82 + 5.1, pRotB.y * 3.35 - 3.4);
        float strandB = fbm2Fast2(pFibB + float2(sweepWarp.y * 0.38, -sweepWarp.x * 0.45));
        float hairB   = mix(0.5, fbm2Fast2(float2(pRotB.x * 1.95, pRotB.y * 9.8) + float2(11.4, -7.2)), fineCirrusFade);
        float bandEnvB = smoothstep(0.32, 0.74, vnoise2(float2(pRotB.x * 0.45, pRotB.y * 0.88) + float2(6.8, 2.3)));
        float cirrusB = smoothstep(0.42, 0.82, strandB * 0.56 + hairB * 0.44) * bandEnvB * 0.86;

        // 1-tap directional sun-side offset carves crisp sunlit white leading rims vs cool pale-azure undersides
        float2 sunWindOff = float2(dot(sunD.xz, windDir), dot(sunD.xz, windPerp)) * 0.20;
        float sunSampleA = fbm2Fast2(pFibAWarped + float2(sunWindOff.x * 0.58, sunWindOff.y * 2.15));
        float selfLit = clamp(0.58 + (strandA - sunSampleA) * 2.25, 0.12, 1.0);

        // Stratified distant misty veil compressing upper clouds smoothly into the pale-blue horizon
        float horizVeil = smoothstep(0.42, 0.82, fbm2Fast2(float2(pFlow.x * 0.48, pFlow.y * 4.4)))
                        * smoothstep(0.010, 0.058, h) * (1.0 - smoothstep(0.085, 0.22, h)) * 0.32;

        float elevFade = smoothstep(0.016, 0.11, h) * (1.0 - smoothstep(0.76, 0.99, h) * 0.20);
        float stormAnvil = smoothstep(0.20, 0.85, fbm2Fast2(float2(pFlow.x * 0.42, pFlow.y * 0.92) + float2(2.1, -3.7))) * w * 0.36;
        float cirrusDens = clamp(((cirrusA + cirrusB * (1.0 - cirrusA * 0.38)) * (1.0 + 0.32 * w) + stormAnvil) * elevFade + horizVeil * (1.0 + 0.55 * w), 0.0, 1.0);

        if (cirrusDens > 0.002) {
            float fwdGlow   = pow(sunDot, 2.8);
            float silverRim = pow(sunDot, 8.0);
            float3 calmShadow  = mix(float3(0.58, 0.72, 0.92), float3(0.80, 0.88, 0.98), smoothstep(0.05, 0.55, fwdGlow));
            float3 stormShadow = mix(float3(0.11, 0.14, 0.22), float3(0.22, 0.27, 0.37), smoothstep(0.05, 0.55, fwdGlow));
            float3 shadowTone  = mix(calmShadow, stormShadow, w);

            float3 calmLit     = mix(float3(1.26, 1.32, 1.40), float3(1.66, 1.66, 1.64), fwdGlow);
            float3 stormLit    = mix(float3(0.46, 0.54, 0.66), float3(0.88, 0.92, 0.98), fwdGlow);
            float3 brightLit   = mix(calmLit, stormLit, w);
            float3 whiteTip    = mix(float3(1.74, 1.76, 1.78), float3(0.96, 1.02, 1.12), w);

            float thinFeather = 1.0 - smoothstep(0.20, 0.82, cirrusDens);
            float3 cCol = mix(shadowTone, brightLit, clamp(selfLit * 0.74 + fwdGlow * 0.34 + thinFeather * 0.24, 0.0, 1.0));
            cCol = mix(cCol, whiteTip, clamp(coreA * 0.46 + cirrusB * 0.48 + thinFeather * 0.20, 0.0, 0.70) * (0.45 + 0.55 * selfLit));
            cCol += mix(float3(0.95, 0.97, 1.00), float3(1.12, 1.16, 1.24), w) * silverRim * (0.35 + 0.65 * thinFeather) * (0.42 + 0.36 * w);

            float horizMix = smoothstep(0.014, 0.12, h);
            col = mix(col, cCol, cirrusDens * mix(0.38, mix(0.72, 0.86, w), horizMix));
        }
        return col;
    }

    // MARK: - Shared Periodic 3D Volumetric Cloud Field (1:1 Aligned with Swift SkyIslandsField.sampleCloudVolume)

    inline float wrap6400(float v) {
        return v - floor(v * (1.0 / 6400.0)) * 6400.0;
    }

    inline float sminCloud(float a, float b, float k) {
        float h = clamp(0.5 + 0.5 * (b - a) / k, 0.0, 1.0);
        return mix(b, a, h) - k * h * (1.0 - h);
    }

    // Deterministic 32-bit PCG integer hash (100% bit-for-bit identical to Swift `cloudHashU32` — zero float FMA/fract drift!).
    inline uint skyCloudHashU32(uint v) {
        uint x = v * 747796405u + 2891336453u;
        uint word = ((x >> ((x >> 28u) + 4u)) ^ x) * 277803737u;
        return (word >> 22u) ^ word;
    }

    inline float3 skyCloudCellHash3(uint icx, uint icz, uint salt) {
        uint base = icx * 374761393u + icz * 668265263u + salt * 1442695041u;
        uint h0 = skyCloudHashU32(base);
        uint h1 = skyCloudHashU32(base + 0x9E3779B9u);
        uint h2 = skyCloudHashU32(base + 0x3C6EF372u);
        const float inv24 = 1.0 / 16777216.0;
        return float3(
            float(h0 >> 8u) * inv24,
            float(h1 >> 8u) * inv24,
            float(h2 >> 8u) * inv24
        );
    }

    struct SkyCloudMacroResult {
        float density;
        float margin;
        float hNorm;
        float updraftMS;
    };

    // Wind drift of each cloud layer. Every property of a layer (macro shape, warp, detail noise, baked sunlight) lives in its
    // layer frame (`worldPos + wind * t`), so a cloud travels as one rigid body and nothing slides through it.
    constant float2 kSkyCloudWindDir = float2(0.80, -0.60);

    inline float3 skyCloudDeckFrame(float3 worldPos, float t) {
        return float3(
            wrap6400(worldPos.x + wrap6400(kSkyCloudWindDir.x * (t * 1.6))),
            worldPos.y,
            wrap6400(worldPos.z + wrap6400(kSkyCloudWindDir.y * (t * 1.6)))
        );
    }

    inline float3 skyCloudPuffFrame(float3 worldPos, float t) {
        return float3(
            wrap6400(worldPos.x + wrap6400(kSkyCloudWindDir.x * (t * 4.5))),
            worldPos.y,
            wrap6400(worldPos.z + wrap6400(kSkyCloudWindDir.y * (t * 4.5)))
        );
    }

    // Two-stage domain warp that bends the smooth macro ellipsoids into irregular cumulus masses. All horizontal wavenumbers are
    // integer multiples of 2*pi/6400, so the field stays exactly periodic. The warp fades to 15% around the opening vista, whose clear
    // spawn air, first rift, welcome islands and hero puffs were placed by hand. Mirrors Swift `SkyIslandsField.cloudWarp` 1:1.
    inline float3 skyCloudWarp(float3 p) {
        const float k0 = 6.28318530718 / 6400.0;
        float ax = p.x * k0;
        float az = p.z * k0;
        float3 w1 = float3(
            sin(ax * 17.0 + az * 9.0 + p.y * 0.021 + 0.6),
            sin(az * 21.0 - ax * 11.0 + p.y * 0.017 + 2.1),
            sin(az * 19.0 + ax * 14.0 - p.y * 0.023 + 4.4)
        );
        float bx = ax + w1.x * (26.0 * k0);
        float bz = az + w1.z * (26.0 * k0);
        float3 w2 = float3(
            sin(bz * 43.0 - bx * 18.0 + p.y * 0.041 + 1.3),
            sin(bx * 39.0 + bz * 27.0 - p.y * 0.033 + 5.2),
            sin(bx * 47.0 + bz * 15.0 + p.y * 0.037 + 3.7)
        );
        float sx = sin(ax * 0.5);
        float sz = sin((p.z + 170.0) * (k0 * 0.5));
        float vistaDist = sqrt(sx * sx + sz * sz) * (6400.0 / 3.14159265359);
        float strength = mix(0.15, 1.0, smoothstep(150.0, 520.0, vistaDist));
        return (w1 * float3(26.0, 8.0, 26.0) + w2 * float3(13.0, 5.0, 13.0)) * strength;
    }

    // Single-source-of-truth periodic 3D cloud macro evaluator (point samples and the baked volumes):
    // 1. Lower billowing cloud deck (Y ~ -155..+40 m) carved by terraced plunging canyon rifts + abyssal floor shreds.
    // 2. Towering asymmetric multi-lobed cumulus castles (cumulus congestus, Y ~ +25..+415 m) with convective updraft cores.
    // 3. Detached mid-altitude drifting cumulus puffs (Y ~ +55..+270 m).
    // Mirrors Swift `SkyIslandsField.sampleCloudVolume(at:time:)` 1:1 in float32.
    // `deckPos` / `puffPos` are the same world point expressed in the two layer frames.
    SkyCloudMacroResult evalSkyCloudMacroLayers(
        float3 deckPos,
        float3 puffPos,
        bool wantDeckTower,
        bool wantPuff,
        bool computeUpdraft
    ) {
        SkyCloudMacroResult res;
        res.density = 0.0;
        res.margin = -1.0;
        res.hNorm = (deckPos.y > 0.0) ? 1.0 : 0.0;
        res.updraftMS = 0.0;
        if (deckPos.y < -200.0 || deckPos.y > 460.0) {
            return res;
        }

        float3 deckW = deckPos + skyCloudWarp(deckPos);
        float y = deckW.y;
        float pxDeck = wrap6400(deckW.x);
        float pzDeck = wrap6400(deckW.z);
        bool needDeck  = wantDeckTower && y < 68.0;
        bool needTower = wantDeckTower && y > -20.0;
        bool needPuff  = wantPuff && puffPos.y > 24.0 && puffPos.y < 320.0;

        const float k0 = 6.28318530718 / 6400.0;

        float deckDens = 0.0;
        float deckMargin = -1.0;
        float deckH = 0.5;
        float shredDens = 0.0;
        float shredMargin = -1.0;

        // 1. Lower Billowing Cloud Deck with Deep Plunging Canyon Rifts + Abyssal Floor Shreds
        if (needDeck) {
            float ax = pxDeck * k0;
            float az = pzDeck * k0;

            float warpX = 0.34 * sin(ax * 3.0 - az * 2.0 + 0.70) + 0.15 * cos(ax * 5.0 + az * 4.0 - 1.20);
            float warpZ = 0.34 * cos(ax * 2.0 + az * 3.0 - 0.50) + 0.15 * sin(ax * 4.0 - az * 5.0 + 1.80);
            float qx = ax + warpX;
            float qz = az + warpZ;

            float canyonA = abs(sin(qx * 3.0 + qz * 2.0 + 0.088));
            float canyonB = abs(sin(qx * 2.0 - qz * 3.0 - 1.75));
            float riftRaw = min(canyonA, canyonB);

            float wallShelf = sin(y * 0.025 + qx * 7.0 - qz * 5.0) * 0.068
                            + cos(y * 0.044 - qx * 5.0 + qz * 8.0) * 0.042;
            float riftHalfW = 0.18 + smoothstep(-150.0, 22.0, y) * 0.15;
            float wallDist = (riftRaw + wallShelf) - riftHalfW;
            float deckWallMask = smoothstep(-0.09, 0.15, wallDist);

            float baseWave = sin(ax * 5.0 + az * 4.0 + 0.4) * cos(ax * 4.0 - az * 6.0 - 0.8);
            float medWave  = sin(ax * 11.0 - az * 9.0 + 1.3) * 0.55 + cos(ax * 17.0 + az * 13.0 - 0.6) * 0.30;
            float deckTopY = 18.0 + baseWave * 15.0 + medWave * 8.5;
            float deckBotY = -152.0 + sin(ax * 4.0 - az * 3.0 + 0.9) * 14.0;

            float topFade = 1.0 - smoothstep(deckTopY - 14.0, deckTopY + 5.0, y);
            float botFade = smoothstep(deckBotY - 12.0, deckBotY + 22.0, y);
            deckDens = topFade * botFade * deckWallMask * 0.92;

            float vertMargin = min((deckTopY + 6.0 - y) / 26.0, (y - (deckBotY - 12.0)) / 30.0);
            float horizMargin = wallDist / 0.14;
            deckMargin = min(vertMargin, horizMargin);
            float upperBandH = clamp((y - (deckTopY - 95.0)) / 95.0, 0.0, 1.0);
            float fullSpanH  = clamp((y - deckBotY) / max(1.0, deckTopY - deckBotY), 0.0, 1.0);
            deckH = upperBandH * 0.72 + fullSpanH * 0.28;

            if (y < -120.0) {
                float shredWave = 0.5 + 0.5 * sin(ax * 13.0 + az * 11.0 + 1.1) * cos(ax * 19.0 - az * 15.0 - 0.7);
                float shredEnv = smoothstep(-192.0, -168.0, y) * (1.0 - smoothstep(-152.0, -126.0, y));
                shredDens = smoothstep(0.38, 0.84, shredWave) * shredEnv * 0.44;
                shredMargin = (shredEnv > 0.001) ? ((shredWave - 0.38) * 1.4 - (1.0 - shredEnv) * 0.8) : -1.0;
            }
        }

        // 2. Towering Multi-Lobed Cumulus Castles (periodic 8x8 grid of 800 m cells -> exact 6400 m period!)
        float towerDens = 0.0;
        float towerMargin = -1.0;
        float towerH = 0.5;
        float updraftMS = 0.0;

        if (needTower) {
            const float cellSize = 800.0;
            const float invCellSize = 1.0 / 800.0;
            float baseCX = floor(pxDeck * invCellSize - 0.5);
            float baseCZ = floor(pzDeck * invCellSize - 0.5);

            for (int oz = 0; oz <= 1; oz++) {
                for (int ox = 0; ox <= 1; ox++) {
                    float cx = baseCX + float(ox);
                    float cz = baseCZ + float(oz);
                    float wcx = cx - floor(cx * 0.125) * 8.0;
                    float wcz = cz - floor(cz * 0.125) * 8.0;
                    int icx = int(wcx + 0.5) & 7;
                    int icz = int(wcz + 0.5) & 7;

                    float3 h0 = skyCloudCellHash3(uint(icx), uint(icz), 17u);

                    bool active = (h0.x < 0.72);
                    float fx = 0.24 + 0.52 * h0.y;
                    float fz = 0.24 + 0.52 * h0.z;
                    bool isHero = false;
                    float rBase = 0.0, yTop = 0.0, ang = 0.0;

                    if (icx == 7 && icz == 7) {
                        active = true; isHero = true; fx = 0.55; fz = 0.3875; rBase = 170.0; yTop = 345.0; ang = 0.85;
                    } else if (icx == 0 && icz == 7) {
                        active = true; isHero = true; fx = 0.5375; fz = 0.2375; rBase = 185.0; yTop = 385.0; ang = 2.35;
                    } else if (icx == 7 && icz == 6) {
                        active = true; isHero = true; fx = 0.7375; fz = 0.525; rBase = 195.0; yTop = 415.0; ang = 4.10;
                    } else if (icx == 0 && icz == 6) {
                        active = true; isHero = true; fx = 0.35; fz = 0.3125; rBase = 175.0; yTop = 360.0; ang = 5.20;
                    } else if ((icx == 0 || icx == 7) && icz == 0) {
                        fz = max(fz, 0.44);
                    }

                    if (!active) { continue; }

                    float dx = pxDeck - (cx + fx) * cellSize;
                    float dz = pzDeck - (cz + fz) * cellSize;
                    float d2XZ = dx * dx + dz * dz;
                    if (d2XZ > 104000.0) { continue; }

                    if (!isHero) {
                        float3 h1 = skyCloudCellHash3(uint(icx), uint(icz), 43u);
                        rBase = 115.0 + 75.0 * h1.x;
                        yTop  = 215.0 + 185.0 * h1.y;
                        ang   = h1.z * 6.2831853;
                    }

                    float maxR = rBase * 1.65;
                    if (d2XZ > maxR * maxR) { continue; }

                    float ca = cos(ang);
                    float sa = sin(ang);

                    float r0xz = rBase * 1.18;
                    float dy0Raw = y - 48.0;
                    float dy0 = ((dy0Raw < 0.0) ? (dy0Raw * 1.45) : dy0Raw) / 50.0;
                    float d0 = sqrt((dx * dx + dz * dz) / (r0xz * r0xz) + dy0 * dy0);

                    float lean1 = max(0.0, (y - 40.0) / max(1.0, yTop)) * rBase * 0.26;
                    float ox1 = dx - ca * (rBase * 0.18 + lean1) + sa * rBase * 0.10;
                    float oz1 = dz - sa * (rBase * 0.18 + lean1) - ca * rBase * 0.10;
                    float r1xz = rBase * 0.72;
                    float dy1 = (y - yTop * 0.44) / (yTop * 0.32);
                    float d1 = sqrt((ox1 * ox1 + oz1 * oz1) / (r1xz * r1xz) + dy1 * dy1);

                    float ox2 = dx + ca * rBase * 0.44 - sa * rBase * 0.22;
                    float oz2 = dz + sa * rBase * 0.44 + ca * rBase * 0.22;
                    float r2xz = rBase * 0.60;
                    float dy2 = (y - yTop * 0.48) / (yTop * 0.24);
                    float d2 = sqrt((ox2 * ox2 + oz2 * oz2) / (r2xz * r2xz) + dy2 * dy2);

                    float ox3 = dx - (ca * 0.26 - sa * 0.24) * rBase;
                    float oz3 = dz - (sa * 0.26 + ca * 0.24) * rBase;
                    float r3xz = rBase * 0.56;
                    float dy3 = (y - yTop * 0.80) / (yTop * 0.23);
                    float d3 = sqrt((ox3 * ox3 + oz3 * oz3) / (r3xz * r3xz) + dy3 * dy3);

                    float dUnion = sminCloud(sminCloud(d0, d1, 0.26), sminCloud(d2, d3, 0.26), 0.26);
                    float m = 1.0 - dUnion;
                    if (m > towerMargin) {
                        towerMargin = m;
                        towerH = clamp((y - 18.0) / max(1.0, yTop - 18.0), 0.0, 1.0);
                    }
                    float dens = smoothstep(-0.08, 0.36, m) * 0.96;
                    towerDens = max(towerDens, dens);
                    if (computeUpdraft && m > -0.04) {
                        float coreFactor = smoothstep(-0.04, 0.45, m);
                        float vertBuoy = smoothstep(8.0, 52.0, y) * (1.0 - smoothstep(yTop * 0.80, yTop + 8.0, y));
                        float peakUp = 5.6 + 3.4 * clamp((yTop - 210.0) / 190.0, 0.0, 1.0);
                        updraftMS = max(updraftMS, peakUp * coreFactor * vertBuoy);
                    }
                }
            }
        }

        // 3. Isolated Drifting Mid-Altitude Cumulus Puffs (periodic 16x16 grid of 400 m cells -> exact 6400 m period!)
        float puffDens = 0.0;
        float puffMargin = -1.0;
        float puffH = 0.5;

        if (needPuff) {
            // Puffs are only 50-110 m wide, so they take a gentler share of the warp than the towers.
            float3 puffW = puffPos + skyCloudWarp(puffPos) * 0.42;
            y = puffW.y;
            float pxPuff = wrap6400(puffW.x);
            float pzPuff = wrap6400(puffW.z);

            const float cellSize = 400.0;
            const float invCellSize = 1.0 / 400.0;
            float baseCX = floor(pxPuff * invCellSize - 0.5);
            float baseCZ = floor(pzPuff * invCellSize - 0.5);

            for (int oz = 0; oz <= 1; oz++) {
                for (int ox = 0; ox <= 1; ox++) {
                    float cx = baseCX + float(ox);
                    float cz = baseCZ + float(oz);
                    float wcx = cx - floor(cx * 0.0625) * 16.0;
                    float wcz = cz - floor(cz * 0.0625) * 16.0;
                    int icx = int(wcx + 0.5) & 15;
                    int icz = int(wcz + 0.5) & 15;

                    float3 h0 = skyCloudCellHash3(uint(icx), uint(icz), 71u);

                    bool active = (h0.x < 0.72);
                    float fx = 0.24 + 0.52 * h0.y;
                    float fz = 0.24 + 0.52 * h0.z;
                    bool isHero = false;
                    float rPuff = 0.0, hPuff = 0.0, yPuff = 0.0, ang = 0.0;

                    if (icx == 0 && icz == 15) {
                        active = true; isHero = true; fx = 0.42; fz = 0.355; rPuff = 45.0; hPuff = 22.0; yPuff = 136.0; ang = 0.65;
                    } else if (icx == 15 && icz == 15) {
                        active = true; isHero = true; fx = 0.80; fz = 0.18; rPuff = 38.0; hPuff = 18.0; yPuff = 152.0; ang = 2.15;
                    } else if (icx == 0 && icz == 14) {
                        active = true; isHero = true; fx = 0.16; fz = 0.72; rPuff = 46.0; hPuff = 21.0; yPuff = 196.0; ang = 3.80;
                    } else if (icx == 15 && icz == 14) {
                        active = true; isHero = true; fx = 0.74; fz = 0.38; rPuff = 48.0; hPuff = 24.0; yPuff = 185.0; ang = 5.10;
                    }

                    if (!active) { continue; }

                    float dx = pxPuff - (cx + fx) * cellSize;
                    float dz = pzPuff - (cz + fz) * cellSize;
                    float d2XZ = dx * dx + dz * dz;
                    if (d2XZ > 10800.0) { continue; }

                    if (!isHero) {
                        float3 h1 = skyCloudCellHash3(uint(icx), uint(icz), 97u);
                        rPuff = 26.0 + 30.0 * h1.x;
                        hPuff = 14.0 + 15.0 * h1.y;
                        yPuff = 76.0 + 185.0 * h1.z;
                        ang   = (h0.y + h1.x) * 6.2831853;
                        if ((icx == 0 || icx == 15) && icz == 0) {
                            yPuff = max(yPuff, 128.0);
                        }
                    }

                    float dy = y - yPuff;
                    float maxR = rPuff * 1.85;
                    if (d2XZ > maxR * maxR || abs(dy) > hPuff * 1.85) { continue; }

                    float dy0S = (dy < 0.0) ? (dy * 1.50) : dy;
                    float d0 = sqrt((dx * dx + dz * dz) / (rPuff * rPuff) + (dy0S * dy0S) / (hPuff * hPuff));

                    float ca = cos(ang);
                    float sa = sin(ang);
                    float dx1 = dx - ca * rPuff * 0.42;
                    float dz1 = dz - sa * rPuff * 0.42;
                    float dy1 = y - (yPuff + hPuff * 0.22);
                    float dy1S = (dy1 < 0.0) ? (dy1 * 1.45) : dy1;
                    float r1 = rPuff * 0.68;
                    float h1v = hPuff * 0.78;
                    float d1 = sqrt((dx1 * dx1 + dz1 * dz1) / (r1 * r1) + (dy1S * dy1S) / (h1v * h1v));

                    float dPuff = sminCloud(d0, d1, 0.25);
                    float m = 1.0 - dPuff;
                    if (m > puffMargin) {
                        puffMargin = m;
                        puffH = clamp((dy + hPuff * 0.68) / max(1.0, hPuff * 1.75), 0.0, 1.0);
                    }
                    float dens = smoothstep(-0.08, 0.38, m) * 0.90;
                    puffDens = max(puffDens, dens);
                    if (computeUpdraft && m > 0.0) {
                        updraftMS = max(updraftMS, 2.2 * smoothstep(0.0, 0.50, m));
                    }
                }
            }
        }

        float lowerDens = max(deckDens, shredDens);
        float lowerMargin = max(deckMargin, shredMargin);
        float lowerH = (shredMargin > deckMargin) ? 0.18 : deckH;
        float upperDens = max(towerDens, puffDens);
        float upperMargin = max(towerMargin, puffMargin);
        float upperH = (puffMargin > towerMargin) ? puffH : towerH;

        res.density = max(lowerDens, upperDens);
        res.margin = max(lowerMargin, upperMargin);
        float wUpper = smoothstep(-0.12, 0.12, upperMargin - lowerMargin);
        res.hNorm = mix(lowerH, upperH, wUpper);
        res.updraftMS = updraftMS;
        return res;
    }

    SkyCloudMacroResult evalSkyCloudMacro(float3 worldPos, float t) {
        return evalSkyCloudMacroLayers(skyCloudDeckFrame(worldPos, t), skyCloudPuffFrame(worldPos, t), true, true, true);
    }

    // 3D fully-periodic value noise & Worley billow helpers used ONCE at renderer init to precompute `skyCloudNoise3DTex` (192^3).
    float vnoise3PeriodicXYZ(float3 p, float period) {
        float3 i = floor(p);
        float3 f = fract(p);
        float3 u = f * f * (3.0 - 2.0 * f);
        float3 i0 = i - floor(i / period) * period;
        float3 i1 = i0 + 1.0;
        i1 = i1 - floor(i1 / period) * period;
        float n000 = hash13(float3(i0.x, i0.y, i0.z));
        float n100 = hash13(float3(i1.x, i0.y, i0.z));
        float n010 = hash13(float3(i0.x, i1.y, i0.z));
        float n110 = hash13(float3(i1.x, i1.y, i0.z));
        float n001 = hash13(float3(i0.x, i0.y, i1.z));
        float n101 = hash13(float3(i1.x, i0.y, i1.z));
        float n011 = hash13(float3(i0.x, i1.y, i1.z));
        float n111 = hash13(float3(i1.x, i1.y, i1.z));
        float nx00 = mix(n000, n100, u.x);
        float nx10 = mix(n010, n110, u.x);
        float nx01 = mix(n001, n101, u.x);
        float nx11 = mix(n011, n111, u.x);
        return mix(mix(nx00, nx10, u.y), mix(nx01, nx11, u.y), u.z);
    }

    float worley3PeriodicXYZ(float3 p, float period) {
        // Feature points roam their whole cell, so lumps never line up in rows; that needs the full 3x3x3 neighbourhood.
        float3 base = floor(p) - 1.0;
        float minD = 4.0;
        for (int z = 0; z <= 2; z++) {
            for (int y = 0; y <= 2; y++) {
                for (int x = 0; x <= 2; x++) {
                    float3 c = base + float3(float(x), float(y), float(z));
                    float3 cw = c - floor(c / period) * period;
                    float3 h = hash33(cw + float3(1.3, 2.7, 4.1));
                    float3 diff = (c + h) - p;
                    minD = min(minD, dot(diff, diff));
                }
            }
        }
        return clamp(1.0 - sqrt(minD) * 0.92, 0.0, 1.0);
    }

    // One-time GPU compute precomputation of the seamless tileable cumulus Worley + wisp noise texture.
    kernel void generateSkyCloudNoise3D(
        texture3d<float, access::write> outNoise [[texture(0)]],
        uint3 gid [[thread_position_in_grid]]
    ) {
        uint w = outNoise.get_width();
        uint h = outNoise.get_height();
        uint d = outNoise.get_depth();
        if (gid.x >= w || gid.y >= h || gid.z >= d) { return; }
        float3 uvw = (float3(gid) + 0.5) / float3(float(w), float(h), float(d));
        // Packed 4-scale tileable cumulus volume (sampled once at 1/640 m -> 10 exact wraps across 6400 m!):
        // R = 80 m macro turrets, G = 40 m cauliflower domes, B = wispy FBM filaments, A = 23 m lobes.
        // A second read at 1/160 m turns R, G and A into 20, 10 and 6 m lobes.
        float bMacro = worley3PeriodicXYZ(uvw * 8.0, 8.0);
        float bMed   = worley3PeriodicXYZ(uvw * 16.0 + float3(3.7, 1.9, -5.1), 16.0);
        float wisp   = vnoise3PeriodicXYZ(uvw * 8.0 + float3(1.1, 4.3, -2.7), 8.0) * 0.62
                     + vnoise3PeriodicXYZ(uvw * 16.0 + float3(-5.3, 2.1, 6.7), 16.0) * 0.38;
        float bFine  = worley3PeriodicXYZ(uvw * 28.0 + float3(-2.3, 4.1, 1.7), 28.0);
        outNoise.write(float4(bMacro, bMed, wisp, bFine), gid);
    }

    // MARK: Baked cloud volumes (built once at renderer init, each in its own layer frame, periodic over 6400 m in X/Z)
    //
    // - macro volumes  (rgba8): density, margin, hNorm, clearance. Deck + towers over Y [-200, 464] m, puffs over Y [36, 316] m.
    // - light volumes  (r8):    how much cloud lies toward the sun. The sun never moves in this world, so sunlight can be baked.
    constant float kSkyCloudDeckVolMinY  = -200.0;
    constant float kSkyCloudDeckVolSpanY = 664.0;
    constant float kSkyCloudPuffVolMinY  = 36.0;
    constant float kSkyCloudPuffVolSpanY = 280.0;
    constant float kSkyCloudPuffLightMinY  = -104.0;
    constant float kSkyCloudPuffLightSpanY = 432.0;

    // Below these macro margins even the tallest noise lobe (first) or wisp fringe (second) in `sculptSkyCloud` stays invisible.
    constant float kSkyCloudCullMargin = -0.22;
    constant float kSkyCloudWispCullMargin = -0.40;
    constant float kSkyCloudMaxClearance = 400.0;
    constant float kSkyCloudPuffLobeScale = 2.0;
    // Sunward optical depth when every sample toward the sun is solid cloud (integral of the weights in `bakeSkyCloudSunlight`).
    constant float kSkyCloudFullSunTau = 5.67;

    inline float3 skyCloudDeckUVW(float3 deckPos) {
        return float3(deckPos.x * (1.0 / 6400.0), (deckPos.y - kSkyCloudDeckVolMinY) * (1.0 / kSkyCloudDeckVolSpanY), deckPos.z * (1.0 / 6400.0));
    }

    inline float3 skyCloudPuffUVW(float3 puffPos) {
        return float3(puffPos.x * (1.0 / 6400.0), (puffPos.y - kSkyCloudPuffVolMinY) * (1.0 / kSkyCloudPuffVolSpanY), puffPos.z * (1.0 / 6400.0));
    }

    // `layer`: 0 = deck + towers, 1 = puffs.
    kernel void bakeSkyCloudMacroVolume(
        texture3d<float, access::write> outVol [[texture(0)]],
        constant uint& layer [[buffer(0)]],
        uint3 gid [[thread_position_in_grid]]
    ) {
        float3 dim = float3(outVol.get_width(), outVol.get_height(), outVol.get_depth());
        float3 uvw = (float3(gid) + 0.5) / dim;
        bool isPuff = (layer == 1u);
        float3 pos = float3(
            uvw.x * 6400.0,
            isPuff ? (kSkyCloudPuffVolMinY + uvw.y * kSkyCloudPuffVolSpanY) : (kSkyCloudDeckVolMinY + uvw.y * kSkyCloudDeckVolSpanY),
            uvw.z * 6400.0
        );
        SkyCloudMacroResult m = evalSkyCloudMacroLayers(pos, pos, !isPuff, isPuff, false);
        outVol.write(float4(clamp(m.density, 0.0, 1.0), clamp((m.margin + 1.0) * 0.5, 0.0, 1.0), clamp(m.hNorm, 0.0, 1.0), 0.0), gid);
    }

    // One axis of a separable Euclidean distance transform: distance (m) from each voxel centre to the nearest voxel whose
    // margin could hold visible cloud. `axisAndReach` = (axis, reach in voxels, 1 on the first pass), `voxel` = voxel size (m).
    kernel void bakeSkyCloudClearanceAxis(
        texture3d<float, access::read> macroVol [[texture(0)]],
        texture3d<float, access::read> prevDist [[texture(1)]],
        texture3d<float, access::write> outDist [[texture(2)]],
        constant int4& axisAndReach [[buffer(0)]],
        constant float4& voxel [[buffer(1)]],
        uint3 gid [[thread_position_in_grid]]
    ) {
        int3 dim = int3(outDist.get_width(), outDist.get_height(), outDist.get_depth());
        int axis = axisAndReach.x;
        float best = kSkyCloudMaxClearance;
        for (int k = -axisAndReach.y; k <= axisAndReach.y; k++) {
            int3 q = int3(gid);
            q[axis] += k;
            if (axis == 1) {
                if (q.y < 0 || q.y >= dim.y) { continue; }
            } else {
                q[axis] = (q[axis] % dim[axis] + dim[axis]) % dim[axis];
            }
            float along = float(k) * voxel[axis];
            float prev;
            if (axisAndReach.z == 1) {
                prev = (macroVol.read(uint3(q)).g * 2.0 - 1.0 > kSkyCloudWispCullMargin - 0.01) ? 0.0 : kSkyCloudMaxClearance;
            } else {
                prev = prevDist.read(uint3(q)).r;
            }
            best = min(best, sqrt(prev * prev + along * along));
        }
        outDist.write(float4(best), gid);
    }

    // Packs the finished clearance into the macro volume's alpha. A trilinear lookup mixes voxels up to one voxel diagonal away and
    // a cloud sample may sit one more diagonal from an occupied centre, so two diagonals are subtracted to stay conservative.
    kernel void packSkyCloudMacroVolume(
        texture3d<float, access::read> macroVol [[texture(0)]],
        texture3d<float, access::read> distVol [[texture(1)]],
        texture3d<float, access::write> outVol [[texture(2)]],
        constant float4& voxel [[buffer(1)]],
        uint3 gid [[thread_position_in_grid]]
    ) {
        float clearance = max(0.0, distVol.read(gid).r - 2.0 * length(voxel.xyz));
        outVol.write(float4(macroVol.read(gid).rgb, clearance * (1.0 / kSkyCloudMaxClearance)), gid);
    }

    struct SkyCloudLayers {
        float3 deckPos;
        float3 puffPos;
        float4 deck; // density, margin, hNorm, clearance (m)
        float4 puff;
    };

    inline SkyCloudLayers sampleSkyCloudLayers(
        float3 worldPos,
        float t,
        texture3d<float> deckTowerVolTex,
        texture3d<float> puffVolTex
    ) {
        constexpr sampler volSampler(coord::normalized, filter::linear, s_address::repeat, t_address::clamp_to_edge, r_address::repeat);
        SkyCloudLayers l;
        l.deckPos = skyCloudDeckFrame(worldPos, t);
        l.puffPos = skyCloudPuffFrame(worldPos, t);
        l.deck = deckTowerVolTex.sample(volSampler, skyCloudDeckUVW(l.deckPos), level(0.0));
        l.deck.y = l.deck.y * 2.0 - 1.0;
        l.deck.w *= kSkyCloudMaxClearance;
        float offBand = max(kSkyCloudPuffVolMinY - worldPos.y, worldPos.y - (kSkyCloudPuffVolMinY + kSkyCloudPuffVolSpanY));
        if (offBand > 0.0) {
            l.puff = float4(0.0, -1.0, 0.5, offBand);
        } else {
            l.puff = puffVolTex.sample(volSampler, skyCloudPuffUVW(l.puffPos), level(0.0));
            l.puff.y = l.puff.y * 2.0 - 1.0;
            l.puff.w *= kSkyCloudMaxClearance;
        }
        return l;
    }

    // Merged macro lookup for callers that only need the smooth field (ribbons, waterfalls).
    inline SkyCloudMacroResult evalSkyCloudMacroVol(
        float3 worldPos,
        float t,
        texture3d<float> deckTowerVolTex,
        texture3d<float> puffVolTex
    ) {
        SkyCloudMacroResult res;
        res.density = 0.0;
        res.margin = -1.0;
        res.hNorm = (worldPos.y > 0.0) ? 1.0 : 0.0;
        res.updraftMS = 0.0;
        if (worldPos.y < -200.0 || worldPos.y > 460.0) {
            return res;
        }
        SkyCloudLayers l = sampleSkyCloudLayers(worldPos, t, deckTowerVolTex, puffVolTex);
        res.density = max(l.deck.x, l.puff.x);
        res.margin  = max(l.deck.y, l.puff.y);
        res.hNorm   = mix(l.deck.z, l.puff.z, smoothstep(-0.12, 0.12, l.puff.y - l.deck.y));
        return res;
    }

    // Carves cauliflower lobes (80, 40, 20, 10 and 6 m) into one layer's macro shape. `footprint` is the size (m) of the region this
    // sample stands for; it picks the noise mip, so lobes too small for the step or pixel fade out instead of shimmering.
    // `lobeScale` 2 halves every lobe, which suits the small puffs (both tile sizes still divide 6400 m).
    inline float sculptSkyCloud(
        float3 layerPos,
        float4 macro,
        float lobeScale,
        float footprint,
        texture3d<float> cloudNoise3DTex,
        thread float& outSculpted,
        thread float& outBillow
    ) {
        constexpr sampler noiseSampler(coord::normalized, filter::linear, mip_filter::linear, address::repeat);
        float3 lobePos = layerPos * lobeScale;
        footprint *= lobeScale;
        float4 broad = cloudNoise3DTex.sample(noiseSampler, lobePos * float3(1.0 / 640.0, 1.0 / 560.0, 1.0 / 640.0), level(log2(max(footprint, 0.1) * (192.0 / 640.0))));
        float3 fine = float3(0.5);
        if (footprint < 24.0) {
            fine = cloudNoise3DTex.sample(noiseSampler, lobePos * (1.0 / 160.0), level(log2(max(footprint, 0.1) * (192.0 / 160.0)))).rga;
        }
        float billow = smoothstep(0.22, 0.78, broad.r * 0.36 + broad.g * 0.24 + fine.r * 0.19 + fine.g * 0.13 + fine.b * 0.08);
        // Lobes bulge most around the macro surface. They calm down inside, and outside so that no loose balls float off the edge.
        float amplitude = mix(mix(0.58, 0.95, smoothstep(-0.28, 0.02, macro.y)), 0.45, smoothstep(0.15, 0.60, macro.y));
        float sculpted = macro.y - 0.10 + (billow - 0.52) * amplitude;
        // Crisp edges on sunlit crowns, softer ones on the flat bases.
        float dens = smoothstep(0.0, mix(0.22, 0.10, smoothstep(0.12, 0.38, macro.z)), sculpted);
        if (layerPos.y < -122.0 && macro.x < 0.48) {
            dens *= 0.42; // thin shreds on the rift floor
        }
        outSculpted = sculpted;
        outBillow = billow;
        return dens;
    }

    // Full cloud density at a point: both layers sculpted in their own frames, denser one wins.
    inline float skyCloudDensity(
        SkyCloudLayers l,
        float footprint,
        float cullMargin,
        texture3d<float> cloudNoise3DTex,
        thread float& outSculpted,
        thread float& outBillow
    ) {
        float dens = 0.0;
        outSculpted = -1.0;
        outBillow = 0.5;
        if (l.deck.y > cullMargin) {
            dens = sculptSkyCloud(l.deckPos, l.deck, 1.0, footprint, cloudNoise3DTex, outSculpted, outBillow);
        }
        if (l.puff.y > cullMargin) {
            float sculpted, billow;
            float puffDens = sculptSkyCloud(l.puffPos, l.puff, kSkyCloudPuffLobeScale, footprint, cloudNoise3DTex, sculpted, billow);
            dens = max(dens, puffDens);
            if (sculpted > outSculpted) {
                outSculpted = sculpted;
                outBillow = billow;
            }
        }
        return dens;
    }

    // Wind-feathered edge wisps near the camera (exact integer torus wraps under the (0.8,-0.6) basis: 5120*3/1280=12, 3840*11/1280=33).
    // `wispOffset` only grows, so workouts can liven the filaments without ever moving a cloud.
    inline float feathersSkyCloudEdge(
        float dens,
        float sculpted,
        float3 layerPos,
        float viewDist,
        float wispOffset,
        float cloudEnergy,
        texture3d<float> cloudNoise3DTex
    ) {
        float wispW = 1.0 - smoothstep(200.0, 440.0, viewDist);
        if (wispW <= 0.02 || sculpted <= -0.22 || dens >= 0.84) {
            return dens;
        }
        constexpr sampler noiseSampler(coord::normalized, filter::linear, mip_filter::linear, address::repeat);
        const float2 windPerp = float2(0.60, 0.80);
        float2 wf = float2(
            (dot(layerPos.xz, kSkyCloudWindDir) + wispOffset * 3.4) * (3.0 / 1280.0),
            dot(layerPos.xz, windPerp) * (11.0 / 1280.0)
        );
        float streak = cloudNoise3DTex.sample(noiseSampler, float3(wf.x, layerPos.y * (1.0 / 110.0), wf.y), level(0.0)).b;
        float filament = smoothstep(0.24, 0.82, streak);
        filament *= filament;
        float wispAmp = mix(1.0, 1.24, clamp(cloudEnergy, 0.0, 1.0));
        float edgeMask = 1.0 - smoothstep(0.18, 0.80, dens);
        dens = max(0.0, dens - (1.0 - filament) * 0.26 * wispW * edgeMask * wispAmp);
        float fringe = smoothstep(-0.20, 0.04, sculpted) * (1.0 - smoothstep(0.08, 0.35, sculpted));
        return clamp(dens + filament * fringe * wispW * 0.32 * wispAmp, 0.0, 1.0);
    }

    inline float skyCloudCreviceAO(float billow, float hNorm) {
        return clamp(0.16 + 0.84 * smoothstep(0.08, 0.88, billow) * (0.28 + 0.72 * hNorm), 0.14, 1.0);
    }

    // Weighted share of cloud on the 400 m toward the sun, detail included. The weight 0.055 / (1 + d/45) per metre fades with distance,
    // standing in for light scattered back into the beam. Samples are spaced so each carries the same weight, so the result is a plain mean.
    kernel void bakeSkyCloudSunlight(
        texture3d<float> macroVol [[texture(0)]],
        texture3d<float> cloudNoise3DTex [[texture(1)]],
        texture3d<float, access::write> outLight [[texture(2)]],
        constant uint& layer [[buffer(0)]],
        constant float4& sunDir [[buffer(1)]],
        uint3 gid [[thread_position_in_grid]]
    ) {
        constexpr sampler volSampler(coord::normalized, filter::linear, s_address::repeat, t_address::clamp_to_edge, r_address::repeat);
        float3 uvw = (float3(gid) + 0.5) / float3(outLight.get_width(), outLight.get_height(), outLight.get_depth());
        bool isPuff = (layer == 1u);
        float3 pos = float3(
            uvw.x * 6400.0,
            isPuff ? (kSkyCloudPuffLightMinY + uvw.y * kSkyCloudPuffLightSpanY) : (kSkyCloudDeckVolMinY + uvw.y * kSkyCloudDeckVolSpanY),
            uvw.z * 6400.0
        );
        const int kSteps = 24;
        const float kLogSpan = 2.2907; // ln(1 + 400/45)
        float sum = 0.0;
        for (int i = 0; i < kSteps; i++) {
            float d = 45.0 * (exp((float(i) + 0.5) * (kLogSpan / float(kSteps))) - 1.0);
            float3 q = pos + sunDir.xyz * d;
            float3 quvw = isPuff ? skyCloudPuffUVW(q) : skyCloudDeckUVW(q);
            if (quvw.y < 0.0 || quvw.y > 1.0) { continue; }
            float4 macro = macroVol.sample(volSampler, quvw, level(0.0));
            macro.y = macro.y * 2.0 - 1.0;
            if (macro.y > kSkyCloudCullMargin) {
                float sculpted, billow;
                sum += sculptSkyCloud(q, macro, isPuff ? kSkyCloudPuffLobeScale : 1.0, 4.0 + d * 0.08, cloudNoise3DTex, sculpted, billow);
            }
        }
        outLight.write(float4(sum / float(kSteps)), gid);
    }

    // Optical depth from a point toward the sun through both layers.
    inline float skyCloudSunTau(
        float3 deckPos,
        float3 puffPos,
        texture3d<float> deckLightTex,
        texture3d<float> puffLightTex
    ) {
        constexpr sampler volSampler(coord::normalized, filter::linear, s_address::repeat, t_address::clamp_to_edge, r_address::repeat);
        float tau = 0.0;
        if (deckPos.y < kSkyCloudDeckVolMinY + kSkyCloudDeckVolSpanY) {
            tau += deckLightTex.sample(volSampler, skyCloudDeckUVW(deckPos), level(0.0)).r;
        }
        if (puffPos.y < kSkyCloudPuffLightMinY + kSkyCloudPuffLightSpanY) {
            float3 uvw = float3(puffPos.x * (1.0 / 6400.0), (puffPos.y - kSkyCloudPuffLightMinY) * (1.0 / kSkyCloudPuffLightSpanY), puffPos.z * (1.0 / 6400.0));
            tau += puffLightTex.sample(volSampler, uvw, level(0.0)).r;
        }
        return min(tau, 1.0) * kSkyCloudFullSunTau;
    }

    // Cloud shadow on islands, wildlife and the aircraft: the same baked sunlight that shades the clouds, so shadows always match them.
    float evalSkyIslandsCloudShadow(float3 worldPos, float t, texture3d<float> deckLightTex, texture3d<float> puffLightTex) {
        float tau = skyCloudSunTau(skyCloudDeckFrame(worldPos, t), skyCloudPuffFrame(worldPos, t), deckLightTex, puffLightTex);
        return mix(0.22, 1.0, exp(-tau * 2.4));
    }

    // Distance between consecutive rungs of the ladder every cloud ray samples on. It depends on distance alone.
    inline float skyCloudRung(float s, float scale) {
        return clamp((1.5 + s * 0.0125) * scale, 1.5, 48.0);
    }

    // Sunward optical depth for shading a visible cloud sample: one detailed tap close by keeps each lobe crisp, and the baked
    // light volume supplies everything further along the beam.
    inline float skyCloudShadingSunTau(
        SkyCloudLayers l,
        float billowHere,
        float3 worldPos,
        float t,
        float3 sunD,
        float footprint,
        float viewDist,
        texture3d<float> cloudNoise3DTex,
        texture3d<float> deckTowerVolTex,
        texture3d<float> puffVolTex,
        texture3d<float> deckLightTex,
        texture3d<float> puffLightTex
    ) {
        const float kNearTap = 9.0;
        const float kNearSpan = 20.0;
        float farTau = skyCloudSunTau(l.deckPos + sunD * kNearSpan, l.puffPos + sunD * kNearSpan, deckLightTex, puffLightTex);
        float nearW = 1.0 - smoothstep(1200.0, 2000.0, viewDist);
        float nearTau = 0.45;
        if (nearW > 0.0) {
            SkyCloudLayers ln = sampleSkyCloudLayers(worldPos + sunD * kNearTap, t, deckTowerVolTex, puffVolTex);
            float sculpted, billow;
            float dens = skyCloudDensity(ln, footprint, kSkyCloudCullMargin, cloudNoise3DTex, sculpted, billow);
            nearTau = mix(nearTau, dens * (0.90 + 2.2 * max(0.0, billow - billowHere)), nearW);
        }
        return nearTau + farTau;
    }

    // Physically-inspired multiple-scattering daylight shading for 3D volumetric clouds:
    // sparkling pure sunlit white crowns, backlit silver linings, crisp cauliflower dome self-shadowing,
    // rich cool slate-blue/cerulean shadowed undersides & canyon walls, and living directional whiteout inside clouds!
    inline float3 evalSkyCloudShading(
        SkyCloudMacroResult m,
        float dens,
        float creviceAO,
        float b0Here,
        float stepTau,
        float viewDist,
        float camImmersion,
        float sunTau,
        float sunDot,
        float phasePrimary,
        float phaseMulti,
        float sunGlowPow,
        float rimSunPow,
        float cloudWeather = 0.0
    ) {
        float w = pow(clamp(cloudWeather, 0.0, 1.0), 0.90);
        float macroSelfShadow = (1.0 - m.hNorm) * mix(1.06, 1.48, w) + (1.0 - creviceAO) * mix(1.12, 1.42, w);
        float lightTau = sunTau + macroSelfShadow;

        float attenPrimary = exp(-lightTau);
        float attenMulti   = exp(-lightTau * 0.38) * mix(0.35, 0.22, w);
        float attenDeep    = exp(-lightTau * 0.14) * mix(0.24, 0.15, w);

        float powder = 1.0 - exp(-stepTau * 2.6);
        float powderMod = mix(1.0, 0.66 + 0.54 * powder, 0.46 * (1.0 - sunDot * 0.62));

        // Radiant bright sunlit white cumulus crowns in Recovery (0) -> dramatic brooding slate thunderheads
        // with crisp electric silver-lit upper rims in Threshold/VO2 (1)!
        float3 primaryTint = mix(float3(2.48, 2.44, 2.34), float3(1.16, 1.24, 1.44), w);
        float3 multiTint   = mix(float3(0.88, 0.98, 1.16), float3(0.34, 0.42, 0.58), w);
        float3 deepTint    = mix(float3(0.15, 0.33, 0.69), float3(0.05, 0.10, 0.22), w);
        float crownRimBoost = 1.0 + 0.34 * w * smoothstep(0.45, 0.92, m.hNorm);
        float3 directScatter = primaryTint * (attenPrimary * powderMod * phasePrimary * crownRimBoost)
                             + multiTint * (attenMulti * phaseMulti)
                             + deepTint * (attenDeep * (1.0 - attenPrimary * 0.82));

        float3 calmAmb  = mix(float3(0.075, 0.21, 0.52), float3(0.28, 0.48, 0.88), smoothstep(0.05, 0.86, m.hNorm));
        float3 stormAmb = mix(float3(0.022, 0.038, 0.082), float3(0.095, 0.135, 0.235), smoothstep(0.05, 0.86, m.hNorm));
        float3 amb = mix(calmAmb, stormAmb, w);
        amb *= (0.40 + 0.60 * creviceAO) * (0.46 + 0.54 * m.hNorm) * mix(1.14, 0.16, attenPrimary);

        float rimMask = (1.0 - smoothstep(0.14, 0.62, dens)) * rimSunPow * smoothstep(0.20, 0.88, m.hNorm);
        float3 rimTint = mix(float3(1.90, 1.92, 1.88), float3(2.15, 2.22, 2.38), w);
        float3 silverRim = rimTint * rimMask * (0.42 + 0.58 * attenPrimary) * mix(0.54, 1.18, w);

        float3 outRad = directScatter + amb + silverRim;

        float nearLensLift = (1.0 - smoothstep(1.5, 22.0, viewDist)) * 0.24;
        float immersionW = clamp(camImmersion * 0.86 + nearLensLift * (0.25 + 0.75 * camImmersion), 0.0, 0.88);
        if (immersionW > 0.001) {
            float sunlitCore = smoothstep(0.08, 0.84, m.hNorm * 0.52 + attenPrimary * 0.24 + sunGlowPow);
            float eddyMod = 0.88 + 0.24 * clamp(b0Here, 0.0, 1.0);
            float3 calmWhiteout  = mix(float3(1.30, 1.40, 1.56), float3(2.26, 2.24, 2.18), sunlitCore);
            float3 stormWhiteout = mix(float3(0.46, 0.54, 0.68), float3(0.96, 1.04, 1.16), sunlitCore);
            float3 whiteoutCol = mix(calmWhiteout, stormWhiteout, w) * eddyMod;
            outRad = mix(outRad, whiteoutCol, immersionW);
        }

        return max(outRad, float3(0.0));
    }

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

    // MARK: - Fullscreen Sky Pass

    vertex SkyOut skyVertex(uint vid [[vertex_id]]) {
        // Fullscreen triangle covering NDC [-1, 1]
        float2 positions[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        SkyOut out;
        // Reversed-Z far plane sits at z = 0.0 (depth write disabled via skyDepthState)
        out.clipPos = float4(positions[vid], 0.0, 1.0);
        out.ndc = positions[vid];
        return out;
    }

    fragment SceneFragOut skyFragment(SkyOut in [[stage_in]], constant RideUniforms& u [[buffer(0)]]) {
        // Reconstruct world-space ray direction from NDC at the Reversed-Z far plane (z = 0.0)
        float4 farClip = float4(in.ndc.x, in.ndc.y, 0.0, 1.0);
        float4 worldFar = u.invViewProjection * farClip;
        float3 rayDir = normalize(worldFar.xyz / worldFar.w - u.cameraPos.xyz);

        int style = int(round(u.forwardDir.w));
        bool isAlpine = (style == 1);
        bool isRiverValley = (style == 2);
        bool isSkyIslands = (style == 3);
        float t = u.cameraPos.w;
        float3 sunD = normalize(u.sunDir.xyz);

        float3 col;
        if (isSkyIslands) {
            float skyEnergy = evalSkyWorkoutEnergy(u.skyWorkoutParams);
            float skyWeather = evalSkyDomeWeather(skyEnergy, u.skyWeatherFront, rayDir, u.forwardDir.xyz);
            col = evalSkyIslandsSkyWithCirrus(rayDir, u.cameraPos.xyz, sunD, t, skyWeather, u.skyWorkoutParams.w);
            float sunDot = max(0.0, dot(rayDir, sunD));
            float discScale = mix(14.0, 4.2, pow(clamp(skyWeather, 0.0, 1.0), 0.88));
            col += mix(float3(1.00, 0.98, 0.90), float3(0.86, 0.91, 1.00), skyWeather) * smoothstep(0.9988, 0.9997, sunDot) * discScale;
        } else {
            // 1. Physical Rayleigh + Mie + Ozone Sky Dome
            col = evalPhysicalSkyBase(rayDir, sunD, isAlpine);

            // Crisp physical HDR solar disc (triggers restrained atmospheric bloom halo)
            float sunDot = max(0.0, dot(rayDir, sunD));
            float3 discCol = isAlpine ? float3(1.00, 0.96, 0.88) : float3(1.00, 0.92, 0.76);
            col += discCol * smoothstep(0.9991, 0.99975, sunDot) * (isAlpine ? 11.5 : 10.5);

            // 2. Raymarched 3D Volumetric Cumulus + High-Altitude Fibrous Cirrus (IGN-jittered for silky smooth TAA/MSAA!)
            float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
            col = evalVolumetricSkyClouds(col, rayDir, u.cameraPos.xyz, sunD, t, ign, isAlpine);

            // 3. True 3D Heightfield-Raymarched Multi-Kilometer Eroded Alpine Cordillera Backdrop
            col = evalDistantAlpineRanges(col, rayDir, u.cameraPos.xyz, sunD, isAlpine, isRiverValley);
        }

        SceneFragOut out;
        out.color = float4(col, 1.0);
        out.waterMask = 0.0;
        return out;
    }

    // MARK: - World Geometry Pass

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
        float4 worldPos = u.modelMatrix * float4(in.position, 1.0);
        out.worldPos = worldPos.xyz;
        out.localPos = in.position;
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

    // Physically-Based Cook-Torrance GGX Hero Cyclist & Bicycle Shader:
    // - Micro-knit cycling jersey weave + subtle pocket/collar seams + Charlie microfiber velvet sheen (+ CustomJersey atlas!)
    // - Technical Lycra bib shorts with fine satin-knit sheen & panel seam contrast (zero pitch-black flat blobs!)
    // - Brushed metallic alloy drivetrain (cassette, derailleur, disc rotors, spokes, chain, saddle rails, BOA dials)
    // - Clearcoat carbon frame & sculpted vented aero helmet with HDR Sky/Mountain Specular IBL + carbon micro-weave
    // - Natural human skin with warm dual-lobe subsurface terminator scatter & subtle specular sheen
    float3 evalCyclistPBR(
        WorldOut in,
        float3 nGeom,
        float3 viewDir,
        float3 sunD,
        float3 sunLight,
        float shadow,
        float cloudVis,
        float3 activeZoneCol,
        constant RideUniforms& u,
        texture2d<float> customJerseyTex,
        bool isAlpine
    ) {
        float riderShadow = mix(0.30, 1.0, shadow);
        float sunVis = cloudVis * riderShadow;
        float part = in.extra.w;
        float3 baseLin = srgbToLinear(in.color.rgb);
        float3 lp = in.localPos;

        if (part > 0.88) {
            // Bright HDR red LED taillight (emits crisp physical red glow through Kawase bloom!)
            return baseLin * 8.0;
        }

        // Rider-local orthonormal tangent basis rotated into world space -> fabric & carbon weave never rotates with course heading!
        float3 nLocal = normalize(in.localNormal);
        float3 tRefL = (abs(nLocal.y) < 0.90) ? float3(0.0, 1.0, 0.0) : float3(1.0, 0.0, 0.0);
        float3 TL = normalize(cross(tRefL, nLocal));
        float3 BL = cross(nLocal, TL);
        float3 T = normalize((u.modelMatrix * float4(TL, 0.0)).xyz);
        float3 B = normalize((u.modelMatrix * float4(BL, 0.0)).xyz);

        float3 n = nGeom;
        float3 albedo = baseLin;
        float metallic = 0.0;
        float roughness = 0.65;
        float clearcoat = 0.0;
        float clothSheen = 0.0;
        float sssWeight = 0.0;
        float microAO = 1.0;

        if (part > 0.62) {
            // Technical cycling jersey (custom photo texture, solid custom color, or active training zone color)
            bool isCloth = (in.extra.z > 1.5);
            if (isCloth) {
                if (u.markerParams.w > 0.5 && u.markerParams.w < 1.5) {
                    constexpr sampler jSamp(address::clamp_to_edge, filter::linear, mip_filter::linear, max_anisotropy(8));
                    albedo = customJerseyTex.sample(jSamp, in.uv).rgb;
                } else {
                    float3 jerseySRGB = (u.markerParams.w > 1.5)
                        ? in.color.rgb
                        : mix(in.color.rgb * 0.86, activeZoneCol, isAlpine ? 0.80 : 0.78);
                    // Subtle sewn vertical pocket divider seams & reflective top lip in rider-local space (heading-invariant!)
                    float backFacing = smoothstep(0.18, 0.58, nLocal.z);
                    float seamX = abs(abs(lp.x) - 0.056);
                    float pocketBand = smoothstep(0.20, 0.23, in.extra.y) * (1.0 - smoothstep(0.33, 0.35, in.extra.y));
                    float pocketStitch = (1.0 - smoothstep(0.002, 0.008, seamX)) * pocketBand * backFacing;
                    // Razor-thin reflective micro-piping right along the interpolated rear pocket top lip (t == 0.34)
                    float pocketLip = exp(-pow((in.extra.y - 0.34) / 0.007, 2.0)) * smoothstep(0.115, 0.065, abs(lp.x)) * smoothstep(0.28, 0.65, nLocal.z);
                    jerseySRGB *= (1.0 - pocketStitch * 0.22);
                    jerseySRGB = mix(jerseySRGB, float3(0.92, 0.94, 0.98), pocketLip * 0.38);
                    albedo = srgbToLinear(jerseySRGB);
                }
                // Garment-UV-locked breathable jersey micro-knit texture (never swims or rotates with course heading!)
                float weaveU = sin(in.uv.x * 420.0);
                float weaveV = sin(in.uv.y * 420.0);
                float knit = 0.5 + 0.5 * (weaveU * weaveV);
                float fabricMottle = vnoise2(in.uv * 28.0);
                albedo *= (0.95 + 0.08 * knit) * (0.96 + 0.08 * fabricMottle);
                n = normalize(nGeom + (T * weaveU + B * weaveV) * 0.040);
                roughness = 0.74;
                clothSheen = 0.26;
                // Subtle AO near underarms / hem / collar crease
                microAO = 0.88 + 0.12 * smoothstep(0.16, 0.30, in.extra.y);
            } else {
                // Gloss painted aero helmet central dorsal stripe (uses clearcoat gloss, not fabric!)
                albedo = srgbToLinear(mix(in.color.rgb * 0.85, activeZoneCol, 0.82));
                roughness = 0.18;
                clearcoat = 0.85;
            }
        } else if (part > 0.46) {
            // Clearcoat gloss polycarbonate helmet, painted aero carbon frame, rims, shoes & sunglasses
            float lum = dot(baseLin, float3(0.2126, 0.7152, 0.0722));
            bool isCarbonFrame = (in.extra.y < 1.5) && (lum < 0.16);
            if (isCarbonFrame) {
                // Subtle 2x2 twill carbon-fiber micro-weave shimmer on dark aero frame & deep rims
                float twill = sin((lp.x + lp.y) * 210.0) * sin((lp.z - lp.y) * 210.0);
                albedo *= (0.94 + 0.12 * (0.5 + 0.5 * twill));
                n = normalize(nGeom + (T * twill) * 0.03);
                roughness = 0.26;
                clearcoat = 0.70;
            } else {
                // Gloss polycarbonate aero helmet shell, cycling shoes & bidons
                roughness = 0.16;
                clearcoat = 0.90;
            }
        } else if (part > 0.34) {
            // Brushed metallic alloy: 11-speed cassette, rear derailleur, disc rotors, spokes, chain, saddle rails & BOA dials
            float brush = (vnoise3(lp * 95.0) - 0.5) * 0.10;
            albedo = clamp(baseLin * (0.95 + brush), float3(0.05), float3(0.98));
            metallic = 0.90;
            roughness = 0.24;
        } else if (part > 0.16) {
            // Natural warm human skin (muscular calves/arms/neck: dual-lobe SSS + subtle healthy skin sheen!)
            float skinMicro = (vnoise3(lp * 42.0) - 0.5) * 0.04;
            albedo = max(float3(0.004), baseLin * (1.0 + skinMicro));
            roughness = 0.48;
            sssWeight = 1.0;
        } else if (part > 0.06) {
            // Technical Lycra cycling bib shorts (smooth satin compression knit + UV-locked pelvis weave so legs never swim!)
            float sideSeam = 1.0 - smoothstep(0.003, 0.011, abs(abs(lp.x) - 0.128));
            float hasUV = step(0.001, dot(in.uv, in.uv));
            float knitU = sin(in.uv.x * 380.0);
            float knitV = sin(in.uv.y * 380.0);
            float lycraMicro = mix(0.5, 0.5 + 0.5 * (knitU * knitV), hasUV);
            albedo = baseLin * (0.94 + 0.10 * lycraMicro) * (1.0 - sideSeam * 0.18);
            n = normalize(nGeom + (T * knitU + B * knitV) * (0.028 * hasUV));
            roughness = 0.56;
            clothSheen = 0.22;
            // Grounded saddle/inner-thigh crease AO in rider-local space
            float innerCrease = smoothstep(0.06, 0.0, abs(lp.x)) * smoothstep(0.0, -0.55, nLocal.y);
            microAO = 1.0 - innerCrease * 0.28;
        } else {
            // Matte rubber tires, bar tape, saddle shell, gloves, helmet EPS vents/cradle, hair, socks
            float grip = (vnoise3(lp * 80.0) - 0.5) * 0.08;
            albedo = max(float3(0.004), baseLin * (1.0 + grip));
            roughness = 0.82;
        }

        // Cook-Torrance GGX Direct + Analytical Sky/Mountain IBL + Cloth Sheen + Skin SSS
        float ndlRaw = dot(n, sunD);
        float ndl = max(0.0, ndlRaw) * sunVis;
        float wrapNdl = clamp((ndlRaw + (sssWeight > 0.5 ? 0.38 : 0.24)) / (sssWeight > 0.5 ? 1.38 : 1.24), 0.0, 1.0) * sunVis;
        float ndv = clamp(dot(n, viewDir), 0.025, 1.0);
        float3 H = normalize(sunD + viewDir);
        float ndh = max(0.0, dot(n, H));
        float vdh = clamp(dot(viewDir, H), 0.0, 1.0);

        float a = roughness * roughness;
        float a2 = max(a * a, 0.0012);
        float denomD = ndh * ndh * (a2 - 1.0) + 1.0;
        float D = a2 / max(1e-4, 3.14159265 * denomD * denomD);
        float kG = ((roughness + 1.0) * (roughness + 1.0)) * 0.125;
        float Gv = ndv / (ndv * (1.0 - kG) + kG);
        float Gl = max(0.001, max(0.0, ndlRaw)) / (max(0.001, max(0.0, ndlRaw)) * (1.0 - kG) + kG);
        float G = Gv * Gl;
        float3 F0 = mix(float3(0.04), albedo, metallic);
        float3 F = F0 + (1.0 - F0) * pow(max(0.0, 1.0 - vdh), 5.0);
        float3 specDirect = (D * G * F) / max(0.001, 4.0 * ndv * max(0.05, max(0.0, ndlRaw))) * ndl;

        // Optional clearcoat lobe for aero helmet shell & gloss painted carbon frame
        float3 coatSpec = float3(0.0);
        if (clearcoat > 0.01) {
            float ca2 = 0.0032;
            float cDen = ndh * ndh * (ca2 - 1.0) + 1.0;
            float cD = ca2 / max(1e-4, 3.14159265 * cDen * cDen);
            float cF = 0.04 + 0.96 * pow(max(0.0, 1.0 - vdh), 5.0);
            coatSpec = float3(cD * cF * 0.22 * clearcoat * ndl);
        }

        // Diffuse + IBL (energy-conserving dielectric vs metallic split)
        float3 kD = (1.0 - F) * (1.0 - metallic);
        float3 diffIBL = evalDiffuseIBL(n, isAlpine);
        float3 specIBL = evalSpecularIBL(reflect(-viewDir, n), roughness, sunD, isAlpine);
        float3 F_ibl = F0 + (max(float3(1.0 - roughness), F0) - F0) * pow(max(0.0, 1.0 - ndv), 4.4);
        float envShadow = mix(0.52, 1.0, riderShadow);

        float3 directDiff = (sssWeight > 0.5)
            ? (sunLight * wrapNdl * 0.96 + float3(0.28, 0.075, 0.032) * (1.0 - wrapNdl) * smoothstep(-0.35, 0.45, ndlRaw) * 0.72 * sunVis)
            : (sunLight * mix(ndl, wrapNdl, clothSheen > 0.01 ? 0.65 : 0.15) * 0.96);

        float3 col = (albedo * kD * (diffIBL * 0.95 + directDiff) + specIBL * F_ibl * envShadow * (0.65 + 0.45 * metallic + 0.35 * clearcoat)) * microAO
                   + sunLight * (specDirect + coatSpec);

        // Microfiber cloth grazing sheen (gives cycling jersey & Lycra bib shorts authentic fabric rim!)
        if (clothSheen > 0.01) {
            float sheenRim = pow(1.0 - ndv, 3.2) * clothSheen;
            float3 sheenTint = mix(diffIBL, albedo * 1.45 + diffIBL * 0.6, 0.55);
            col += sheenTint * sheenRim * (0.65 + 0.35 * sunVis) * microAO;
        }
        return col;
    }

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
        float relH = in.extra.y;
        float emissive = in.extra.w;
        float t = u.cameraPos.w;
        float3 n = normalize(in.worldNormal);
        float3 sunD = normalize(u.sunDir.xyz);
        float3 activeZoneCol = u.zoneColor.rgb;
        float3 localZoneCol = in.color.rgb;
        float distAlongRoad = in.uv.y;
        float roadU = in.uv.x;
        float3 dPdxW = dfdx(in.worldPos);
        float3 dPdyW = dfdy(in.worldPos);
        float2 dUVdxW = dfdx(in.uv);
        float2 dUVdyW = dfdy(in.uv);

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

                // Very subtle natural gravel-edge transition into earthy mossy verge & grass
                float vergeJitter = (fbm2(wp * 0.75) - 0.5) * 0.16;
                float uEdge = abs(roadU) + vergeJitter;
                float3 earthBank = float3(0.35, 0.31, 0.23) + (medGravel - 0.5) * 0.08;
                float3 vergeGrass = mix(float3(0.19, 0.39, 0.13), float3(0.29, 0.46, 0.15), macroTone);
                float bankT = smoothstep(0.88, 1.12, uEdge);
                float grassT = smoothstep(0.95, 1.22, uEdge) * (0.68 + 0.32 * medGravel);
                float3 shoulderCol = mix(earthBank, vergeGrass, grassT);
                float3 roadAlbedo = mix(baseGravel, shoulderCol, bankT);

                // Subtle gravel surface micro-bump normal so sunlight models the aggregate & track contour
                float bEps = 0.09;
                float gC = vnoise2(wp * 11.5) * 0.55 + medGravel * 0.45;
                float gX = vnoise2((wp + float2(bEps, 0.0)) * 11.5) * 0.55 + fbm2((wp + float2(bEps, 0.0)) * 1.45) * 0.45;
                float gZ = vnoise2((wp + float2(0.0, bEps)) * 11.5) * 0.55 + fbm2((wp + float2(0.0, bEps)) * 1.45) * 0.45;
                // Photographic 1K mipmapped crushed-gravel PBR detail (dual-octave anti-tiled)
                float gravelScale = 0.52;
                WorldPBRSample pbrGravel = sampleWorldPBRNoTile(
                    worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_GRAVEL,
                    wp * gravelScale, dPdxW.xz * gravelScale, dPdyW.xz * gravelScale, macroTone
                );
                float gravelTexW = (1.0 - bankT * 0.85);
                float bumpStrength = mix(0.24, 0.52, looseness) * (1.0 - bankT * 0.5);
                float3 gravelN = normalize(n + float3((gC - gX) * bumpStrength, 0.0, (gC - gZ) * bumpStrength));
                gravelN = perturbHorizontalNormal(gravelN, pbrGravel.normalTS, mix(0.46, 0.82, looseness) * gravelTexW);

                // Gentle dappled sunlight + soft roadside shadows + real directional tree/rider shadows
                float treeEdgeShade = smoothstep(0.55, 1.02, abs(roadU)) * (0.14 * fbm2(wp * 0.18));
                float ndl = max(0.0, dot(gravelN, sunD)) * sunVis * (1.0 - treeEdgeShade);
                float3 halfVec = normalize(sunD + viewDir);
                float pbrRough = clamp(pbrGravel.roughness, 0.45, 0.96);
                float spec = pow(max(0.0, dot(gravelN, halfVec)), mix(28.0, 12.0, pbrRough))
                           * (0.018 + 0.032 * trackMask + (1.0 - pbrRough) * 0.025) * (1.0 - bankT) * shadow;
                float contactAO = bikeContactAO(roadU, 4.6, distAlongRoad, u.rideParams.x, u.wildlifeParams.z, u.wildlifeParams.w);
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
                float fwWP       = max(0.001, max(fwidth(wp.x), fwidth(wp.y)));
                float fw3        = max(0.002, length(fwidth(in.worldPos)));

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
                if (distFromRoad < 32.0 && relH < 10.0 && wetness < 0.25 && n.y > 0.86) {
                    float flw = hash12(floor(wp * 2.2));
                    if (flw > 0.966) {
                        float3 petal = (flw > 0.986) ? float3(0.96, 0.84, 0.26) : float3(0.95, 0.95, 0.90);
                        meadow = mix(meadow, petal, 0.52 * smoothstep(32.0, 8.0, distFromRoad));
                    }
                }

                // Soft gravelly earth transition right at road shoulder seam (5.4..6.9m)
                float vergeSoil = 1.0 - smoothstep(5.4, 6.9, distFromRoad);
                float3 soilCol = float3(0.34, 0.32, 0.24) * (0.86 + 0.28 * fineBlade);
                float3 albedo = mix(meadow, soilCol, vergeSoil * 0.42);

                // 2. Organic river cobble bars, mossy wet banks & multicolored river stones (zero straight concrete curb!)
                float bankBreakup = (fbm2(wp * 0.28 + float2(4.7, -3.1)) - 0.5) * 0.42 + (fbm2(wp * 0.95) - 0.5) * 0.18;
                float cobbleMask = smoothstep(0.24, 0.72, wetness + bankBreakup * (1.0 - smoothstep(0.68, 0.96, wetness)));
                float3 dryCobble = evalRiverCobbleBed(wp, fwWP, false);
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
                    in.worldPos, n, roadU, distAlongRoad, clamp(relH, 0.08, 1.0), halfW, fallIn, boilIn,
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

            col = naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, style == 2);
        }

        // ===========================================================
        // STYLE 3: SKY ISLANDS (Bright High-Altitude Daylight 3D Cloudscape & Floating Sky Islands)
        // ===========================================================
        else if (style == 3) {
            float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
            float skyWeather = evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz);
            float3 sunLight = evalSkySunLight(skyWeather);
            float3 dayAmb = evalDiffuseIBL(n, true) * evalSkyAmbientTint(skyWeather);

            if (matID == 7) {
                float isCliff = step(0.5, in.extra.w);
                float rawShadow = sampleShadow(in.worldPos, n, sunD, in.viewDist, u, shadowMap, 0.055);
                // Skip 3D cloud-shadow volume taps on already-shadowed surfaces and downward-facing cliff undersides
                bool canReceiveSun = (rawShadow > 0.015) && (isCliff < 0.5 ? (dot(n, sunD) > -0.18) : (dot(n, sunD) > -0.45));
                float cloudShadow = canReceiveSun ? evalSkyIslandsCloudShadow(in.worldPos, t, skyCloudDeckLightTex, skyCloudPuffLightTex) : 1.0;
                float shadow = rawShadow * cloudShadow;
                // Floating Sky Island: use wrap-invariant canonical `in.localPos` for all procedural detail & PBR UVs!
                float2 wp = in.localPos.xz;

                if (isCliff < 0.5) {
                    // Alpine High & Forest Valley Biome-Aware Elevation + Slope PBR Shading:
                    //   in.color = (wetness, gully, talus, ridge)
                    //   in.extra = (matID=7, localY, snowlineLocalY, 0.0)
                    float wetness = clamp(in.color.r, 0.0, 1.0);
                    float gully   = clamp(in.color.g, 0.0, 1.0);
                    float talus   = clamp(in.color.b, 0.0, 1.0);
                    float ridge   = clamp(in.color.a, 0.0, 1.0);
                    float localY  = in.extra.y;
                    float snowlineY = max(24.0, in.extra.z);

                    float macroPatch = fbm2(wp * 0.032);
                    float fineTuft = vnoise2(wp * 0.95);
                    float fw3 = max(0.004, length(fwidth(in.localPos)));
                    float detailFade = 1.0 - smoothstep(0.65, 3.2, fw3);

                    // 1. Lower Valleys & Wooded Forest Valley Meadows (vibrant emerald grass, mossy glades, streambanks & organic blossoms!)
                    float3 lushGreen    = float3(0.14, 0.43, 0.11);
                    float3 sunlitMeadow = float3(0.30, 0.53, 0.14);
                    float3 forestFloor  = float3(0.08, 0.24, 0.09);
                    float3 alpineTundra = float3(0.30, 0.34, 0.17);
                    float3 wetBankCol   = float3(0.10, 0.31, 0.12);
                    float3 pebbleBed    = float3(0.24, 0.26, 0.25);

                    float3 meadow = mix(lushGreen, sunlitMeadow, smoothstep(0.24, 0.78, macroPatch));
                    // Deeper mottled conifer woodland floor on mid-elevation forested foothill slopes
                    float forestMix = smoothstep(12.0, 44.0, localY) * (1.0 - wetness * 0.85) * step(snowlineY, 500.0);
                    meadow = mix(meadow, forestFloor * (0.85 + 0.30 * macroPatch), forestMix * 0.64);
                    // Subalpine olive-gold tundra band approaching treeline/rockline (organic Alpine High transition!)
                    if (snowlineY < 500.0) {
                        float tundraMix = smoothstep(snowlineY - 46.0, snowlineY - 18.0, localY + (macroPatch - 0.5) * 14.0);
                        meadow = mix(meadow, alpineTundra * (0.86 + 0.28 * fineTuft), tundraMix * 0.72);
                    }
                    // Organic soft circular wildflower clusters (jittered non-grid blossoms, anti-aliased with fw3!)
                    if (in.viewDist < 90.0 && localY < 24.0 && wetness < 0.22 && n.y > 0.88) {
                        float2 fGrid = wp * 1.45;
                        float2 fCell = floor(fGrid);
                        float2 fLoc  = fract(fGrid);
                        float h1 = hash12(fCell);
                        float h2 = hash12(fCell + float2(37.2, 19.8));
                        float2 fPos = float2(0.22 + 0.56 * h1, 0.22 + 0.56 * h2);
                        float fDist = length(fLoc - fPos);
                        float patchCluster = smoothstep(0.54, 0.82, macroPatch);
                        float bloom = (1.0 - smoothstep(0.06, 0.16, fDist)) * step(0.86, h1) * patchCluster;
                        float3 petal = (h2 > 0.52) ? float3(0.95, 0.84, 0.26) : float3(0.94, 0.94, 0.90);
                        meadow = mix(meadow, petal, bloom * 0.55 * (1.0 - smoothstep(25.0, 90.0, in.viewDist)));
                    }
                    // Organic broken riparian banks & damp pebble tarn/stream beds
                    float bankBreak = (fbm2(wp * 0.24 + float2(3.1, -5.7)) - 0.5) * 0.30;
                    float wetEff = clamp(wetness + bankBreak * (1.0 - smoothstep(0.68, 0.96, wetness)), 0.0, 1.0);
                    meadow = mix(meadow, wetBankCol, smoothstep(0.18, 0.68, wetEff) * 0.58);
                    meadow = mix(meadow, pebbleBed, smoothstep(0.72, 0.96, wetEff) * 0.76);
                    meadow *= (0.86 + 0.26 * fineTuft) * (1.0 - gully * 0.18);

                    // 2. Mid-Slopes, Steep Alpine Granite Cliffs & Talus Scree Aprons
                    float3 albedo = meadow;
                    float rockMask = 0.0;
                    float snowMask = 0.0;
                    float rockAO = 1.0;
                    float strataShelf = 0.0;
                    float3 rockNormalBoost = float3(0.0);

                    if (localY > 5.0 || n.y < 0.90 || ridge > 0.12) {
                        float rockVar = fbm2(wp * 0.026 + float2(7.4, -2.9));
                        float rockGrain = (detailFade > 0.02) ? fbm3Fast2(in.localPos * 0.16) : 0.5;
                        float strataPhase = (in.localPos.y + wp.x * 0.045 - wp.y * 0.035 + (macroPatch - 0.5) * 16.0) * 0.34;
                        strataShelf = sin(strataPhase) * smoothstep(0.26, 0.72, rockVar) * (1.0 - smoothstep(1.8, 6.2, fw3));

                        float rockBreak = (rockVar - 0.5) * 0.15 + strataShelf * 0.055;
                        // Expose dramatic Alpine granite on steep slopes (~27°+), upper ridges, and above treeline!
                        float cliffSlope = 1.0 - smoothstep(0.68, 0.88, n.y + rockBreak);
                        float elevRock = (snowlineY < 500.0)
                            ? smoothstep(snowlineY - 42.0, snowlineY - 6.0, localY + (macroPatch - 0.5) * 18.0 - gully * 12.0) * 0.96
                            : 0.0;
                        float ridgeRock = ridge * smoothstep(10.0, 32.0, localY) * 0.96;
                        rockMask = clamp(max(cliffSlope * 0.98, max(elevRock, ridgeRock)), 0.0, 0.98) * (1.0 - smoothstep(0.65, 0.92, wetEff) * 0.65);

                        float3 darkCrevice = float3(0.14, 0.16, 0.19);
                        float3 coolGranite = float3(0.34, 0.36, 0.40);
                        float3 paleQuartz  = float3(0.58, 0.58, 0.56);
                        float3 warmOchre   = float3(0.50, 0.43, 0.35);

                        float slabMix = clamp(rockVar * 0.45 + rockGrain * 0.40 + strataShelf * 0.15, 0.0, 1.0);
                        float3 rockCol = mix(coolGranite, paleQuartz, smoothstep(0.22, 0.78, slabMix));
                        rockCol = mix(rockCol, warmOchre, smoothstep(0.52, 0.86, rockVar + strataShelf * 0.3) * 0.36);
                        float crackShade = smoothstep(0.16, 0.58, rockGrain);
                        rockCol = mix(darkCrevice, rockCol, 0.64 + 0.36 * crackShade);
                        albedo = mix(albedo, rockCol, rockMask);

                        // Coarse angular talus / scree aprons below steep alpine walls
                        float screeMask = talus * (1.0 - smoothstep(0.64, 0.91, n.y)) * (1.0 - wetEff) * 0.64;
                        float3 screeCol = mix(float3(0.36, 0.38, 0.38), paleQuartz * 0.84, 0.42 + 0.34 * fineTuft);
                        albedo = mix(albedo, screeCol, screeMask);

                        rockAO = 1.0 - (1.0 - crackShade) * 0.30 * rockMask;
                        if (detailFade > 0.02 && rockMask > 0.05) {
                            float gC = rockGrain;
                            float gX = fbm3Fast2((in.localPos + float3(1.1, 0.0, 0.0)) * 0.16);
                            float gZ = fbm3Fast2((in.localPos + float3(0.0, 0.0, 1.1)) * 0.16);
                            rockNormalBoost = float3(gC - gX, strataShelf * 0.28, gC - gZ) * (1.75 * rockMask * detailFade);
                        }

                        // 3. High Alpine Summits: Crisp sunlit snowfields, sweeping couloir tongues & bold dark granite poke-through!
                        if (snowlineY < 500.0 && localY > snowlineY - 36.0) {
                            float couloirGate = smoothstep(snowlineY - 34.0, snowlineY - 4.0, localY);
                            float couloirTrap = gully * 24.0 * couloirGate;
                            float ridgeScour  = ridge * 19.0;
                            float driftBreak  = (macroPatch - 0.5) * 20.0 + (rockVar - 0.5) * 14.0 + (rockGrain - 0.5) * 7.5 * detailFade;
                            float elevExcess  = (localY + couloirTrap - ridgeScour + driftBreak - snowlineY) / 16.0;

                            // Steep fractured granite faces & wind-scoured arêtes slice crisply through white snowfields!
                            float criticalSlopeY = mix(0.76, 0.62, clamp(elevExcess * 0.45, 0.0, 1.0));
                            float slopeMargin = (n.y + strataShelf * 0.075 + (rockGrain - 0.5) * 0.08 - criticalSlopeY) * 3.8;
                            float snowDepth = min(elevExcess, slopeMargin)
                                            + max(0.0, elevExcess - 0.85) * 0.16 * smoothstep(0.45, 0.70, n.y);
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
                        float gBlend = grassPBRW * 0.44 * (1.0 - smoothstep(0.68, 0.96, wetEff) * 0.65);
                        albedoLin = mix(albedoLin, pbrG.albedo * float3(0.92, 1.14, 0.84), gBlend);
                        shadeN = perturbHorizontalNormal(shadeN, pbrG.normalTS, 0.58 * grassPBRW);
                        pbrAO *= mix(1.0, pbrG.ao, 0.44 * grassPBRW);
                    }
                    float rockPBRW = rockMask * (1.0 - snowMask * 0.85) * (1.0 - smoothstep(380.0, 920.0, in.viewDist));
                    if (rockPBRW > 0.01) {
                        TriplanarPBRSample pbrRock = sampleWorldPBRTriplanar(
                            worldAlbedoArray, worldNormalArray, worldArmArray, W_MAT_ROCK,
                            in.localPos, dPdxW, dPdyW, n, 0.13
                        );
                        float rLuma = dot(pbrRock.albedo, float3(0.2126, 0.7152, 0.0722));
                        float3 alpineRock = mix(float3(rLuma) * float3(0.88, 0.93, 1.02), pbrRock.albedo, 0.46);
                        albedoLin = mix(albedoLin, alpineRock, rockPBRW * 0.62);
                        shadeN = normalize(shadeN + pbrRock.worldNormalDelta * (0.85 * rockPBRW));
                        pbrAO *= mix(1.0, pbrRock.ao, 0.58 * rockPBRW);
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

                    // 5. Crisp High-Altitude Daylight Lighting + Cool Azure Snow Shadows + Velvet Grass Rim + 3D Cloud Shadows!
                    float rawNdl = max(0.0, dot(shadeN, sunD));
                    float snowNdl = clamp((dot(shadeN, sunD) + 0.10) / 1.10, 0.0, 1.0);
                    float ndl = mix(rawNdl, snowNdl, snowMask) * shadow;
                    float3 surfAmb = evalDiffuseIBL(shadeN, true) * evalSkyAmbientTint(skyWeather);
                    float3 snowAmb = surfAmb * float3(0.76, 1.02, 1.46);
                    float3 finalAmb = mix(surfAmb * 1.06, snowAmb, snowMask);

                    float ndv = clamp(dot(shadeN, viewDir), 0.0, 1.0);
                    float3 halfVec = normalize(sunD + viewDir);
                    float glintFade = 1.0 - smoothstep(0.02, 0.12, fw3);
                    float snowGlint = pow(max(0.0, dot(shadeN, halfVec)), 52.0) * snowMask * (0.14 + 0.30 * fineTuft * glintFade) * shadow;
                    float3 velvetRim = float3(0.16, 0.28, 0.06) * pow(1.0 - ndv, 3.0) * (0.30 + 0.70 * ndl) * grassSurface * (1.0 - wetEff * 0.6);

                    col = albedoLin * (finalAmb + sunLight * ndl) * rockAO * pbrAO + sunLight * snowGlint + velvetRim;
                } else {
                    // Multi-Keel Fractured Granite Underside & Stepped Cliff Overhangs with Organic Draping Emerald Moss!
                    float mossSkirt = clamp(in.extra.y, 0.0, 1.0);
                    float depthFrac = clamp(in.extra.z, 0.0, 1.0);
                    float rockMacro = fbm3Fast2(in.localPos * 0.12);
                    float cragNoise = fbm3Fast2(in.localPos * 0.38);
                    float strataBand = 0.5 + 0.5 * sin(in.localPos.y * 0.24 + rockMacro * 4.2);
                    float mossTendril = fbm2(wp * 0.16 + float2(2.3, -4.1));

                    float3 darkCliff    = float3(0.13, 0.15, 0.18);
                    float3 lightGranite = float3(0.42, 0.43, 0.44);
                    float3 strataWarm   = float3(0.37, 0.34, 0.30);
                    float3 mossCol      = mix(float3(0.12, 0.36, 0.11), float3(0.24, 0.46, 0.14), cragNoise);

                    float3 rockSrgb = mix(darkCliff, lightGranite, clamp(rockMacro * 0.58 + cragNoise * 0.26 + strataBand * 0.16, 0.0, 1.0));
                    rockSrgb = mix(rockSrgb, strataWarm, smoothstep(0.54, 0.88, strataBand) * 0.30);
                    float mossMask = clamp(smoothstep(0.28, 0.84, mossSkirt + (mossTendril - 0.52) * 0.52), 0.0, 0.94);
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
                        rockLin = mix(rockLin, pbrRock.albedo * float3(0.84, 0.87, 0.92), 0.60 * cliffPBRW * (1.0 - mossMask * 0.78));
                        cliffN = normalize(n + pbrRock.worldNormalDelta * (0.95 * cliffPBRW));
                        cliffAO = mix(1.0, pbrRock.ao, 0.62 * cliffPBRW);
                    }

                    float wrapNdl = clamp((dot(cliffN, sunD) + 0.16) / 1.16, 0.0, 1.0) * shadow;
                    // Cohesive vaulted underside cavity AO + grounded atmospheric sky-cloud underlighting (zero pale white seam!)
                    float depthAO = 0.52 + 0.48 * (1.0 - clamp(depthFrac * 0.46, 0.0, 0.46));
                    float creviceAO = 0.78 + 0.22 * smoothstep(0.22, 0.74, cragNoise);
                    float3 cloudBounce = float3(0.30, 0.44, 0.66) * (1.0 - smoothstep(-0.92, 0.22, cliffN.y)) * 0.42;
                    col = rockLin * (dayAmb * 0.86 + cloudBounce + sunLight * wrapNdl) * depthAO * creviceAO * cliffAO;
                }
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
                        in.worldPos, n, roadU, distAlongRoad, clamp(relH, 0.14, 1.0), halfW, fallIn, boilIn,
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

        // Smooth distance-based fade: 3D Euclidean distance in open-world Sky Islands, course-ahead distance in corridor worlds
        bool isSkyWorld = (int(round(u.forwardDir.w)) == 3);
        float skyDist = length(worldPos - u.cameraPos.xyz);
        float aheadDist = inst.params.w - u.rideParams.x;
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
                : naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, style == 2));
        SceneFragOut out;
        out.color = float4(col, alpha);
        out.waterMask = 0.0;
        return out;
    }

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
        float4 worldPos = u.modelMatrix * float4(in.position, 1.0);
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

    // MARK: - Animated Wildlife & Prehistoric Encounters Pass (GPU Instanced + Shadow Casting!)

    struct WildlifeInstance {
        float4 positionAndScale; // xyz = anchor world pos, w = uniform scale
        float4 motionParams;     // x = baseYaw, y = orbitRadiusOrWalkAmp (or pitch), z = phase (or stridePhase), w = courseDistance
        float4 behaviorParams;   // x = densityThreshold (0..1), y = hueShift (-1..1), z = animSpeed (or turnBias/bankRoll), w = isPrehistoric or gaitBlend/flightBlend
        float4 poseParams;       // x = lookYaw (rad), y = alertLevel (0..1), z = runBlend (0..1), w = headPitch (rad)
    };

    struct WildlifeOut {
        float4 clipPos [[position]];
        float3 worldPos;
        float3 localPos;
        float3 worldNormal;
        float4 color;
        float4 extra;
        float viewDist;
        float hueShift;
        float distFade;
        float animYaw;
        float isWingSheet;
    };

    // Fast 3D cellular pebble/scale evaluator on a 2x2x2 jittered cell neighborhood.
    // Outputs raised polygonal scale dome height, groove mask, and exact analytical 3D gradient.
    void evalHideScales3D(float3 p, thread float& outScaleHeight, thread float& outGrooveMask, thread float3& outGrad) {
        float3 baseCell = floor(p - 0.5);
        float d1 = 8.0;
        float d2 = 8.0;
        float3 r1 = float3(0.0);
        float3 r2 = float3(0.0);
        for (int z = 0; z <= 1; z++) {
            for (int y = 0; y <= 1; y++) {
                for (int x = 0; x <= 1; x++) {
                    float3 c = baseCell + float3(float(x), float(y), float(z));
                    float3 h = float3(
                        hash13(c),
                        hash13(c + float3(17.1, 31.7, 11.3)),
                        hash13(c + float3(43.3, 13.9, 29.1))
                    );
                    float3 pt = c + (0.22 + 0.56 * h);
                    float3 r = pt - p;
                    float d = dot(r, r);
                    if (d < d1) {
                        d2 = d1; r2 = r1;
                        d1 = d;  r1 = r;
                    } else if (d < d2) {
                        d2 = d;  r2 = r;
                    }
                }
            }
        }
        float f1 = sqrt(max(d1, 1e-6));
        float f2 = sqrt(max(d2, 1e-6));
        float edge = max(0.0, f2 - f1);

        // Raised polygonal scale plateau with sharp recessed groove between scales + convex dome crown
        float tEdge = clamp(edge / 0.22, 0.0, 1.0);
        float plateau = tEdge * tEdge * (3.0 - 2.0 * tEdge);
        float dPlateau = (6.0 * tEdge * (1.0 - tEdge)) / 0.22;

        float tDome = clamp(f1 / 0.58, 0.0, 1.0);
        float dome = 1.0 - tDome * tDome * (3.0 - 2.0 * tDome);
        float dDome = -(6.0 * tDome * (1.0 - tDome)) / 0.58;

        float3 gF1 = -r1 / f1;
        float3 gF2 = -r2 / f2;
        float3 gEdge = gF2 - gF1;

        outScaleHeight = plateau * 0.72 + dome * 0.28;
        outGrooveMask = plateau;
        outGrad = (dPlateau * 0.72) * gEdge + (dDome * 0.28) * gF1;
    }

    // Organic non-periodic 3D leather hide creases (ridged noise + gentle joint wrinkles, zero horizontal banding!)
    float evalHideCreases(float3 lp, float scaleF) {
        float3 p = lp * (0.95 * scaleF);
        float3 warp = float3(
            vnoise3(p * 0.85 + float3(3.1, 7.4, 1.9)),
            vnoise3(p * 0.85 + float3(11.7, 2.3, 9.2)),
            vnoise3(p * 0.85 + float3(5.8, 14.1, 4.6))
        ) - 0.5;
        float3 pw = p + warp * 1.15;
        // Branching isotropic ridged leather creases (like weathered elephant/rhino hide!)
        float r1 = 1.0 - abs(2.0 * vnoise3(pw * 1.85) - 1.0);
        float r2 = 1.0 - abs(2.0 * vnoise3(pw * 3.65 + float3(13.2, 6.7, 8.9)) - 1.0);
        // Smooth rounded skin pads separated by narrow recessed creases
        float pad1 = 1.0 - pow(clamp(r1, 0.0, 1.0), 2.8);
        float pad2 = 1.0 - pow(clamp(r2, 0.0, 1.0), 3.2);
        return pad1 * 0.65 + pad2 * 0.35;
    }

    // Duty-factored zero-slip elephantine step cycle evaluator:
    // Returns float3(zNorm, yLift, swingProgress):
    // - Stance on u in [0, duty) glides foot linearly backward (-1 -> +1) while yLift == 0 (zero foot slip!).
    // - Swing on u in [duty, 1) lifts early (~r=0.42) while the heavy foot lags slightly behind the advancing knee
    //   before swinging cleanly forward and planting softly flat on the ground!
    inline float3 evalElephantStepCycle(float phaseRad, float duty) {
        const float INV_TWO_PI = 0.15915494;
        float u = fract(phaseRad * INV_TWO_PI);
        if (u < duty) {
            float s = u / max(0.05, duty);
            return float3(-1.0 + 2.0 * s, 0.0, 0.0);
        } else {
            float r = clamp((u - duty) / max(0.05, 1.0 - duty), 0.0, 1.0);
            float rLag = pow(r, 1.18);
            float rSmooth = rLag * rLag * (3.0 - 2.0 * rLag);
            float liftArch = sin(pow(r, 0.82) * 3.14159265);
            return float3(1.0 - 2.0 * rSmooth, liftArch, r);
        }
    }

    // Exact sagittal-plane 2-bone analytical Inverse Kinematics (Hip/Shoulder -> Knee/Hock -> Footpad)
    // with bone-length preservation, smooth multi-zone skinning, normal rotation & flat-planted foot leveling!
    inline void applyTwoBoneLegIK(
        thread float3& p,
        thread float3& n,
        float w,
        float2 hipRestZY,
        float2 kneeRestZY,
        float2 footRestZY,
        float2 hipOffsetZY,
        float2 footOffsetZY,
        float bendDir,        // +1.0 = forward elephant knee (-Z), -1.0 = backward deer hock (+Z)
        float stanceFlatness, // 1.0 = footpad flat on ground, 0.0 = natural trailing ankle droop in mid-air
        float boneSlack       // subtle scapular/pelvic excursion so extended stride never hyperextends
    ) {
        float2 u0 = kneeRestZY - hipRestZY;
        float2 v0 = footRestZY - kneeRestZY;
        float L1rest = max(0.05, length(u0));
        float L2rest = max(0.05, length(v0));
        float2 u0Hat = u0 / L1rest;
        float2 v0Hat = v0 / L2rest;

        float L1 = L1rest + boneSlack * 0.52;
        float L2 = L2rest + boneSlack * 0.48;

        float2 H = hipRestZY + hipOffsetZY;
        float2 F = footRestZY + footOffsetZY;
        float2 dVec = F - H;
        float minD = abs(L1 - L2) + 0.03 * (L1 + L2);
        float maxD = (L1 + L2) - 0.008 * (L1 + L2);
        float rawD = max(1e-4, length(dVec));
        // If stride reach slightly exceeds maxD, extend bone lengths continuously (extScale == 1.0 at boundary)
        // so there is zero knee pop, the hip stays seamless with the torso, and the planted foot stays anchored!
        if (rawD > maxD) {
            float extScale = rawD / max(1e-4, maxD);
            L1 *= extScale;
            L2 *= extScale;
            maxD = rawD;
        }
        float D = clamp(rawD, minD, maxD);
        float2 eHat = dVec / rawD;

        // Perpendicular in (z, y): when eHat points down (0, -1), float2(eHat.y, -eHat.x) = (-1, 0) = FORWARD (-Z)
        float2 bendPerp = bendDir * float2(eHat.y, -eHat.x);
        float a = (L1 * L1 - L2 * L2 + D * D) / (2.0 * D);
        float h = sqrt(max(0.0, L1 * L1 - a * a));
        float2 K = H + eHat * a + bendPerp * h;

        float2 uHat = normalize(K - H);
        float2 vHat = normalize(F - K);

        // Exact 2D rotation angles from rest bones to solved IK bones
        float c1 = clamp(dot(u0Hat, uHat), -1.0, 1.0);
        float s1 = u0Hat.x * uHat.y - u0Hat.y * uHat.x;
        float c2 = clamp(dot(v0Hat, vHat), -1.0, 1.0);
        float s2 = v0Hat.x * vHat.y - v0Hat.y * vHat.x;

        // Footpad leveling: 0 rad when planted on ground, naturally trailing lower-leg angle during swing
        float ang2 = atan2(s2, c2);
        float footAng = ang2 * (1.0 - stanceFlatness) * 0.62;
        float cf = cos(footAng), sf = sin(footAng);

        float2 p0ZY = float2(p.z, p.y);
        float2 n0ZY = float2(n.z, n.y);

        // 0. Hip/shoulder socket follow (seamless blend into torso at w -> 0)
        float2 pHipZY = p0ZY + hipOffsetZY;
        float2 nHipZY = n0ZY;

        // 1. Upper bone rigid skinning around H0 -> H
        float2 r1 = p0ZY - hipRestZY;
        float2 pUpZY = H + float2(r1.x * c1 - r1.y * s1, r1.x * s1 + r1.y * c1);
        float2 nUpZY = float2(n0ZY.x * c1 - n0ZY.y * s1, n0ZY.x * s1 + n0ZY.y * c1);

        // 2. Lower bone rigid skinning anchored at F0 -> F (guarantees exact foot contact & zero ankle stretch!)
        float2 r2 = p0ZY - footRestZY;
        float2 pLoZY = F + float2(r2.x * c2 - r2.y * s2, r2.x * s2 + r2.y * c2);
        float2 nLoZY = float2(n0ZY.x * c2 - n0ZY.y * s2, n0ZY.x * s2 + n0ZY.y * c2);

        // 3. Footpad & toenail leveling around F0 -> F
        float2 pFtZY = F + float2(r2.x * cf - r2.y * sf, r2.x * sf + r2.y * cf);
        float2 nFtZY = float2(n0ZY.x * cf - n0ZY.y * sf, n0ZY.x * sf + n0ZY.y * cf);

        float hipMix   = smoothstep(0.00, 0.14, w);
        float kneeMix  = smoothstep(0.36, 0.64, w);
        float ankleMix = smoothstep(0.84, 0.96, w);

        float2 pLegZY = mix(pHipZY, pUpZY, hipMix);
        float2 nLegZY = mix(nHipZY, nUpZY, hipMix);

        pLegZY = mix(pLegZY, pLoZY, kneeMix);
        nLegZY = mix(nLegZY, nLoZY, kneeMix);

        pLegZY = mix(pLegZY, pFtZY, ankleMix);
        nLegZY = mix(nLegZY, nFtZY, ankleMix);

        p.z = pLegZY.x;
        p.y = pLegZY.y;
        float3 nOut = float3(n.x, nLegZY.y, nLegZY.x);
        float nLen = length(nOut);
        n = (nLen > 1e-4) ? (nOut / nLen) : n;
    }

    // Smoothly turns & tilts an animal's neck & head around its anatomical neck base pivot (for cyclist curiosity!)
    inline void applyNeckHeadLook(
        thread float3& p,
        thread float3& n,
        float3 pivot,
        float yawAng,
        float pitchAng
    ) {
        if (abs(yawAng) < 1e-4 && abs(pitchAng) < 1e-4) { return; }
        float3 d = p - pivot;
        if (abs(pitchAng) > 1e-4) {
            float cp = cos(pitchAng), sp = sin(pitchAng);
            d = float3(d.x, d.y * cp - d.z * sp, d.y * sp + d.z * cp);
            n = float3(n.x, n.y * cp - n.z * sp, n.y * sp + n.z * cp);
        }
        if (abs(yawAng) > 1e-4) {
            float cy = cos(yawAng), sy = sin(yawAng);
            d = float3(d.x * cy - d.z * sy, d.y, d.x * sy + d.z * cy);
            n = float3(n.x * cy - n.z * sy, n.y, n.x * sy + n.z * cy);
        }
        p = pivot + d;
        n = normalize(n);
    }

    // Exact 25-bone biomechanical skeletal skinning for all 6 land animals (Brachiosaurus, Triceratops, Stag, Ibex, Bear, Grouse).
    // Uses continuous anatomical chain addressing from (chan, w) so spines bend, 3-bone limbs articulate smoothly
    // across elbow/stifle/carpus/hock/fetlock, feet conform to exact terrain slope, and skulls stay 100% rigid!
    inline void skinLandAnimalVertex(
        thread float3& p,
        thread float3& n,
        float2 animUV,
        float animMode,
        const device float4x4* rigBones,
        uint iid
    ) {
        uint base = iid * 25u;
        float chan = animUV.x;
        float w = clamp(animUV.y, 0.0, 1.0);
        bool isBiped = (int(round(animMode)) == 3);

        uint bA = 0u;
        uint bB = 0u;
        float blend = 0.0;

        if (abs(chan) < 0.5) {
            // Spine / Torso: pelvis (0) -> lumbar (1) -> thorax (2)
            if (w < 0.5) {
                bA = 0u; bB = 1u;
                blend = smoothstep(0.05, 0.45, w);
            } else {
                bA = 1u; bB = 2u;
                blend = smoothstep(0.55, 0.95, w);
            }
        } else if (chan > 1.5 && chan < 2.5) {
            // Articulated Neck & 100% Rigid Skull: thorax (2) -> neck0 (3) -> neck1 (4) -> rigid head (5)
            if (w < 0.34) {
                bA = 2u; bB = 3u;
                blend = smoothstep(0.00, 0.34, w);
            } else if (w < 0.70) {
                bA = 3u; bB = 4u;
                blend = smoothstep(0.34, 0.70, w);
            } else if (w < 0.92) {
                bA = 4u; bB = 5u;
                blend = smoothstep(0.70, 0.92, w);
            } else {
                bA = 5u; bB = 5u;
                blend = 0.0;
            }
        } else if (chan < -1.5 && chan > -2.5) {
            // Traveling-Wave Counterbalance Tail: pelvis (0) -> tail0 (6) -> tail1 (7) -> tail2 (8)
            if (w < 0.34) {
                bA = 0u; bB = 6u;
                blend = smoothstep(0.00, 0.34, w);
            } else if (w < 0.68) {
                bA = 6u; bB = 7u;
                blend = smoothstep(0.34, 0.68, w);
            } else {
                bA = 7u; bB = 8u;
                blend = smoothstep(0.68, 0.98, w);
            }
        } else if (abs(chan) > 0.5 && abs(chan) < 1.5) {
            // Forelimbs (or Left/Right avian legs on Walking Grouse): LF 9..12, RF 13..16
            uint rootB = isBiped ? 0u : 2u;
            uint limbBase = (chan > 0.0) ? 9u : 13u;
            if (w < 0.14) {
                bA = rootB; bB = limbBase + 0u;
                blend = smoothstep(0.00, 0.14, w);
            } else if (w < 0.48) {
                bA = limbBase + 0u; bB = limbBase + 1u;
                blend = smoothstep(0.24, 0.42, w);
            } else if (w < 0.78) {
                bA = limbBase + 1u; bB = limbBase + 2u;
                blend = smoothstep(0.57, 0.75, w);
            } else if (w < 0.94) {
                bA = limbBase + 2u; bB = limbBase + 3u;
                blend = smoothstep(0.84, 0.94, w);
            } else {
                bA = limbBase + 3u; bB = limbBase + 3u;
                blend = 0.0;
            }
        } else if (abs(chan) > 2.5) {
            // Hindlimbs (or Left/Right folded balance wings on Walking Grouse): LR 17..20, RR 21..24
            uint rootB = isBiped ? 2u : 0u;
            uint limbBase = (chan > 0.0) ? 17u : 21u;
            if (w < 0.14) {
                bA = rootB; bB = limbBase + 0u;
                blend = smoothstep(0.00, 0.14, w);
            } else if (w < 0.48) {
                bA = limbBase + 0u; bB = limbBase + 1u;
                blend = smoothstep(0.24, 0.42, w);
            } else if (w < 0.78) {
                bA = limbBase + 1u; bB = limbBase + 2u;
                blend = smoothstep(0.57, 0.75, w);
            } else if (w < 0.94) {
                bA = limbBase + 2u; bB = limbBase + 3u;
                blend = smoothstep(0.84, 0.94, w);
            } else {
                bA = limbBase + 3u; bB = limbBase + 3u;
                blend = 0.0;
            }
        }

        float4x4 mA = rigBones[base + bA];
        float4x4 mB = rigBones[base + bB];
        float4 pA = mA * float4(p, 1.0);
        float4 pB = mB * float4(p, 1.0);
        float3 nA = (mA * float4(n, 0.0)).xyz;
        float3 nB = (mB * float4(n, 0.0)).xyz;
        p = mix(pA.xyz, pB.xyz, blend);
        float3 nMix = mix(nA, nB, blend);
        float nLen = length(nMix);
        n = (nLen > 1e-4) ? (nMix / nLen) : n;
    }

    // Shared real-time skeletal/kinematic deformation helper used identically by main & shadow passes!
    void animateWildlifeVertex(
        float3 localP,
        float3 localN,
        float2 animUV,
        float animMode,
        WildlifeInstance inst,
        float t,
        bool isDynamicGround,
        float4 legIKParams,
        float4 gaitParams,
        thread float3& outWorldPos,
        thread float3& outWorldNorm,
        thread float& outYaw,
        thread float& outWingOpen
    ) {
        float scale = inst.positionAndScale.w;
        float baseYaw = inst.motionParams.x;
        float orbitOrWalk = inst.motionParams.y;
        float phase = inst.motionParams.z;
        float speed = inst.behaviorParams.z;

        float chan = animUV.x;
        float w = clamp(animUV.y, 0.0, 1.0);
        float3 p = localP;
        float3 n = localN;
        float3 worldCenter = inst.positionAndScale.xyz;
        float yaw = baseYaw;
        float bankRoll = 0.0;
        float pitch = 0.0;
        outWingOpen = 1.0;
        const float TWO_PI = 6.2831853;

        int mode = int(round(animMode));

        if (mode == 1) {
            // SOARING FLYER (Golden Eagle / Pterodactyl): thermal orbit + alternating wingbeats & glides!
            float orbitR = max(8.0, orbitOrWalk);
            float angSpeed = (speed * 7.5) / orbitR;
            float orbitAng = fmod(baseYaw + t * angSpeed + phase, TWO_PI);
            worldCenter.x += cos(orbitAng) * orbitR;
            worldCenter.z += sin(orbitAng) * orbitR;
            float bobT = fmod(t * 0.55 + phase, TWO_PI);
            worldCenter.y += sin(bobT) * 1.4;
            // Exact tangent heading: velocity is (-sin(a), cos(a)), and rotP(0,0,-1) = (sin(yaw), -cos(yaw)).
            // Orbit center lies on animal's +X (right) side, so negative bankRoll dips the inside +X wing into the turn!
            float2 skyVel = float2(-sin(orbitAng), cos(orbitAng));
            yaw = atan2(skyVel.x, -skyVel.y);
            bankRoll = -(0.24 + 0.10 * sin(fmod(t * 0.65 + phase, TWO_PI)));
            pitch = cos(bobT) * 0.06;

            // Alternate graceful wingbeats with outstretched soaring glides!
            float glideCycle = smoothstep(0.15, 0.65, sin(fmod(t * 0.42 + phase * 1.7, TWO_PI)));
            float flapFreq = (inst.behaviorParams.w > 0.5) ? 2.8 : 4.2;
            float flapAng = fmod(t * flapFreq + phase, TWO_PI);
            float flapWave = sin(flapAng) * (0.55 * glideCycle + 0.08);
            if (abs(chan) > 0.5 && abs(chan) < 1.5) {
                float wingSign = (chan > 0.0) ? -1.0 : 1.0; // left wing (-X) vs right wing (+X)
                float flapY = flapWave * w * w * (abs(p.x) * 0.65 + 0.35);
                p.y += flapY;
                p.x -= wingSign * abs(flapWave) * w * 0.12;
                n = normalize(n + float3(-wingSign * flapWave * 0.35 * w, 0.0, 0.0));
            } else if (chan > 1.5 && chan < 2.5) {
                p.y += sin(flapAng - 0.8) * 0.04 * w * glideCycle;
            }
        } else if (mode == 2) {
            // ROOSTED BIRD (Raven / Chough perched on stone bridge pier or cedar post): lively head-tilts!
            if (chan > 1.5 && chan < 2.5) {
                float lookYaw = sin(fmod(t * 1.35 + phase, TWO_PI)) * 0.42
                              + sin(fmod(t * 2.9 + phase * 2.1, TWO_PI)) * 0.18;
                float lookPitch = sin(fmod(t * 0.95 + phase * 1.3, TWO_PI)) * 0.16;
                float3 pivot = float3(0.0, 0.36, -0.10);
                float3 d = p - pivot;
                float cy = cos(lookYaw * w), sy = sin(lookYaw * w);
                d = float3(d.x * cy - d.z * sy, d.y + lookPitch * w * 0.08, d.x * sy + d.z * cy);
                p = pivot + d;
            } else if (chan < -1.5 && chan > -2.5) {
                p.y += sin(fmod(t * 2.2 + phase, TWO_PI)) * 0.015 * w;
            }
        } else if (mode == 3) {
            // WALKING BIRD (Alpine Grouse): terrain-conforming strut, curious head-cock & frantic scurrying dash!
            if (isDynamicGround) {
                float stridePhase = phase;
                float turnBias = clamp(speed, -1.0, 1.0);
                float gaitBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
                float lookYaw   = inst.poseParams.x;
                float alertLvl  = clamp(inst.poseParams.y, 0.0, 1.0);
                float runBlend  = clamp(inst.poseParams.z, 0.0, 1.0);
                float headPitch = inst.poseParams.w;
                float animSeed  = inst.behaviorParams.y * 9.37 + inst.behaviorParams.x * 17.13;

                // Lean forward briskly during a frightened scurrying dash
                pitch = orbitOrWalk - 0.16 * runBlend;
                float walkDuty = (gaitParams.x > 0.1) ? gaitParams.x : 0.56;
                float runDuty  = (gaitParams.y > 0.1) ? gaitParams.y : 0.42;
                float runBoost = (gaitParams.z > 0.01) ? gaitParams.z : 0.45;
                float baseSwing = (gaitParams.w > 0.02) ? gaitParams.w : 0.11;
                float liveDuty = mix(walkDuty, runDuty, runBlend);
                float swingAmp = max(0.04, baseSwing) * (1.0 + runBoost * runBlend);
                float zScale = mix(0.18, 1.0, gaitBlend);

                bool isLegVert = (abs(chan) > 0.5 && abs(chan) < 1.5);
                float bodyAtten = isLegVert ? (1.0 - w) : 1.0;
                p.y += sin(stridePhase * 2.0) * (0.012 + 0.016 * runBlend) * gaitBlend * bodyAtten;

                if (isLegVert) {
                    float legOff = (chan > 0.0) ? 0.0 : (0.50 * TWO_PI);
                    float3 step = evalElephantStepCycle(stridePhase + legOff, liveDuty);
                    p.z += step.x * swingAmp * w * zScale;
                    p.y += step.y * (0.055 + 0.040 * runBlend) * w * gaitBlend;
                } else if (chan > 1.5 && chan < 2.5) {
                    float peck = pow(max(0.0, sin(fmod(t * 0.85 + animSeed * 1.7, TWO_PI))), 8.0) * (1.0 - gaitBlend) * (1.0 - alertLvl);
                    p.x += (turnBias * 0.08 + sin(fmod(t * 1.4 + animSeed, TWO_PI)) * 0.045 * (1.0 - gaitBlend) * (1.0 - alertLvl)) * w;
                    p.z -= (sin(stridePhase * 2.0) * 0.062 * gaitBlend + peck * 0.09 + 0.06 * runBlend) * w;
                    p.y += (cos(stridePhase * 2.0) * 0.024 * gaitBlend - peck * 0.14 + 0.03 * alertLvl * (1.0 - runBlend)) * w;
                    applyNeckHeadLook(p, n, float3(0.0, 0.44, -0.14), lookYaw * w, headPitch * w);
                } else if (chan < -1.5 && chan > -2.5) {
                    p.x += turnBias * 0.06 * w;
                    p.y += (sin(fmod(t * 2.1 + animSeed, TWO_PI)) * 0.018 - 0.05 * runBlend) * w;
                }
            } else if (orbitOrWalk > 0.15) {
                float L = orbitOrWalk;
                float W = orbitOrWalk * 0.28;
                float walkSpeed = 0.68 * speed;
                float loopOmega = walkSpeed / max(0.8, L);
                float ang = fmod(t * loopOmega + phase, TWO_PI);
                float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
                float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
                worldCenter.xz += fwdBase * (cos(ang) * L) + rightBase * (sin(ang) * W);
                float dfwd = -sin(ang) * L;
                float dright = cos(ang) * W;
                float2 velXZ = fwdBase * dfwd + rightBase * dright;
                yaw = atan2(velXZ.x, -velXZ.y);
                float turnScale = clamp(length(float2(dfwd, dright)) / max(0.1, L), 0.42, 1.0);

                float strideAng = fmod(t * 4.2 * speed + phase, TWO_PI);
                if (abs(chan) > 0.5 && abs(chan) < 1.5) {
                    float legPhase = strideAng + (chan > 0.0 ? 0.0 : 3.14159265);
                    float swing = sin(legPhase);
                    float lift = max(0.0, -cos(legPhase));
                    p.z += swing * 0.11 * w * turnScale;
                    p.y += lift * 0.055 * w * turnScale;
                } else if (chan > 1.5 && chan < 2.5) {
                    p.z -= sin(strideAng * 2.0) * 0.062 * w * turnScale;
                    p.y += cos(strideAng * 2.0) * 0.024 * w * turnScale;
                }
            } else if (chan > 1.5 && chan < 2.5) {
                p.y += sin(fmod(t * 2.1 + phase, TWO_PI)) * 0.022 * w;
            }
        } else if (mode == 4) {
            // GIANT SAUROPOD (Brachiosaurus): elephant-style 2-bone knee IK, curious neck-tracking & brisk elephant amble!
            if (isDynamicGround) {
                pitch = orbitOrWalk;
                float stridePhase = phase;
                float turnBias  = clamp(speed, -1.0, 1.0);
                float gaitBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
                float lookYaw   = inst.poseParams.x;
                float alertLvl  = clamp(inst.poseParams.y, 0.0, 1.0);
                float runBlend  = clamp(inst.poseParams.z, 0.0, 1.0);
                float headPitch = inst.poseParams.w;
                float animSeed  = inst.behaviorParams.y * 9.37 + inst.behaviorParams.x * 17.13;

                // Elephants & sauropods keep a 4-beat lateral cadence even at a brisk fast-walk
                float walkDuty = (gaitParams.x > 0.1) ? gaitParams.x : 0.68;
                float runDuty  = (gaitParams.y > 0.1) ? gaitParams.y : 0.56;
                float runBoost = (gaitParams.z > 0.01) ? gaitParams.z : 0.22;
                float baseSwing = (gaitParams.w > 0.05) ? gaitParams.w : 0.86;
                float liveDuty = mix(walkDuty, runDuty, runBlend);
                float swingAmp = max(0.25, baseSwing) * (1.0 + runBoost * runBlend);
                float zScale = mix(0.16, 1.0, gaitBlend);

                float fHipY = (legIKParams.x > 0.5) ? legIKParams.x : 4.55;
                float fHipZ = (legIKParams.x > 0.5) ? legIKParams.y : -1.74;
                float rHipY = (abs(legIKParams.z) > 0.5) ? abs(legIKParams.z) : 3.72;
                float rHipZ = (abs(legIKParams.z) > 0.5) ? legIKParams.w : 1.84;

                float sweep = sin(fmod(t * 0.44 + animSeed, TWO_PI)) * (1.0 - alertLvl * 0.72);
                float nod   = sin(fmod(t * 0.72 + animSeed * 1.4, TWO_PI)) * (1.0 - alertLvl * 0.65);

                // Authentic elephant inverted-pendulum heave: cushions down on foot-plant, vaults over planted pillar!
                float torsoHeave = cos(stridePhase * 2.0) * (0.075 + 0.045 * runBlend) * gaitBlend
                                 - (0.055 + 0.040 * runBlend) * gaitBlend
                                 + sin(fmod(t * 0.90 + animSeed, TWO_PI)) * 0.040 * (1.0 - gaitBlend);
                float torsoSwayX = sin(stridePhase - 0.6) * (0.105 + 0.045 * runBlend) * gaitBlend;

                bool isFrontLeg = (abs(chan) > 0.5 && abs(chan) < 1.5);
                bool isRearLeg  = (abs(chan) > 2.5);

                if (isFrontLeg) {
                    float legOff = (chan > 0.0) ? (0.75 * TWO_PI) : (0.25 * TWO_PI);
                    float3 step = evalElephantStepCycle(stridePhase + legOff, liveDuty);
                    float footDZ = step.x * swingAmp * zScale;
                    float footDY = step.y * (0.72 + 0.16 * runBlend) * gaitBlend;
                    float stanceFlat = 1.0 - smoothstep(0.02, 0.24, step.y * gaitBlend);
                    p.x += torsoSwayX * (1.0 - w);
                    applyTwoBoneLegIK(
                        p, n, w,
                        float2(fHipZ, fHipY),
                        float2(fHipZ - 0.22, fHipY * 0.488),
                        float2(fHipZ - 0.06, 0.00),
                        float2(0.0, torsoHeave),
                        float2(footDZ, footDY),
                        1.0,
                        stanceFlat,
                        0.10 + 0.04 * runBlend
                    );
                } else if (isRearLeg) {
                    float legOff = (chan > 0.0) ? 0.0 : (0.50 * TWO_PI);
                    float3 step = evalElephantStepCycle(stridePhase + legOff, liveDuty);
                    float footDZ = step.x * swingAmp * zScale;
                    float footDY = step.y * (0.66 + 0.16 * runBlend) * gaitBlend;
                    float stanceFlat = 1.0 - smoothstep(0.02, 0.24, step.y * gaitBlend);
                    p.x += torsoSwayX * (1.0 - w);
                    applyTwoBoneLegIK(
                        p, n, w,
                        float2(rHipZ, rHipY),
                        float2(rHipZ - 0.23, rHipY * 0.495),
                        float2(rHipZ, 0.00),
                        float2(0.0, torsoHeave),
                        float2(footDZ, footDY),
                        1.0,
                        stanceFlat,
                        0.12 + 0.04 * runBlend
                    );
                } else {
                    p.y += torsoHeave;
                    p.x += torsoSwayX;
                    if (chan > 1.5 && chan < 2.5) {
                        // Majestic neck leads into turns, counterbalances stride, & turns smoothly to peer down at cyclist!
                        p.x += (turnBias * 1.45 + sweep * mix(1.50, 0.78, gaitBlend)) * w * w;
                        p.y += (nod * mix(0.76, 0.40, gaitBlend) + cos(stridePhase * 2.0 - 0.8) * (0.20 + 0.10 * runBlend) * gaitBlend) * w * w;
                        p.z -= (nod * mix(0.34, 0.18, gaitBlend) + sin(stridePhase * 2.0 - 0.8) * 0.14 * gaitBlend) * w;
                        applyNeckHeadLook(p, n, float3(0.0, 5.55, -2.65), lookYaw * w, headPitch * w);
                    } else if (chan < -1.5 && chan > -2.5) {
                        p.x += (turnBias * 2.15 - sweep * mix(1.55, 0.75, gaitBlend) - sin(stridePhase - 0.6) * (0.42 + 0.18 * runBlend) * gaitBlend) * w * w;
                        p.y += (sin(fmod(t * 0.68 + animSeed + 1.0, TWO_PI)) * 0.28 + 0.22 * runBlend) * w;
                    }
                }
            } else {
                // Static fallback browser: keep all 4 pillar legs firmly planted (only neck +2 and tail -2 move!)
                float sweep = sin(fmod(t * 0.52 * speed + phase, TWO_PI));
                float nod   = sin(fmod(t * 0.80 * speed + phase * 1.4, TWO_PI));
                bool isLegVert = (abs(chan) > 0.5 && abs(chan) < 1.5) || (abs(chan) > 2.5);
                float bodyAtten = isLegVert ? (1.0 - w) : 1.0;
                p.y += sin(fmod(t * 0.95 + phase, TWO_PI)) * 0.04 * bodyAtten;
                if (chan > 1.5 && chan < 2.5) {
                    p.x += sweep * 1.45 * w * w;
                    p.y += nod * 0.72 * w * w;
                    p.z -= nod * 0.35 * w;
                } else if (chan < -1.5 && chan > -2.5) {
                    p.x -= sweep * 1.65 * w * w;
                    p.y += sin(fmod(t * 0.72 * speed + phase + 1.0, TWO_PI)) * 0.35 * w;
                }
            }
        } else if (mode == 0) {
            // QUADRUPED (Triceratops, Brown Bear, Red Deer Stag, Alpine Ibex):
            // 2-bone knee/hock IK, curious head-tracking & smooth 4-beat walk -> bounding transverse gallop!
            if (isDynamicGround) {
                float stridePhase = phase;
                float turnBias  = clamp(speed, -1.0, 1.0);
                float gaitBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
                float lookYaw   = inst.poseParams.x;
                float alertLvl  = clamp(inst.poseParams.y, 0.0, 1.0);
                float runBlend  = clamp(inst.poseParams.z, 0.0, 1.0);
                float headPitch = inst.poseParams.w;
                float animSeed  = inst.behaviorParams.y * 9.37 + inst.behaviorParams.x * 17.13;

                float frontHipY = (legIKParams.x > 0.1) ? legIKParams.x : 1.15;
                float frontHipZ = (legIKParams.x > 0.1) ? legIKParams.y : -0.44;
                float rearHipY  = (abs(legIKParams.z) > 0.1) ? abs(legIKParams.z) : 1.16;
                float rearBend  = (legIKParams.z < 0.0) ? -1.0 : 1.0;
                float rearHipZ  = (abs(legIKParams.z) > 0.1) ? legIKParams.w : 0.50;

                // Exact per-species gait parameters from CPU WildlifeGroundWalkSpec (zero foot slip at both walk & gallop!)
                float isAgile = (rearBend < 0.0) ? 1.0 : 0.0;
                float walkDuty = (gaitParams.x > 0.1) ? gaitParams.x : 0.62;
                float runDuty  = (gaitParams.y > 0.1) ? gaitParams.y : mix(0.45, 0.38, isAgile);
                float runBoost = (gaitParams.z > 0.01) ? gaitParams.z : mix(0.40, 0.54, isAgile);
                float baseSwing = (gaitParams.w > 0.04) ? gaitParams.w : 0.28;
                float liveDuty = mix(walkDuty, runDuty, runBlend);
                float swingAmp = max(0.08, baseSwing) * (1.0 + runBoost * runBlend);
                float zScale = mix(0.16, 1.0, gaitBlend);

                // Gallop spinal pitch rocking (nose-up on hind push-off, level/down on foreleg catch)
                float gallopPitch = sin(stridePhase) * (0.075 + 0.055 * isAgile) * runBlend;
                pitch = orbitOrWalk + gallopPitch;

                // Inverted-pendulum walk heave smoothly morphing into aerial bounding bounce during gallop!
                float walkHeave = cos(stridePhase * 2.0) * (frontHipY * 0.022) - (frontHipY * 0.015);
                float gallopBounce = (sin(stridePhase - 0.55) * 0.5 + 0.35) * (frontHipY * (0.11 + 0.09 * isAgile));
                float torsoHeave = mix(walkHeave, gallopBounce, runBlend) * gaitBlend
                                 + sin(fmod(t * 1.35 + animSeed, TWO_PI)) * 0.014 * (1.0 - gaitBlend);
                float torsoSwayX = sin(stridePhase - 0.6) * (frontHipY * 0.020) * gaitBlend * (1.0 - 0.5 * runBlend);

                bool isFrontLeg = (abs(chan) > 0.5 && abs(chan) < 1.5);
                bool isRearLeg  = (abs(chan) > 2.5);

                if (isFrontLeg) {
                    // Smooth phase morph: 4-beat lateral walk (LF 0.75, RF 0.25) -> paired gallop forelegs (LF 0.69, RF 0.83)
                    float legOffFrac = (chan > 0.0) ? (0.75 - 0.06 * runBlend) : (0.25 - 0.42 * runBlend);
                    float3 step = evalElephantStepCycle(stridePhase + legOffFrac * TWO_PI, liveDuty);
                    float footDZ = step.x * swingAmp * zScale;
                    float footDY = step.y * (frontHipY * (0.18 + (0.13 + 0.08 * isAgile) * runBlend)) * gaitBlend;
                    float stanceFlat = 1.0 - smoothstep(0.02, 0.24, step.y * gaitBlend);
                    p.x += torsoSwayX * (1.0 - w);
                    applyTwoBoneLegIK(
                        p, n, w,
                        float2(frontHipZ, frontHipY),
                        float2(frontHipZ - 0.055 * frontHipY, frontHipY * 0.50),
                        float2(frontHipZ, 0.0),
                        float2(0.0, torsoHeave),
                        float2(footDZ, footDY),
                        1.0,
                        stanceFlat,
                        frontHipY * (0.036 + 0.045 * runBlend)
                    );
                } else if (isRearLeg) {
                    // Smooth phase morph: 4-beat lateral walk (LR 0.00, RR 0.50) -> paired gallop hind push-off (LR 0.18, RR 0.32)
                    float legOffFrac = (chan > 0.0) ? (0.00 + 0.18 * runBlend) : (0.50 - 0.18 * runBlend);
                    float3 step = evalElephantStepCycle(stridePhase + legOffFrac * TWO_PI, liveDuty);
                    float footDZ = step.x * swingAmp * zScale;
                    float footDY = step.y * (rearHipY * (0.17 + (0.13 + 0.08 * isAgile) * runBlend)) * gaitBlend;
                    float stanceFlat = 1.0 - smoothstep(0.02, 0.24, step.y * gaitBlend);
                    p.x += torsoSwayX * (1.0 - w);
                    applyTwoBoneLegIK(
                        p, n, w,
                        float2(rearHipZ, rearHipY),
                        float2(rearHipZ - rearBend * 0.065 * rearHipY, rearHipY * 0.50),
                        float2(rearHipZ, 0.0),
                        float2(0.0, torsoHeave),
                        float2(footDZ, footDY),
                        rearBend,
                        stanceFlat,
                        rearHipY * (0.038 + 0.048 * runBlend)
                    );
                } else {
                    p.y += torsoHeave;
                    p.x += torsoSwayX;
                    if (chan > 1.5 && chan < 2.5) {
                        // Alertness suppresses grass-grazing dip & lifts head to watch cyclist curiously!
                        float calmIdle = (1.0 - gaitBlend) * (1.0 - alertLvl);
                        float grazeWave = max(0.0, sin(fmod(t * 0.52 + animSeed, TWO_PI)));
                        float scanX = sin(fmod(t * 0.82 + animSeed * 1.7, TWO_PI)) * mix(0.18, 0.07, gaitBlend) * (1.0 - alertLvl * 0.78);
                        p.x += (turnBias * (swingAmp * 1.15) + scanX) * w * w;
                        p.y += (cos(stridePhase * 2.0) * 0.042 * gaitBlend - grazeWave * 0.28 * calmIdle + frontHipY * 0.07 * alertLvl * (1.0 - runBlend)) * w * w;
                        p.z -= (grazeWave * 0.14 * calmIdle + frontHipY * 0.08 * runBlend) * w;
                        float3 neckPivot = float3(0.0, frontHipY * 1.12, frontHipZ - frontHipY * 0.16);
                        applyNeckHeadLook(p, n, neckPivot, lookYaw * w, headPitch * w);
                    } else if (chan < -1.5 && chan > -2.5) {
                        p.x += (turnBias * (swingAmp * 1.65) + sin(stridePhase) * 0.12 * gaitBlend
                              + sin(fmod(t * 1.8 + animSeed, TWO_PI)) * 0.08 * (1.0 - gaitBlend)) * w;
                        // Alert deer/ibex/running tail flag lift!
                        p.y += (0.08 * alertLvl + 0.12 * runBlend) * frontHipY * w;
                    }
                }
            } else {
                // Static fallback grazing / alert standing: keep all 4 legs firmly planted!
                bool isLegVert = (abs(chan) > 0.5 && abs(chan) < 1.5) || (abs(chan) > 2.5);
                float bodyAtten = isLegVert ? (1.0 - w) : 1.0;
                p.y += sin(fmod(t * 1.4 + phase, TWO_PI)) * 0.015 * bodyAtten;
                if (chan > 1.5 && chan < 2.5) {
                    float grazeWave = sin(fmod(t * 0.55 * speed + phase, TWO_PI));
                    float scanX = sin(fmod(t * 0.85 * speed + phase * 1.7, TWO_PI)) * 0.16;
                    p.x += scanX * w * w;
                    p.y -= max(0.0, grazeWave) * 0.28 * w * w;
                    p.z -= max(0.0, grazeWave) * 0.14 * w;
                } else if (chan < -1.5 && chan > -2.5) {
                    p.x += sin(fmod(t * 1.8 + phase, TWO_PI)) * 0.08 * w;
                }
            }
        } else if (mode == 5) {
            // FLOCKING CORVIDS (Crows & Mountain Jays): perched on road/trees -> startled burst -> wheeling flight -> alight!
            float flightBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
            float wingOpen = smoothstep(0.0, 0.22, flightBlend);
            outWingOpen = wingOpen;
            pitch = orbitOrWalk;
            bankRoll = speed;

            if (wingOpen < 0.98) {
                float hop = pow(max(0.0, sin(fmod(t * 1.15 + phase * 1.7, TWO_PI))), 14.0) * 0.055 * (1.0 - wingOpen);
                p.y += hop;
            }
            if (abs(chan) > 0.5 && abs(chan) < 1.5) {
                float wingSign = (chan > 0.0) ? -1.0 : 1.0;
                // Preserve wing chord & camber along the flank when folded so perched birds keep visible folded wings!
                float chordRel = clamp(p.z, -0.14, 0.18);
                float camberRel = p.y - 0.24;
                float3 foldedP = float3(
                    wingSign * (0.086 - 0.020 * w + max(0.0, camberRel) * 0.45),
                    0.23 - 0.075 * w - chordRel * 0.36,
                    0.04 + 0.24 * w + chordRel * 0.42
                );
                float3 foldedN = normalize(float3(wingSign * 0.85, 0.52, 0.0));
                p = mix(foldedP, p, wingOpen);
                n = normalize(mix(foldedN, n, wingOpen));
                if (wingOpen > 0.01) {
                    float glideDip = 0.65 + 0.35 * sin(fmod(t * 1.45 + phase, TWO_PI));
                    float flapAng = fmod(t * 11.2 + phase * 2.3, TWO_PI);
                    float flapWave = sin(flapAng) * 0.82 * glideDip * wingOpen;
                    p.y += flapWave * w * w * (abs(p.x) * 0.68 + 0.12);
                    p.x -= wingSign * abs(flapWave) * w * 0.06;
                    n = normalize(n + float3(-wingSign * flapWave * 0.35 * w, 0.0, 0.0));
                }
            } else if (chan > 2.5) {
                // Tuck legs back cleanly against belly in flight
                p.y += 0.11 * w * wingOpen;
                p.z += 0.14 * w * wingOpen;
            } else if (chan > 1.5 && chan < 2.5) {
                // Curious perched head-tilts & pecking dips when calm on road/branches
                float perchFactor = 1.0 - wingOpen;
                float lookYaw = sin(fmod(t * 1.5 + phase, TWO_PI)) * 0.44 * perchFactor;
                float peckDip = pow(max(0.0, sin(fmod(t * 0.72 + phase * 2.1, TWO_PI))), 10.0) * 0.13 * perchFactor;
                float3 pivot = float3(0.0, 0.28, -0.09);
                float3 d = p - pivot;
                float cyH = cos(lookYaw * w), syH = sin(lookYaw * w);
                d = float3(d.x * cyH - d.z * syH, d.y - peckDip * w, d.x * syH + d.z * cyH);
                p = pivot + d;
            } else if (chan < -1.5 && chan > -2.5) {
                p.y += sin(fmod(t * 2.4 + phase, TWO_PI)) * 0.016 * w * (1.0 - wingOpen);
            }
        } else if (mode == 6) {
            // SMALL SONGBIRDS (Bluebirds & Alpine Wrens): perched hops/tail-bobs + periodic undulating flit-arcs!
            float flitAmp = max(0.0, orbitOrWalk);
            float cycleT = fract(t * (0.14 * max(0.3, speed)) + phase * 0.159155);
            float flitU = clamp((cycleT - 0.62) / 0.38, 0.0, 1.0);
            float inFlight = (flitAmp > 0.3) ? (smoothstep(0.0, 0.07, flitU) * (1.0 - smoothstep(0.93, 1.0, flitU))) : 0.0;
            float wingOpen = smoothstep(0.0, 0.20, inFlight);
            outWingOpen = wingOpen;

            if (inFlight > 0.001) {
                float ang = flitU * TWO_PI;
                float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
                float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
                float fwdOff = (1.0 - cos(ang)) * 0.50 * flitAmp;
                float sideOff = sin(ang) * 0.42 * flitAmp;
                float arcY = sin(flitU * 3.14159265) * (0.95 + 0.24 * flitAmp) + sin(flitU * 18.84955) * 0.12 * inFlight;
                worldCenter.xz += fwdBase * fwdOff + rightBase * sideOff;
                worldCenter.y += arcY;

                float dfwd = sin(ang) * 0.50 * flitAmp;
                float dside = cos(ang) * 0.42 * flitAmp;
                float2 velXZ = fwdBase * dfwd + rightBase * dside;
                float horizSpd = length(velXZ);
                if (horizSpd > 0.05) {
                    yaw = atan2(velXZ.x, -velXZ.y);
                }
                float dy = cos(flitU * 3.14159265) * (0.48 + 0.12 * flitAmp);
                pitch = clamp(atan2(dy, max(0.4, horizSpd)), -0.45, 0.50) * inFlight;
                bankRoll = -0.26 * inFlight;
            } else {
                float hop = pow(max(0.0, sin(fmod(t * 2.1 * speed + phase, TWO_PI))), 10.0) * 0.042;
                p.y += hop;
            }

            if (abs(chan) > 0.5 && abs(chan) < 1.5) {
                float wingSign = (chan > 0.0) ? -1.0 : 1.0;
                // Preserve chord & camber when folded against flanks so perched bluebirds/wrens show crisp folded wings
                float chordRel = clamp(p.z, -0.09, 0.12);
                float camberRel = p.y - 0.18;
                float3 foldedP = float3(
                    wingSign * (0.058 - 0.014 * w + max(0.0, camberRel) * 0.40),
                    0.18 - 0.045 * w - chordRel * 0.38,
                    0.02 + 0.15 * w + chordRel * 0.45
                );
                float3 foldedN = normalize(float3(wingSign * 0.85, 0.52, 0.0));
                p = mix(foldedP, p, wingOpen);
                n = normalize(mix(foldedN, n, wingOpen));
                if (wingOpen > 0.01) {
                    float flapAng = fmod(t * 22.0 + phase * 3.1, TWO_PI);
                    float flapWave = sin(flapAng) * 0.92 * wingOpen;
                    p.y += flapWave * w * w * (abs(p.x) * 0.78 + 0.08);
                    n = normalize(n + float3(-wingSign * flapWave * 0.35 * w, 0.0, 0.0));
                }
            } else if (chan > 2.5) {
                p.y += 0.08 * w * wingOpen;
                p.z += 0.10 * w * wingOpen;
            } else if (chan > 1.5 && chan < 2.5) {
                float perchFactor = 1.0 - wingOpen;
                float lookYaw = sin(fmod(t * 2.2 * speed + phase, TWO_PI)) * 0.46 * perchFactor;
                float3 pivot = float3(0.0, 0.21, -0.06);
                float3 d = p - pivot;
                float cyH = cos(lookYaw * w), syH = sin(lookYaw * w);
                d = float3(d.x * cyH - d.z * syH, d.y + sin(fmod(t * 3.1 + phase, TWO_PI)) * 0.015 * w * perchFactor, d.x * syH + d.z * cyH);
                p = pivot + d;
            } else if (chan < -1.5 && chan > -2.5) {
                // Jaunty songbird/wren tail bob!
                p.y += sin(fmod(t * 4.2 * speed + phase, TWO_PI)) * 0.022 * w * (1.0 - wingOpen);
            }
        } else if (mode == 7) {
            // HIGH-SOARING VULTURES: lazy wide thermal kettles, pronounced V-dihedral rocking glide & rare heavy wingbeats!
            float orbitR = max(20.0, orbitOrWalk);
            float angSpeed = (speed * 7.0) / orbitR;
            float orbitAng = fmod(baseYaw + t * angSpeed + phase, TWO_PI);
            worldCenter.x += cos(orbitAng) * orbitR;
            worldCenter.z += sin(orbitAng) * orbitR;
            float bobT = fmod(t * 0.36 + phase, TWO_PI);
            worldCenter.y += sin(bobT) * 2.2;
            float2 skyVel = float2(-sin(orbitAng), cos(orbitAng));
            yaw = atan2(skyVel.x, -skyVel.y);
            // Characteristic Turkey Vulture teetering dihedral roll in rising thermals!
            bankRoll = -(0.18 + 0.14 * sin(fmod(t * 1.15 + phase * 1.9, TWO_PI)));
            pitch = cos(bobT) * 0.04;

            // Almost pure effortless soaring with rare slow lazy flaps
            float flapBurst = pow(max(0.0, sin(fmod(t * 0.24 + phase * 1.3, TWO_PI))), 6.0);
            float flapWave = sin(fmod(t * 2.6 + phase, TWO_PI)) * (0.36 * flapBurst + 0.025);
            if (abs(chan) > 0.5 && abs(chan) < 1.5) {
                float wingSign = (chan > 0.0) ? -1.0 : 1.0;
                p.y += flapWave * w * w * (abs(p.x) * 0.55 + 0.25);
                p.x -= wingSign * abs(flapWave) * w * 0.07;
                n = normalize(n + float3(-wingSign * flapWave * 0.28 * w, 0.0, 0.0));
            }
        } else if (mode == 8) {
            // SHORE & WADING BIRDS (Great Blue Heron & White Ibis):
            // Patient stalking with sudden dart-strike (Heron) or rhythmic curved-bill probing/sweeping (Ibis)!
            bool isIbis = (inst.poseParams.x > 0.5);
            float spd = max(0.45, speed);

            // Subtle breathing poise while standing in shallow water or on shoreline bars
            float breath = sin(fmod(t * 1.15 * spd + phase, TWO_PI)) * 0.007;
            if (abs(chan) < 0.5 || abs(chan) > 2.5) {
                p.y += breath;
            }

            if (chan > 1.5 && chan < 2.5) {
                if (!isIbis) {
                    // Great Blue Heron: poised stealth scanning + sudden downward fishing dart-strike!
                    float3 pivot = float3(0.0, 0.64, -0.18);
                    float scanYaw = sin(fmod(t * 0.48 * spd + phase, TWO_PI)) * 0.36
                                  + sin(fmod(t * 1.12 * spd + phase * 1.7, TWO_PI)) * 0.12;
                    float strikeCycle = fract(t * 0.095 * spd + phase * 0.159155);
                    float strikeDown = smoothstep(0.76, 0.81, strikeCycle) * (1.0 - smoothstep(0.84, 0.94, strikeCycle));
                    float neckYaw = scanYaw * (1.0 - strikeDown) * w;
                    float neckPitch = (-0.98 * strikeDown + sin(fmod(t * 0.85 * spd + phase, TWO_PI)) * 0.06 * (1.0 - strikeDown)) * w;
                    applyNeckHeadLook(p, n, pivot, neckYaw, neckPitch);
                    p.z -= 0.13 * strikeDown * w;
                } else {
                    // White Ibis: rhythmic curved-bill shallow probing & tactile side-to-side sweeping!
                    float3 pivot = float3(0.0, 0.42, -0.14);
                    float probeWave = smoothstep(-0.12, 0.58, sin(fmod(t * 0.56 * spd + phase, TWO_PI)));
                    float sweepYaw = sin(fmod(t * 3.5 * spd + phase * 2.1, TWO_PI)) * 0.28 * probeWave;
                    float scanYaw = sin(fmod(t * 1.15 * spd + phase, TWO_PI)) * 0.38 * (1.0 - probeWave);
                    float peckBob = sin(fmod(t * 6.4 * spd + phase, TWO_PI)) * 0.08 * probeWave;
                    float neckYaw = (sweepYaw + scanYaw) * w;
                    float neckPitch = (-0.78 * probeWave + peckBob) * w;
                    applyNeckHeadLook(p, n, pivot, neckYaw, neckPitch);
                    p.z -= 0.06 * probeWave * w;
                }
            } else if (chan < -1.5 && chan > -2.5) {
                p.y += sin(fmod(t * 1.9 * spd + phase, TWO_PI)) * 0.010 * w;
            }
        } else if (mode == 9) {
            // SWIMMING & BANK-RESTING WATER WILDLIFE (Canada Goose, River Otter, Beaver, Muskrat):
            // Supports both buoyant open-water / river-slope swimming AND shoreline basking / grazing!
            int sKind = int(round(inst.poseParams.x));
            bool inWater = (inst.poseParams.y > 0.5);
            float spd = max(0.45, speed);
            float waterSlope = inst.behaviorParams.w;

            if (inWater) {
                if (orbitOrWalk > 0.15) {
                    float a = orbitOrWalk;
                    float b = max(0.35, (inst.poseParams.w > 0.10) ? inst.poseParams.w : (a * 0.42));
                    float swimSpd = (sKind == 1) ? 1.30 : ((sKind == 0) ? 0.50 : ((sKind == 2) ? 0.60 : 0.56));
                    swimSpd *= spd;
                    float perim = max(2.0, 3.14159265 * (a + b));
                    float ang = fmod(t * (swimSpd * TWO_PI / perim) + phase, TWO_PI);
                    float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
                    float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
                    float fwdOff = cos(ang) * a;
                    float sideOff = sin(ang) * b;
                    worldCenter.xz += fwdBase * fwdOff + rightBase * sideOff;
                    worldCenter.y -= fwdOff * waterSlope;

                    float dfwd = -sin(ang) * a;
                    float dside = cos(ang) * b;
                    float2 velXZ = fwdBase * dfwd + rightBase * dside;
                    float horizLen = max(0.05, length(velXZ));
                    yaw = atan2(velXZ.x, -velXZ.y);
                    float dy = -dfwd * waterSlope;
                    pitch = clamp(atan2(dy, horizLen), -0.22, 0.22);
                    if (sKind == 1) {
                        bankRoll = -0.14 * cos(ang);
                    }
                }

                // Gentle buoyant water-ripple bob
                worldCenter.y += sin(fmod(t * 2.3 * spd + phase, TWO_PI)) * ((sKind == 0) ? 0.015 : 0.011);

                if (sKind == 0) {
                    // Canada Goose: proud gliding paddle, calm head scanning & occasional drinking/dabbling dip!
                    bankRoll += sin(fmod(t * 3.4 * spd + phase, TWO_PI)) * 0.028;
                    if (chan > 1.5 && chan < 2.5) {
                        float3 pivot = float3(0.0, 0.33, -0.22);
                        float dabble = pow(max(0.0, sin(fmod(t * 0.42 * spd + phase * 1.7, TWO_PI))), 10.0);
                        float lookY = sin(fmod(t * 0.95 * spd + phase, TWO_PI)) * 0.36 * (1.0 - dabble);
                        applyNeckHeadLook(p, n, pivot, lookY * w, -0.62 * dabble * w);
                    } else if (chan < -1.5 && chan > -2.5) {
                        p.y += sin(fmod(t * 2.6 * spd + phase, TWO_PI)) * 0.014 * w;
                    }
                } else if (sKind == 1) {
                    // River Otter: sinuous aquatic undulation, sweeping rudder tail & C1-smooth playful porpoising arch!
                    float swimWave = fmod(t * 5.6 * spd + phase, TWO_PI);
                    float halfWave = fmod(t * 2.8 * spd + phase * 0.5, TWO_PI);
                    float porpCycle = fract(t * 0.14 * spd + phase * 0.159155);
                    if (porpCycle > 0.65) {
                        float uP = (porpCycle - 0.65) / 0.35;
                        float sP = sin(uP * 3.14159265);
                        worldCenter.y += (sP * sP) * 0.065;
                        // Exact derivative of sin^2(pi*u) is proportional to sin(2*pi*u) -> C1-smooth 0 at both boundaries!
                        pitch += sin(uP * TWO_PI) * 0.18;
                    }
                    if (abs(chan) < 0.5) {
                        p.x += sin(swimWave + w * 1.4) * 0.028;
                        p.y += sin(halfWave + w * 1.8) * 0.016;
                    } else if (chan < -1.5 && chan > -2.5) {
                        p.x += sin(swimWave - w * 2.6) * 0.11 * w;
                        p.y += cos(swimWave - w * 2.2) * 0.048 * w;
                    } else if (chan > 1.5 && chan < 2.5) {
                        float3 pivot = float3(0.0, 0.22, -0.33);
                        float lookY = sin(fmod(t * 1.35 * spd + phase, TWO_PI)) * 0.34;
                        applyNeckHeadLook(p, n, pivot, lookY * w, 0.08 * w);
                    }
                } else if (sKind == 2) {
                    // Beaver: steady purposeful swim with subtle broad flat-paddle tail scull!
                    if (chan < -1.5 && chan > -2.5) {
                        float scull = fmod(t * 3.4 * spd + phase, TWO_PI);
                        p.x += sin(scull - w * 1.4) * 0.055 * w;
                        p.y += sin(scull * 2.0) * 0.016 * w;
                    } else if (chan > 1.5 && chan < 2.5) {
                        float3 pivot = float3(0.0, 0.23, -0.26);
                        float lookY = sin(fmod(t * 0.85 * spd + phase, TWO_PI)) * 0.28;
                        applyNeckHeadLook(p, n, pivot, lookY * w, 0.05 * w);
                    }
                } else {
                    // Muskrat: brisk waterline swim with signature rapid side-to-side slender rudder-tail whip!
                    float whip = fmod(t * 8.4 * spd + phase, TWO_PI);
                    if (abs(chan) < 0.5) {
                        p.x += sin(whip) * 0.010;
                    } else if (chan < -1.5 && chan > -2.5) {
                        p.x += sin(whip - w * 2.4) * 0.072 * w;
                    } else if (chan > 1.5 && chan < 2.5) {
                        float3 pivot = float3(0.0, 0.12, -0.14);
                        float lookY = sin(fmod(t * 1.9 * spd + phase, TWO_PI)) * 0.32;
                        applyNeckHeadLook(p, n, pivot, lookY * w, 0.04 * w);
                    }
                }
            } else {
                // Shoreline bank resting / grazing / basking / gnawing (feet planted cleanly!)
                if (sKind == 0) {
                    // Shore Canada Goose: peaceful meadow grazing dips & upright sentinel scans
                    if (chan > 1.5 && chan < 2.5) {
                        float3 pivot = float3(0.0, 0.33, -0.22);
                        float graze = smoothstep(0.15, 0.72, sin(fmod(t * 0.45 * spd + phase, TWO_PI)));
                        float nibble = sin(fmod(t * 4.8 * spd + phase, TWO_PI)) * 0.07 * graze;
                        float scanY = sin(fmod(t * 1.05 * spd + phase * 1.4, TWO_PI)) * 0.42 * (1.0 - graze);
                        applyNeckHeadLook(p, n, pivot, scanY * w, (-0.92 * graze + nibble) * w);
                    } else if (chan < -1.5 && chan > -2.5) {
                        p.y += sin(fmod(t * 1.8 * spd + phase, TWO_PI)) * 0.012 * w;
                    }
                } else if (sKind == 1) {
                    // Bank-basking River Otter: curious alert scanning & playful tail sway
                    if (chan > 1.5 && chan < 2.5) {
                        float3 pivot = float3(0.0, 0.22, -0.33);
                        float lookY = sin(fmod(t * 1.25 * spd + phase, TWO_PI)) * 0.46;
                        float liftP = (0.14 + 0.10 * sin(fmod(t * 0.75 * spd + phase * 1.5, TWO_PI)));
                        applyNeckHeadLook(p, n, pivot, lookY * w, liftP * w);
                    } else if (chan < -1.5 && chan > -2.5) {
                        p.x += sin(fmod(t * 2.1 * spd + phase, TWO_PI) - w * 1.3) * 0.065 * w;
                    }
                } else if (sKind == 2) {
                    // Bank-foraging Beaver: rhythmic gnawing/nibbling dips punctuated by alert pauses
                    if (chan > 1.5 && chan < 2.5) {
                        float3 pivot = float3(0.0, 0.23, -0.26);
                        float gnawBout = smoothstep(0.05, 0.60, sin(fmod(t * 0.52 * spd + phase, TWO_PI)));
                        float gnawBob = sin(fmod(t * 5.2 * spd + phase, TWO_PI)) * 0.12 * gnawBout;
                        float scanY = sin(fmod(t * 1.1 * spd + phase, TWO_PI)) * 0.34 * (1.0 - gnawBout);
                        applyNeckHeadLook(p, n, pivot, scanY * w, (-0.28 * gnawBout + gnawBob) * w);
                    } else if (chan < -1.5 && chan > -2.5) {
                        p.y += sin(fmod(t * 1.4 * spd + phase, TWO_PI)) * 0.008 * w;
                    }
                } else {
                    // Bank-edge Muskrat: quick alert twitches & rapid nibbles
                    if (chan > 1.5 && chan < 2.5) {
                        float3 pivot = float3(0.0, 0.12, -0.14);
                        float lookY = sin(fmod(t * 2.2 * spd + phase, TWO_PI)) * 0.44;
                        float nibP = -0.18 * smoothstep(0.2, 0.8, sin(fmod(t * 0.85 * spd + phase, TWO_PI)));
                        applyNeckHeadLook(p, n, pivot, lookY * w, nibP * w);
                    } else if (chan < -1.5 && chan > -2.5) {
                        p.x += sin(fmod(t * 3.1 * spd + phase, TWO_PI)) * 0.025 * w;
                    }
                }
            }
        }

        // Apply banking roll & pitch (primarily for soaring eagles, vultures, flocking birds & pterodactyls)
        if (abs(bankRoll) > 1e-4) {
            float cr = cos(bankRoll), sr = sin(bankRoll);
            p = float3(p.x * cr - p.y * sr, p.x * sr + p.y * cr, p.z);
            n = float3(n.x * cr - n.y * sr, n.x * sr + n.y * cr, n.z);
        }
        if (abs(pitch) > 1e-4) {
            float cp = cos(pitch), sp = sin(pitch);
            p = float3(p.x, p.y * cp - p.z * sp, p.y * sp + p.z * cp);
            n = float3(n.x, n.y * cp - n.z * sp, n.y * sp + n.z * cp);
        }

        // Scale + Yaw into world space
        p *= scale;
        float cy = cos(yaw), sy = sin(yaw);
        float3 rotP = float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy);
        float3 rotN = normalize(float3(n.x * cy - n.z * sy, n.y, n.x * sy + n.z * cy));

        outWorldPos = worldCenter + rotP;
        outWorldNorm = rotN;
        outYaw = yaw;
    }

    vertex WildlifeOut wildlifeVertex(
        VertexIn in [[stage_in]],
        constant RideUniforms& u [[buffer(1)]],
        const device WildlifeInstance* instances [[buffer(2)]],
        const device float4x4* rigBones [[buffer(3)]],
        uint iid [[instance_id]]
    ) {
        WildlifeInstance inst = instances[iid];
        WildlifeOut out;

        // Instant zero-stutter GPU density & prehistoric toggle filtering!
        int animModeInt = int(round(in.extra.w));
        float density = u.wildlifeParams.x;
        bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
        bool isSkinnedRig = (abs(u.wildlifeParams.z - 4.0) < 0.25);
        bool isDynamicGround = (u.wildlifeParams.z > 2.5 && u.wildlifeParams.z < 4.5);
        bool isPrehistoricGated = (animModeInt != 5 && animModeInt < 8) && !isDynamicGround && (inst.behaviorParams.w > 0.5 && !allowPrehistoric);
        if (inst.behaviorParams.x > density || isPrehistoricGated) {
            out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
            out.worldPos = float3(0);
            out.localPos = float3(0);
            out.worldNormal = float3(0, 1, 0);
            out.color = float4(0);
            out.extra = float4(0);
            out.viewDist = 1e6;
            out.hueShift = 0;
            out.distFade = 0;
            out.animYaw = 0;
            out.isWingSheet = 0;
            return out;
        }

        float3 wPos;
        float3 wNorm;
        float animYaw;
        float wingOpen = 1.0;
        if (isSkinnedRig) {
            float3 p = in.position;
            float3 n = in.normal;
            skinLandAnimalVertex(p, n, in.uv, in.extra.w, rigBones, iid);
            float scale = inst.positionAndScale.w;
            float yaw = inst.motionParams.x;
            p *= scale;
            float cy = cos(yaw), sy = sin(yaw);
            float3 rotP = float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy);
            float3 rotN = normalize(float3(n.x * cy - n.z * sy, n.y, n.x * sy + n.z * cy));
            wPos = inst.positionAndScale.xyz + rotP;
            wNorm = rotN;
            animYaw = yaw;
        } else {
            animateWildlifeVertex(in.position, in.normal, in.uv, in.extra.w, inst, u.cameraPos.w, isDynamicGround, u.wildlifeLegIK, u.wildlifeGaitParams, wPos, wNorm, animYaw, wingOpen);
        }

        wPos += u.modelMatrix[3].xyz;
        float vDist = length(wPos - u.cameraPos.xyz);
        bool isSkyWorld = (int(round(u.forwardDir.w)) == 3);
        float aheadDist = inst.motionParams.w - u.rideParams.x;
        float distFade = isSkyWorld
            ? (1.0 - smoothstep(720.0, 960.0, vDist))
            : (1.0 - smoothstep(460.0, 650.0, aheadDist));

        // Identify open single-surface cambered wing/tail sheets on winged birds & pterodactyls
        // so only open sheets flip normals via [[front_facing]], never closed torso/crest/leg tubes or folded wings.
        bool isWingedMode = (animModeInt == 1 || animModeInt == 5 || animModeInt == 6 || animModeInt == 7);
        bool isWing = isWingedMode && (abs(abs(in.uv.x) - 1.0) < 0.15);
        bool isFeatherTail = isWingedMode && (abs(in.uv.x + 2.0) < 0.15) && (in.extra.y > 0.55);

        out.worldPos = wPos;
        out.localPos = in.position;
        out.worldNormal = wNorm;
        out.clipPos = u.viewProjection * float4(wPos, 1.0);
        out.color = in.color;
        out.extra = in.extra;
        out.viewDist = vDist;
        out.hueShift = inst.behaviorParams.y;
        out.distFade = distFade;
        out.animYaw = animYaw;
        out.isWingSheet = ((isWing && wingOpen > 0.10) || isFeatherTail) ? 1.0 : 0.0;
        return out;
    }

    fragment SceneFragOut wildlifeFragment(
        WildlifeOut in [[stage_in]],
        bool isFrontFacing [[front_facing]],
        constant RideUniforms& u [[buffer(0)]],
        depth2d_array<float> shadowMap [[texture(0)]],
        texture3d<float> skyCloudDeckLightTex [[texture(8)]],
        texture3d<float> skyCloudPuffLightTex [[texture(9)]]
    ) {
        if (in.distFade <= 0.004) { discard_fragment(); }
        if (in.distFade < 0.995) {
            float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
            if (in.distFade < ign * 0.86 + 0.06) { discard_fragment(); }
        }

        int style = int(round(u.forwardDir.w));
        bool isSkyIslands = (style == 3);
        bool isAlpine = (style == 1) || isSkyIslands;
        float finish = in.extra.y;
        int animMode = int(round(in.extra.w));
        float ao = clamp(in.extra.z, 0.45, 1.08);
        float3 nGeom = normalize(in.worldNormal);
        float3 sunD = normalize(u.sunDir.xyz);
        float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
        float skyWeather = isSkyIslands
            ? evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz)
            : 0.0;
        float3 sunLight = isSkyIslands ? evalSkySunLight(skyWeather) : (isAlpine ? float3(3.35, 3.18, 2.82) : float3(3.25, 2.92, 2.24));
        float3 skyAmbTint = isSkyIslands ? evalSkyAmbientTint(skyWeather) : float3(1.0);

        // Single-sheet soaring wings & eagle tail are wound CCW from above (with setFrontFacing(.counterClockwise)),
        // so hardware [[front_facing]] cleanly identifies dorsal vs. ventral sides with zero mid-triangle seam!
        bool isWingUnderside = (in.isWingSheet > 0.5) && !isFrontFacing;
        if (isWingUnderside) {
            nGeom = -nGeom;
            ao *= 0.84;
        }
        float3 n = nGeom;

        // Object-local coordinates lock procedural hide/fur/feather detail to the animal's anatomy (zero swimming!)
        float3 lp = in.localPos;
        float fwL = max(length(fwidth(lp)), 1e-4);
        float cyYaw = cos(in.animYaw), syYaw = sin(in.animYaw);

        // Organic per-individual coat/hide hue variation & biological countershading
        float3 baseCol = in.color.rgb;
        float colLum = dot(baseCol, float3(0.299, 0.587, 0.114));
        bool isGlossyEye = (finish > 0.85 && colLum < 0.075);
        if (!isGlossyEye) {
            baseCol *= float3(1.0 + in.hueShift * 0.08, 1.0 + in.hueShift * 0.03, 1.0 - in.hueShift * 0.06);
            if (isWingUnderside) {
                baseCol *= 0.88;
            }
        }

        // Offset shadow lookup toward the sun for winged/soaring birds so thin single-sheet wings never
        // self-shadow across coarse cascade texels, while tree/mountain shadows still shade them naturally!
        float shadow;
        if (animMode == 1 || animMode == 7) {
            shadow = sampleShadow(in.worldPos + sunD * 0.90, nGeom, sunD, in.viewDist, u, shadowMap, 0.04);
        } else if (animMode == 5 || animMode == 6) {
            shadow = sampleShadow(in.worldPos + sunD * 0.40, nGeom, sunD, in.viewDist, u, shadowMap, 0.035);
        } else {
            shadow = sampleShadow(in.worldPos, nGeom, sunD, in.viewDist, u, shadowMap, 0.065);
        }
        if (isSkyIslands) {
            shadow *= evalSkyIslandsCloudShadow(in.worldPos, u.cameraPos.w, skyCloudDeckLightTex, skyCloudPuffLightTex);
        }
        float riderShadow = mix(0.40, 1.0, shadow);

        float3 col;
        if (finish > 0.85) {
            if (isGlossyEye) {
                // Wet obsidian eye sphere with crisp HDR corneal sun glint & analytical Sky/Mountain IBL reflection!
                float3 halfVec = normalize(sunD + viewDir);
                float ndv = clamp(dot(n, viewDir), 0.02, 1.0);
                float fres = 0.05 + 0.72 * pow(1.0 - ndv, 4.4);
                float3 envRefl = evalSpecularIBL(reflect(-viewDir, n), 0.04, sunD, isAlpine);
                float ndl = max(0.0, dot(n, sunD)) * riderShadow;
                float glint = pow(max(0.0, dot(n, halfVec)), 140.0) * 1.90 * shadow;
                col = srgbToLinear(baseCol) * (evalDiffuseIBL(n, isAlpine) * skyAmbTint * 0.6 + sunLight * ndl * 0.8) + envRefl * fres + sunLight * glint;
            } else {
                // Antlers, Ibex horns, beaks, claws, hooves, toenails: annular keratin growth rings + weathered tips
                float ringFade = 1.0 - smoothstep(0.015, 0.06, fwL);
                float ringPhase = (lp.y * 28.0 + lp.z * 22.0 + vnoise3(lp * 7.5) * 2.2);
                float ring = 0.5 + 0.5 * sin(ringPhase);
                if (ringFade > 0.02) {
                    float dRing = cos(ringPhase) * 0.5 * ringFade;
                    float3 gL = float3(0.0, dRing * 28.0, dRing * 22.0) * 0.014;
                    float3 gW = float3(gL.x * cyYaw - gL.z * syYaw, gL.y, gL.x * syYaw + gL.z * cyYaw);
                    n = normalize(n - (gW - n * dot(gW, n)));
                }
                float3 halfVec = normalize(sunD + viewDir);
                float3 skyAmb = evalDiffuseIBL(n, isAlpine) * skyAmbTint;
                float grain = fbm3(lp * 4.5);
                float ringShade = mix(0.84, 1.08, mix(0.5, ring, ringFade));
                float ndl = max(0.0, dot(n, sunD)) * riderShadow;
                float spec = pow(max(0.0, dot(n, halfVec)), 32.0) * 0.24 * shadow;
                col = srgbToLinear(baseCol * ringShade * (0.88 + 0.22 * grain)) * (skyAmb + sunLight * ndl * 0.94) * ao + sunLight * spec;
            }
        } else if (finish > 0.55) {
            // Avian plumage (Eagles, Ravens, Grouse): scalloped overlapping feather layers + barb bump relief
            float barbFade = 1.0 - smoothstep(0.006, 0.025, fwL);
            float scallopPhase = lp.z * 32.0 + sin(lp.x * 26.0 + lp.y * 14.0) * 1.4;
            float scallop = 0.5 + 0.5 * sin(scallopPhase);
            float fineBarb = (barbFade > 0.02) ? vnoise3(lp * float3(48.0, 24.0, 14.0)) : 0.5;
            if (barbFade > 0.02) {
                float dS = cos(scallopPhase) * 0.5 * barbFade;
                float3 gL = float3(dS * 12.0, dS * 6.0, dS * 32.0) * 0.012;
                float3 gW = float3(gL.x * cyYaw - gL.z * syYaw, gL.y, gL.x * syYaw + gL.z * cyYaw);
                n = normalize(n - (gW - n * dot(gW, n)));
            }
            float3 halfVec = normalize(sunD + viewDir);
            float rim = pow(1.0 - max(0.0, dot(n, viewDir)), 3.0);
            float3 skyAmb = evalDiffuseIBL(n, isAlpine) * skyAmbTint;
            float wrapNdl = clamp((dot(n, sunD) + 0.34) / 1.34, 0.0, 1.0) * riderShadow;
            float spec = pow(max(0.0, dot(n, halfVec)), 28.0) * 0.16 * shadow;
            float plumDetail = mix(1.0, 0.84 + 0.22 * scallop + 0.14 * (fineBarb - 0.5), barbFade);
            float3 featherCol = baseCol * plumDetail;
            col = srgbToLinear(featherCol) * (skyAmb + sunLight * wrapNdl * 0.94) * ao + sunLight * spec + skyAmb * rim * 0.12;
        } else if (finish > 0.20) {
            // DINOSAUR HIDE & PTERODACTYL MEMBRANE (Brachiosaurus, Triceratops, Pterodactyl):
            // Weathered elephantine leather creases + fine cellular pebbled scales + organic mottled hide + matte BRDF!
            float scaleF = (animMode == 4) ? 1.0 : ((animMode == 1) ? 3.2 : 2.1);
            float creaseFade = 1.0 - smoothstep(0.08, 0.30, fwL * scaleF);
            float pebbleFade = 1.0 - smoothstep(0.012, 0.045, fwL * scaleF);

            // 1. Subtle organic branching elephantine skin creases (skipped completely at long range)
            float hCrease = 0.62;
            float3 gradLocal = float3(0.0);
            if (creaseFade > 0.02) {
                hCrease = evalHideCreases(lp, scaleF);
                float eps = 0.065 / scaleF;
                float hx = evalHideCreases(lp + float3(eps, 0.0, 0.0), scaleF);
                float hy = evalHideCreases(lp + float3(0.0, eps, 0.0), scaleF);
                float hz = evalHideCreases(lp + float3(0.0, 0.0, eps), scaleF);
                float3 gCrease = float3(hx - hCrease, hy - hCrease, hz - hCrease) / eps;
                gradLocal += gCrease * (0.11 / scaleF) * creaseFade;
            }

            // 2. Authentic fine pebbled osteoderm scales with analytical 3D bump gradient (band-limited below Nyquist!)
            float scaleH = 0.62;
            float grooveMask = 0.80;
            if (pebbleFade > 0.02) {
                float3 gScale;
                float pebbleFreq = (animMode == 4) ? 6.2 : 5.8;
                evalHideScales3D(lp * (pebbleFreq * scaleF), scaleH, grooveMask, gScale);
                gradLocal += gScale * (0.14 * pebbleFade);
            }

            // Rotate local bump gradient into world space & project cleanly onto tangent plane of nGeom
            float3 gradW = float3(gradLocal.x * cyYaw - gradLocal.z * syYaw, gradLocal.y, gradLocal.x * syYaw + gradLocal.z * cyYaw);
            float3 surfGrad = gradW - nGeom * dot(gradW, nGeom);
            n = normalize(nGeom - surfGrad);

            // 3. Natural biological hide coloration: broad dappled camouflage mottling, warm pale countershaded belly,
            //    subtle recessed crease & scale shading, and dusty earthy lower legs (grounding feet into terrain!)
            float macroPatch = fbm3(lp * (0.42 * scaleF) + float3(3.1, 0.7, 5.4));
            float medMottle  = fbm3(lp * (1.35 * scaleF) + float3(11.2, 4.3, 2.9));
            float fineGrain  = vnoise3(lp * (3.6 * scaleF) + float3(5.7, 2.1, 8.3));
            float dorsalMask = smoothstep(-0.10, 0.58, nGeom.y);
            float bellyMask  = smoothstep(0.18, -0.58, nGeom.y);

            float dapple = smoothstep(0.38, 0.68, macroPatch * 0.62 + medMottle * 0.38);
            float3 darkDapple = baseCol * float3(0.73, 0.72, 0.66);
            float3 warmTan    = baseCol * float3(1.18, 1.13, 1.00) + float3(0.045, 0.035, 0.02);
            float3 hideCol = mix(baseCol, darkDapple, dapple * (0.36 + 0.30 * dorsalMask));
            hideCol = mix(hideCol, warmTan, (1.0 - dapple) * 0.28 * (1.0 - dorsalMask * 0.45));

            // Pale dusty countershaded underbelly
            hideCol = mix(hideCol, hideCol * 1.24 + float3(0.06, 0.05, 0.03), bellyMask * 0.44);

            // Subtle tactile leather crease + pebbled scale shading (organic pachyderm skin, never gravel!)
            float creaseTex = mix(0.89, 1.05, mix(0.62, hCrease, creaseFade));
            float pebbleTex = mix(0.89, 1.05, mix(0.70, grooveMask * 0.65 + scaleH * 0.35, pebbleFade));
            float leatherGrain = mix(1.0, 0.93 + 0.14 * fineGrain, creaseFade);
            hideCol *= creaseTex * pebbleTex * leatherGrain;

            // Ground-contact alpine dust/earth weathering up the lower legs & ankles
            if (animMode == 4 || animMode == 0) {
                float dustH = (animMode == 4) ? 1.85 : 0.72;
                float dustMask = smoothstep(dustH, 0.06, lp.y) * (0.42 + 0.58 * medMottle);
                float3 dustCol = isAlpine ? float3(0.46, 0.43, 0.36) : float3(0.38, 0.34, 0.26);
                hideCol = mix(hideCol, dustCol, dustMask * 0.44);
            }

            // 4. Dry matte weathered-leather shading in linear HDR (eliminates plastic sheen!)
            float3 halfVec = normalize(sunD + viewDir);
            float rim = pow(1.0 - max(0.0, dot(n, viewDir)), 3.5);
            float3 skyAmb = evalDiffuseIBL(n, isAlpine) * skyAmbTint;
            float rawNdl = dot(n, sunD);
            float wrapNdl = clamp((rawNdl + 0.26) / 1.26, 0.0, 1.0) * riderShadow;
            float leatherSpec = pow(max(0.0, dot(n, halfVec)), 10.0) * 0.032 * (0.45 + 0.55 * scaleH) * shadow;
            float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.5) * 0.36 * shadow;
            float3 sssWing = (animMode == 1) ? (float3(0.28, 0.09, 0.025) * backLit * sunLight) : float3(0.0);
            float3 dustRim = mix(skyAmb, sunLight * 0.30, 0.35) * rim * 0.08;
            col = srgbToLinear(hideCol) * (skyAmb * 1.04 + sunLight * wrapNdl * 0.98) * ao + sunLight * leatherSpec + sssWing + dustRim;
        } else {
            // MAMMALIAN FUR / COAT:
            // - Sleek short coat (`finish <= 0.04`: Red Deer Stag, Alpine Ibex): directional hair tufts + dorsal countershading.
            // - Shaggy grizzly coat (`0.04 < finish <= 0.12`: Brown Bear): adds fast 2-octave shaggy lock clumps & sunlit silver-tip highlights!
            // - Wet semi-aquatic coat (`finish > 0.12`: River Otter, Beaver, Muskrat): glossy water-sheen specular + cool sky Fresnel!
            bool isWetFur = (finish > 0.12);
            bool isShaggyBear = (finish > 0.04 && !isWetFur);
            float shagFade = isShaggyBear ? (1.0 - smoothstep(0.020, 0.075, fwL)) : 0.0;
            float furFade  = 1.0 - smoothstep(0.008, 0.032, fwL);
            float3 furP  = float3(lp.x * 18.0, lp.y * 8.5 + lp.z * 3.5, lp.z * 16.0);
            float shagClump = 0.5;
            float tuft      = (furFade > 0.02) ? vnoise3(furP) : 0.5;
            float macroCoat = fbm3(lp * 2.4 + float3(2.3, 1.1, 4.7));
            float3 gL = float3(0.0);
            if (shagFade > 0.02) {
                float3 shagP = float3(lp.x * 7.2, lp.y * 4.2 + lp.z * 2.4, lp.z * 7.2);
                shagClump = fbm3Fast2(shagP);
                float es = 0.045;
                float sx = fbm3Fast2(shagP + float3(es * 7.2, 0.0, 0.0));
                float sy = fbm3Fast2(shagP + float3(0.0, es * 4.2, 0.0));
                float sz = fbm3Fast2(shagP + float3(0.0, es * 2.4, es * 7.2));
                gL += float3(sx - shagClump, sy - shagClump, sz - shagClump) / es * (0.065 * shagFade);
            }
            if (furFade > 0.02) {
                float e = 0.022;
                float tx = vnoise3(furP + float3(e * 18.0, 0.0, 0.0));
                float ty = vnoise3(furP + float3(0.0, e * 8.5, 0.0));
                float tz = vnoise3(furP + float3(0.0, e * 3.5, e * 16.0));
                gL += float3(tx - tuft, ty - tuft, tz - tuft) / e * ((isWetFur ? 0.024 : 0.048) * furFade);
            }
            if (shagFade > 0.02 || furFade > 0.02) {
                float3 gW = float3(gL.x * cyYaw - gL.z * syYaw, gL.y, gL.x * syYaw + gL.z * cyYaw);
                n = normalize(nGeom - (gW - nGeom * dot(gW, nGeom)));
            }
            float bellyMask = smoothstep(0.15, -0.62, nGeom.y);
            float dorsalMask = smoothstep(0.05, 0.72, nGeom.y);
            float3 furCol = baseCol * mix(0.84, 1.14, macroCoat);
            if (isShaggyBear) {
                // Sunlit silver-tip guard-hair highlights along dorsal tufts + deep shaggy lock shading
                float silverTip = smoothstep(0.54, 0.78, shagClump) * dorsalMask * shagFade;
                furCol = mix(furCol, furCol * 1.22 + float3(0.05, 0.04, 0.025), silverTip * 0.42);
                furCol *= mix(1.0, 0.84 + 0.32 * shagClump, shagFade * 0.65);
            } else if (isWetFur) {
                // Sleek damp semi-aquatic guard hairs darken slightly along the wet dorsal back
                furCol *= mix(1.0, 0.82, dorsalMask * 0.40);
            } else {
                // Sleek cervids & alpine ungulates keep darker dorsal countershading
                furCol *= mix(1.0, 0.84, dorsalMask * 0.45);
            }
            furCol = mix(furCol, furCol * 1.20 + float3(0.04, 0.03, 0.02), bellyMask * 0.32);
            furCol *= mix(1.0, 0.84 + 0.32 * tuft, furFade * (isWetFur ? 0.45 : 0.75));

            // Dusty lower legs / paws (skipped for wet semi-aquatic mammals!)
            if (!isWetFur) {
                float pawDust = smoothstep(0.32, 0.02, lp.y) * (0.4 + 0.6 * macroCoat);
                furCol = mix(furCol, float3(0.32, 0.27, 0.22), pawDust * 0.28);
            }

            float rim = pow(1.0 - max(0.0, dot(n, viewDir)), 2.5);
            float3 skyAmb = evalDiffuseIBL(n, isAlpine) * skyAmbTint;
            float wrapNdl = clamp((dot(n, sunD) + 0.42) / 1.42, 0.0, 1.0) * riderShadow;
            float rimGain = isShaggyBear ? 0.34 : (isWetFur ? 0.22 : 0.28);
            float3 furRim = mix(skyAmb, sunLight * 0.38, isShaggyBear ? 0.60 : 0.50) * rim * rimGain * (0.50 + 0.50 * shadow);
            float3 wetSheen = float3(0.0);
            if (isWetFur) {
                float3 halfVec = normalize(sunD + viewDir);
                float ndv = clamp(dot(n, viewDir), 0.02, 1.0);
                float wetSpec = pow(max(0.0, dot(n, halfVec)), 46.0) * 0.38 * shadow;
                float wetFres = (0.04 + 0.26 * pow(1.0 - ndv, 3.8)) * (0.45 + 0.55 * dorsalMask);
                float3 envRefl = evalSpecularIBL(reflect(-viewDir, n), 0.24, sunD, isAlpine);
                wetSheen = sunLight * wetSpec + envRefl * wetFres;
            }
            col = srgbToLinear(furCol) * (skyAmb * (isShaggyBear ? 1.28 : 1.18) + sunLight * wrapNdl * 0.98) * ao + furRim + wetSheen;
        }

        if (style == 3) {
            col = skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, skyWeather);
        } else if (isAlpine) {
            col = alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
        } else {
            col = naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, style == 2);
        }
        SceneFragOut out;
        out.color = float4(col, 1.0);
        out.waterMask = 0.0;
        return out;
    }

    vertex ShadowWorldOut shadowWildlifeVertex(
        VertexIn in [[stage_in]],
        constant RideUniforms& u [[buffer(1)]],
        const device WildlifeInstance* instances [[buffer(2)]],
        const device float4x4* rigBones [[buffer(3)]],
        uint iid [[instance_id]]
    ) {
        WildlifeInstance inst = instances[iid];
        ShadowWorldOut out;
        int animModeInt = int(round(in.extra.w));
        float density = u.wildlifeParams.x;
        bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
        bool isSkinnedRig = (abs(u.wildlifeParams.z - 4.0) < 0.25);
        bool isDynamicGround = (u.wildlifeParams.z > 2.5 && u.wildlifeParams.z < 4.5);
        bool isPrehistoricGated = (animModeInt != 5 && animModeInt < 8) && !isDynamicGround && (inst.behaviorParams.w > 0.5 && !allowPrehistoric);
        if (inst.behaviorParams.x > density || isPrehistoricGated) {
            out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
            return out;
        }

        float3 wPos;
        float3 wNorm;
        float animYaw;
        float wingOpen = 1.0;
        if (isSkinnedRig) {
            float3 p = in.position;
            float3 n = in.normal;
            skinLandAnimalVertex(p, n, in.uv, in.extra.w, rigBones, iid);
            float scale = inst.positionAndScale.w;
            float yaw = inst.motionParams.x;
            p *= scale;
            float cy = cos(yaw), sy = sin(yaw);
            float3 rotP = float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy);
            wPos = inst.positionAndScale.xyz + rotP;
        } else {
            animateWildlifeVertex(in.position, in.normal, in.uv, in.extra.w, inst, u.cameraPos.w, isDynamicGround, u.wildlifeLegIK, u.wildlifeGaitParams, wPos, wNorm, animYaw, wingOpen);
        }
        wPos += u.modelMatrix[3].xyz;
        out.clipPos = u.lightViewProjection * float4(wPos, 1.0);
        return out;
    }

    // MARK: - Compact Roadside Section Sign Pass (High-DPI Mipmapped Typography + Reflective Metal)

    vertex ShadowWorldOut shadowSignVertex(VertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
        ShadowWorldOut out;
        out.clipPos = u.lightViewProjection * float4(in.position, 1.0);
        return out;
    }

    vertex WorldOut sectionSignVertex(VertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
        WorldOut out;
        float4 worldPos = float4(in.position, 1.0);
        out.worldPos = worldPos.xyz;
        out.localPos = in.position;
        out.worldNormal = normalize(in.normal);
        out.localNormal = normalize(in.normal);
        out.clipPos = u.viewProjection * worldPos;
        out.color = in.color;
        out.uv = in.uv;
        out.extra = in.extra;
        out.viewDist = length(worldPos.xyz - u.cameraPos.xyz);
        return out;
    }

    fragment SceneFragOut sectionSignFragment(
        WorldOut in [[stage_in]],
        constant RideUniforms& u [[buffer(0)]],
        depth2d_array<float> shadowMap [[texture(0)]],
        texture2d_array<float> signTextures [[texture(1)]]
    ) {
        constexpr sampler signSampler(
            coord::normalized,
            filter::linear,
            mip_filter::linear,
            max_anisotropy(8),
            address::clamp_to_edge
        );

        int style = int(round(u.forwardDir.w));
        uint sliceIdx = uint(max(0, int(round(in.extra.x))));
        bool isFace = (in.extra.y > 0.5);

        float3 n = normalize(in.worldNormal);
        float3 sunD = normalize(u.sunDir.xyz);
        float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
        float3 halfVec = normalize(sunD + viewDir);
        // Sign texture array uses .rgba8Unorm_srgb (linear GPU mipmaps + hardware sRGB->linear decode)
        float3 baseLin = isFace
            ? signTextures.sample(signSampler, in.uv, sliceIdx).rgb
            : srgbToLinear(in.color.rgb);

        bool isAlpine = (style == 1);
        float3 sunLight = isAlpine ? float3(3.35, 3.18, 2.82) : float3(3.25, 2.92, 2.24);
        float3 skyAmb = evalDiffuseIBL(n, isAlpine);
        // Offset shadow lookup 32cm toward the sun so the thin 7.2cm sign plate & 5.2cm post never
        // self-shadow across coarse shadow texels while still receiving real tree & mountain shadows!
        float shadow = sampleShadow(in.worldPos + sunD * 0.32, n, sunD, in.viewDist, u, shadowMap, 0.025);

        float3 col;
        if (isFace) {
            // Retro-reflective highway enamel stays crisp and easily readable without distant HDR bloom flicker
            float closeFactor = smoothstep(240.0, 35.0, in.viewDist);
            float wrapNdl = clamp((dot(n, sunD) + 0.55) / 1.55, 0.0, 1.0) * mix(0.55, 1.0, shadow);
            float retroGlow = pow(max(0.0, dot(n, viewDir)), 1.6) * (0.10 + 0.18 * closeFactor);
            float spec = pow(max(0.0, dot(n, halfVec)), 42.0) * 0.14 * shadow * closeFactor;
            col = baseLin * (skyAmb * 1.15 + sunLight * wrapNdl * 0.76 + retroGlow) + sunLight * spec;
        } else {
            // Brushed galvanized steel post & anodized aluminum backing (attenuate thin-post subpixel spec at range)
            float postSpecFade = smoothstep(110.0, 20.0, in.viewDist);
            float ndl = max(0.0, dot(n, sunD)) * mix(0.38, 1.0, shadow);
            float ndv = clamp(dot(n, viewDir), 0.04, 1.0);
            float fres = 0.22 + 0.45 * pow(1.0 - ndv, 3.8);
            float3 envRefl = evalSpecularIBL(reflect(-viewDir, n), 0.28, sunD, isAlpine);
            float spec = pow(max(0.0, dot(n, halfVec)), 36.0) * 0.55 * shadow * postSpecFade;
            col = baseLin * (skyAmb * 0.85 + sunLight * ndl * 0.88) + envRefl * (baseLin * fres * mix(0.5, 1.0, shadow)) + sunLight * spec;
        }

        if (style == 3) {
            float signWeather = evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz);
            col = skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, signWeather);
        } else if (isAlpine) {
            col = alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
        } else {
            col = naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, style == 2);
        }
        SceneFragOut out;
        out.color = float4(col, 1.0);
        out.waterMask = 0.0;
        return out;
    }

    // MARK: - HDR Post-Process Pass (Soft Dual-Kawase Bloom + Fitted ACES Filmic Tonemapping + Dithered sRGB)

    struct PostOut {
        float4 clipPos [[position]];
        float2 uv;
    };

    struct TAAParams {
        float4x4 reprojMatrix;       // camera-relative static world reprojection
        float4x4 riderReprojMatrix;  // camera-relative articulated rider/bike reprojection
        float2 texelSize;
        float blendFactor;           // 0.14 normal, 1.0 on history reset
        float _pad;
    };

    struct BloomParams {
        float2 texelSize;
        float threshold;
        float knee;
    };

    struct TonemapParams {
        float exposure;
        float bloomStrength;
        float pad0;
        float pad1;
    };

    inline float3 sanitizeHDR(float3 c, float maxVal) {
        bool3 ok = isfinite(c) && (c >= float3(0.0)) && (c < float3(65504.0));
        return clamp(select(float3(0.0), c, ok), float3(0.0), float3(maxVal));
    }

    vertex PostOut postProcessVertex(uint vid [[vertex_id]]) {
        float2 pos[3] = {
            float2(-1.0, -1.0),
            float2( 3.0, -1.0),
            float2(-1.0,  3.0)
        };
        float2 uvs[3] = {
            float2(0.0, 1.0),
            float2(2.0, 1.0),
            float2(0.0, -1.0)
        };
        PostOut out;
        out.clipPos = float4(pos[vid], 0.0, 1.0);
        out.uv = uvs[vid];
        return out;
    }

    // MARK: - Screen-Space Ground-Truth Ambient Occlusion (GTAO) & Water SSR Passes

    struct SSLightingParams {
        float4x4 viewProjection;    // Camera-relative VP (camera at origin -> full float32 precision at 50km+!)
        float4x4 invViewProjection; // Camera-relative inverse VP
        float4 cameraPosAndTime;    // xyz = camera world pos (for world ripple phase), w = visualTime
        float4 texelAndFrame;       // xy = 1/fullW, 1/fullH, z = frameIndex, w = unused padding
        float4 projAndStyle;        // x = proj[0][0], y = proj[1][1], z = farZ, w = style (0/1/2)
    };

    inline float3 reconstructCamRelFromDepth(float2 uv, float depth, float4x4 invVPRel) {
        float2 ndc = float2(uv.x * 2.0 - 1.0, 1.0 - uv.y * 2.0);
        float4 rp = invVPRel * float4(ndc, depth, 1.0);
        return rp.xyz / max(rp.w, 1e-6);
    }

    // Half-resolution Horizon-Based Ground-Truth Ambient Occlusion (Jimenez GTAO, camera-relative float32 precision):
    // Grounds tree trunks, hillside shrubs, bridge parapets, boulders & wildlife feet with smooth thickness falloff!
    fragment float4 gtaoFragment(
        PostOut in [[stage_in]],
        depth2d<float> depthTex [[texture(0)]],
        constant SSLightingParams& p [[buffer(0)]]
    ) {
        constexpr sampler ptSamp(coord::normalized, filter::nearest, address::clamp_to_edge);
        float dC = depthTex.sample(ptSamp, in.uv);
        if (dC <= 1e-6) {
            return float4(1.0, 2000.0, 0.0, 1.0);
        }

        float3 P = reconstructCamRelFromDepth(in.uv, dC, p.invViewProjection);
        float viewDist = length(P);
        if (viewDist > 195.0) {
            return float4(1.0, viewDist, 0.0, 1.0);
        }
        float3 V = -P / max(viewDist, 1e-4);

        // Edge-preserving normal from closest-depth neighbor pairs in camera-relative coordinates
        float2 texel = p.texelAndFrame.xy;
        float dL = depthTex.sample(ptSamp, in.uv - float2(texel.x, 0.0));
        float dR = depthTex.sample(ptSamp, in.uv + float2(texel.x, 0.0));
        float dU = depthTex.sample(ptSamp, in.uv - float2(0.0, texel.y));
        float dD = depthTex.sample(ptSamp, in.uv + float2(0.0, texel.y));

        float3 dPdX = (abs(dL - dC) < abs(dR - dC) && dL > 1e-6)
            ? (P - reconstructCamRelFromDepth(in.uv - float2(texel.x, 0.0), dL, p.invViewProjection))
            : ((dR > 1e-6) ? (reconstructCamRelFromDepth(in.uv + float2(texel.x, 0.0), dR, p.invViewProjection) - P) : float3(1.0, 0.0, 0.0));
        float3 dPdY = (abs(dU - dC) < abs(dD - dC) && dU > 1e-6)
            ? (P - reconstructCamRelFromDepth(in.uv - float2(0.0, texel.y), dU, p.invViewProjection))
            : ((dD > 1e-6) ? (reconstructCamRelFromDepth(in.uv + float2(0.0, texel.y), dD, p.invViewProjection) - P) : float3(0.0, 1.0, 0.0));
        float3 rawN = cross(dPdX, dPdY);
        float nLen2 = dot(rawN, rawN);
        float3 N = (nLen2 > 1e-10) ? (rawN * rsqrt(nLen2)) : V;
        if (dot(N, V) < 0.0) { N = -N; }

        // Dual-scale world radius: tight contact grounding up close (~0.60m), broad gully crevices in midground (~2.3m)
        float worldRadius = clamp(0.60 + viewDist * 0.020, 0.60, 2.40);
        float maxRange = worldRadius * 1.35;
        float maxRange2 = maxRange * maxRange;
        float fullH = 1.0 / max(texel.y, 1e-6);
        float radiusPx = clamp(worldRadius * p.projAndStyle.y * 0.5 * fullH / max(viewDist, 0.8), 3.0, 38.0);

        // Golden-ratio rotated IGN jitter across 4 slice directions x 4 steps (smooth under bilateral blur + TAA!)
        float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
        float baseAngle = fract(ign + p.texelAndFrame.z * 0.61803399) * 3.14159265;
        float stepJitter = fract(ign * 7.31 + p.texelAndFrame.z * 0.38196601);

        const int SLICES = 4;
        const int STEPS  = 4;
        float occSum = 0.0;

        for (int s = 0; s < SLICES; s++) {
            float ang = baseAngle + (float(s) / float(SLICES)) * 3.14159265;
            float2 dirUV = float2(cos(ang), sin(ang)) * texel;
            float maxSinPos = 0.0;
            float maxSinNeg = 0.0;

            for (int k = 0; k < STEPS; k++) {
                float frac = (float(k) + 0.25 + 0.70 * stepJitter) / float(STEPS);
                float pxDist = max(1.5, frac * frac * radiusPx);
                float2 off = dirUV * pxDist;

                // Positive direction along slice
                float2 uvP = in.uv + off;
                if (all(uvP > float2(0.002)) && all(uvP < float2(0.998))) {
                    float dS = depthTex.sample(ptSamp, uvP);
                    if (dS > 1e-6) {
                        float3 S = reconstructCamRelFromDepth(uvP, dS, p.invViewProjection);
                        float3 diff = S - P;
                        float dist2 = dot(diff, diff);
                        if (dist2 > 1e-4 && dist2 < maxRange2) {
                            float invDist = rsqrt(dist2);
                            float dist = dist2 * invDist;
                            float falloff = smoothstep(maxRange, worldRadius * 0.28, dist);
                            float sinH = dot(diff * invDist, N) - 0.10;
                            maxSinPos = max(maxSinPos, clamp(sinH, 0.0, 1.0) * falloff);
                        }
                    }
                }

                // Negative direction along slice
                float2 uvN = in.uv - off;
                if (all(uvN > float2(0.002)) && all(uvN < float2(0.998))) {
                    float dS = depthTex.sample(ptSamp, uvN);
                    if (dS > 1e-6) {
                        float3 S = reconstructCamRelFromDepth(uvN, dS, p.invViewProjection);
                        float3 diff = S - P;
                        float dist2 = dot(diff, diff);
                        if (dist2 > 1e-4 && dist2 < maxRange2) {
                            float invDist = rsqrt(dist2);
                            float dist = dist2 * invDist;
                            float falloff = smoothstep(maxRange, worldRadius * 0.28, dist);
                            float sinH = dot(diff * invDist, N) - 0.10;
                            maxSinNeg = max(maxSinNeg, clamp(sinH, 0.0, 1.0) * falloff);
                        }
                    }
                }
            }
            occSum += 0.5 * (maxSinPos * maxSinPos + maxSinNeg * maxSinNeg);
        }

        float distFade = 1.0 - smoothstep(95.0, 185.0, viewDist);
        float ao = clamp(1.0 - (occSum / float(SLICES)) * 1.38 * distFade, 0.24, 1.0);
        return float4(ao, viewDist, 0.0, 1.0);
    }

    // Half-resolution 5x5 Depth-Aware Bilateral Filter (exact texture-dimension texel step handles odd widths!)
    fragment float4 gtaoBlurFragment(
        PostOut in [[stage_in]],
        texture2d<float> rawAO [[texture(0)]],
        constant SSLightingParams& p [[buffer(0)]]
    ) {
        constexpr sampler ptSamp(coord::normalized, filter::nearest, address::clamp_to_edge);
        float2 center = rawAO.sample(ptSamp, in.uv).rg;
        float centerDist = center.y;
        if (centerDist > 195.0) {
            return float4(1.0, centerDist, 0.0, 1.0);
        }

        float2 halfTexel = float2(1.0 / max(1.0, float(rawAO.get_width())), 1.0 / max(1.0, float(rawAO.get_height())));
        float depthSigma = max(0.35, centerDist * 0.045);
        float invDepthSigma = 1.0 / depthSigma;

        float aoSum = 0.0;
        float wSum = 0.0;
        for (int dy = -2; dy <= 2; dy++) {
            for (int dx = -2; dx <= 2; dx++) {
                float2 s = rawAO.sample(ptSamp, in.uv + float2(float(dx), float(dy)) * halfTexel).rg;
                float spatialW = exp(-float(dx * dx + dy * dy) * 0.22);
                float depthW = exp(-abs(s.y - centerDist) * invDepthSigma);
                float w = spatialW * depthW;
                aoSum += s.x * w;
                wSum += w;
            }
        }
        return float4(aoSum / max(wSum, 1e-4), centerDist, 0.0, 1.0);
    }

    // Full-Resolution Screen-Space Lighting Composite:
    // 1. Depth-aware bilateral upsampled multi-bounce GTAO grounding across terrain, trees, shrubs, bridges & wildlife
    // 2. Dedicated-mask camera-relative Screen-Space Reflections (SSR) on glacial tarns & mountain rivers!
    // 3. Preserves exact MSAA fractional rider coverage in HDR alpha so TAA reprojects rider edges cleanly!
    fragment float4 ssLightingCompositeFragment(
        PostOut in [[stage_in]],
        texture2d<float> hdrTex [[texture(0)]],
        depth2d<float> depthTex [[texture(1)]],
        texture2d<float> aoTex [[texture(2)]],
        texture2d<float> waterMaskTex [[texture(3)]],
        constant SSLightingParams& p [[buffer(0)]]
    ) {
        constexpr sampler ptSamp(coord::normalized, filter::nearest, address::clamp_to_edge);
        constexpr sampler linSamp(coord::normalized, filter::linear, address::clamp_to_edge);

        float4 hdrSample = hdrTex.sample(ptSamp, in.uv);
        float3 col = hdrSample.rgb;
        float riderAlpha = hdrSample.a; // Pure MSAA rider TAA coverage: 0.0 = rider, 1.0 = non-rider (preserved verbatim!)
        float dC = depthTex.sample(ptSamp, in.uv);

        // Sky pixels pass straight through untouched
        if (dC <= 1e-6) {
            return float4(col, riderAlpha);
        }

        // Dedicated R8Unorm water mask (0.0 = solid/rider/sky, 0.5 = river, 1.0 = calm tarn)
        float wmRaw = waterMaskTex.sample(ptSamp, in.uv).r;
        float nonRiderEdge = smoothstep(0.88, 0.98, riderAlpha);
        bool isSkyIslandsStyle = (int(round(p.projAndStyle.w)) == 3);
        float waterMask = isSkyIslandsStyle ? 0.0 : (smoothstep(0.08, 0.45, wmRaw) * nonRiderEdge);
        bool isRider = (riderAlpha < 0.90);

        float3 P = reconstructCamRelFromDepth(in.uv, dC, p.invViewProjection);
        float viewDist = length(P);

        // 1. Apply depth-aware bilateral upsampled GTAO on non-water geometry (eliminates silhouette dark halos!)
        if (waterMask < 0.85 && viewDist < 195.0) {
            float2 aoDim = float2(float(aoTex.get_width()), float(aoTex.get_height()));
            float2 aoInvDim = 1.0 / max(aoDim, float2(1.0));
            float2 aoCoord = in.uv * aoDim - 0.5;
            float2 aoBase = floor(aoCoord);
            float2 aoFrac = clamp(aoCoord - aoBase, float2(0.0), float2(1.0));
            float upSigma = max(0.28, viewDist * 0.045);
            float invUpSigma = 1.0 / upSigma;

            float aoUpSum = 0.0;
            float aoUpW = 0.0;
            for (int oy = 0; oy <= 1; oy++) {
                for (int ox = 0; ox <= 1; ox++) {
                    float2 tapUV = clamp((aoBase + float2(float(ox), float(oy)) + 0.5) * aoInvDim, aoInvDim * 0.5, 1.0 - aoInvDim * 0.5);
                    float2 tap = aoTex.sample(ptSamp, tapUV).rg;
                    float bilW = (ox == 0 ? (1.0 - aoFrac.x) : aoFrac.x) * (oy == 0 ? (1.0 - aoFrac.y) : aoFrac.y);
                    float dW = exp(-abs(tap.y - viewDist) * invUpSigma);
                    float w = bilW * dW;
                    aoUpSum += tap.x * w;
                    aoUpW += w;
                }
            }
            float ao = (aoUpW > 1e-4) ? clamp(aoUpSum / aoUpW, 0.24, 1.0) : clamp(aoTex.sample(ptSamp, in.uv).r, 0.24, 1.0);

            // Multi-bounce colored AO preserves natural saturation and avoids dirty grey shadows in sunlight
            float3 aCol = clamp(col * 0.45, float3(0.02), float3(0.85));
            float3 multiBounceAO = (ao + aCol * (1.0 - ao) * ao * 0.65);
            float aoStrength = isRider ? 0.40 : 0.76;
            float luma = dot(col, float3(0.2126, 0.7152, 0.0722));
            float sunProtect = 1.0 - smoothstep(0.45, 2.20, luma) * 0.32;
            float3 aoFactor = mix(float3(1.0), multiBounceAO, aoStrength * sunProtect * (1.0 - waterMask));
            col *= aoFactor;
        }

        // 2. Camera-Relative Screen-Space Water Reflections (SSR) on glacial tarns & mountain rivers!
        if (waterMask > 0.02) {
            float t = p.cameraPosAndTime.w;
            bool isCalmTarn = (wmRaw > 0.72);
            float3 V = -P / max(viewDist, 1e-4);

            // Subtle animated capillary water normal (style 2 uses multi-directional distance-damped ripples for broad smooth valley rivers;
            // styles 0 & 1 preserve their original ripple profile verbatim).
            float2 worldXZ = P.xz + fmod(p.cameraPosAndTime.xz, 512.0);
            const float kWrap = 0.0122718463; // 2*pi / 512
            float3 waterN;
            if (int(round(p.projAndStyle.w)) == 2) {
                float distDamp = 1.0 - smoothstep(26.0, 135.0, viewDist);
                float rippleAmp = (isCalmTarn ? 0.016 : 0.026) * (0.30 + 0.70 * distDamp);
                float r1 = sin(worldXZ.x * (138.0 * kWrap) + worldXZ.y * (106.0 * kWrap) + t * 1.4)
                         * cos(worldXZ.y * (171.0 * kWrap) - t * 1.1);
                float r2 = sin(worldXZ.x * (211.0 * kWrap) - worldXZ.y * (193.0 * kWrap) - t * 1.7);
                float r3 = cos(worldXZ.x * (89.0 * kWrap)  - worldXZ.y * (263.0 * kWrap) + t * 1.3);
                waterN = normalize(float3((r1 * 0.55 + r3 * 0.45) * rippleAmp, 1.0, (r2 * 0.58 - r1 * 0.42) * rippleAmp));
            } else {
                float rippleAmp = isCalmTarn ? 0.018 : 0.048;
                float r1 = sin(worldXZ.x * (138.0 * kWrap) + worldXZ.y * (106.0 * kWrap) + t * 1.4)
                         * cos(worldXZ.y * (171.0 * kWrap) - t * 1.1);
                float r2 = sin(worldXZ.x * (252.0 * kWrap) - worldXZ.y * (220.0 * kWrap) - t * 1.9);
                waterN = normalize(float3(r1 * rippleAmp, 1.0, r2 * rippleAmp));
            }

            float3 R = reflect(-V, waterN);
            R.y = max(R.y, 0.012);
            R = normalize(R);

            float ndv = clamp(dot(waterN, V), 0.02, 1.0);
            float fresnel = clamp(0.04 + 0.92 * pow(max(0.0, 1.0 - ndv), 4.2), 0.04, 0.95);

            // Camera-relative screen-space raymarch in exponential world-step intervals (24 steps + 4 binary refinements)
            float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
            float stepSize = clamp(0.35 + viewDist * 0.018, 0.35, 2.4);
            float rayDist = stepSize * (0.4 + 0.6 * ign);
            float prevDist = 0.0;

            bool hit = false;
            float2 hitUV = float2(0.0);
            bool hitSky = false;

            const int MAX_STEPS = 24;
            for (int i = 0; i < MAX_STEPS; i++) {
                float3 sampleRel = P + R * rayDist;
                float4 clip = p.viewProjection * float4(sampleRel, 1.0);
                if (clip.w <= 1e-4) { break; }
                float3 ndc = clip.xyz / clip.w;
                float2 sUV = float2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
                if (any(sUV < float2(0.0)) || any(sUV > float2(1.0))) { break; }

                float rayZ = ndc.z;
                float sceneZ = depthTex.sample(ptSamp, sUV);

                // In Reversed-Z, sceneZ > rayZ means scene geometry is closer to camera than the ray sample!
                if (sceneZ > rayZ && sceneZ > 1e-6) {
                    float3 sceneRel = reconstructCamRelFromDepth(sUV, sceneZ, p.invViewProjection);
                    float rayCamDist = length(sampleRel);
                    float sceneCamDist = length(sceneRel);
                    float thickness = max(1.4, stepSize * 2.6 + rayDist * 0.09);
                    if (sceneCamDist > viewDist * 0.85 && (rayCamDist - sceneCamDist) < thickness) {
                        float lo = prevDist;
                        float hi = rayDist;
                        float2 bestUV = sUV;
                        for (int b = 0; b < 4; b++) {
                            float mid = 0.5 * (lo + hi);
                            float4 mClip = p.viewProjection * float4(P + R * mid, 1.0);
                            if (mClip.w <= 1e-4) { break; }
                            float3 mNDC = mClip.xyz / mClip.w;
                            float2 mUV = float2(mNDC.x * 0.5 + 0.5, 0.5 - mNDC.y * 0.5);
                            if (all(mUV >= float2(0.0)) && all(mUV <= float2(1.0))) {
                                float mSceneZ = depthTex.sample(ptSamp, mUV);
                                if (mSceneZ > mNDC.z && mSceneZ > 1e-6) {
                                    hi = mid;
                                    bestUV = mUV;
                                } else {
                                    lo = mid;
                                }
                            } else {
                                break;
                            }
                        }
                        hit = true;
                        hitUV = bestUV;
                        break;
                    }
                } else if (i == MAX_STEPS - 1 && sceneZ <= 1e-6) {
                    hit = true;
                    hitSky = true;
                    hitUV = sUV;
                    break;
                }

                prevDist = rayDist;
                stepSize *= 1.18;
                rayDist += stepSize;
            }

            if (hit) {
                float edgeX = smoothstep(0.0, 0.08, hitUV.x) * smoothstep(1.0, 0.92, hitUV.x);
                float edgeY = smoothstep(0.0, 0.10, hitUV.y) * smoothstep(1.0, 0.92, hitUV.y);
                float edgeFade = edgeX * edgeY;
                // Avoid reflecting the rider silhouette onto the water
                float hitTag = hdrTex.sample(ptSamp, hitUV).a;
                float nonRiderMask = smoothstep(0.85, 0.96, hitTag);

                // Suppress SSR on bright aerated whitewater foam while keeping calm pools & glacial tarns mirror-crisp!
                float waterLuma = dot(col, float3(0.2126, 0.7152, 0.0722));
                float foamSuppress = 1.0 - smoothstep(0.62, 1.25, waterLuma);

                float3 reflCol;
                if (isCalmTarn || hitSky) {
                    reflCol = sanitizeHDR(hdrTex.sample(linSamp, hitUV).rgb, 12.0);
                } else {
                    float2 bOff = p.texelAndFrame.xy * 2.2;
                    reflCol = (
                        sanitizeHDR(hdrTex.sample(linSamp, hitUV).rgb, 12.0) * 2.0 +
                        sanitizeHDR(hdrTex.sample(linSamp, hitUV + float2( bOff.x, 0.0)).rgb, 12.0) +
                        sanitizeHDR(hdrTex.sample(linSamp, hitUV + float2(-bOff.x, 0.0)).rgb, 12.0) +
                        sanitizeHDR(hdrTex.sample(linSamp, hitUV + float2(0.0,  bOff.y)).rgb, 12.0) +
                        sanitizeHDR(hdrTex.sample(linSamp, hitUV + float2(0.0, -bOff.y)).rgb, 12.0)
                    ) * (1.0 / 6.0);
                }

                float maxMix = isCalmTarn ? 0.76 : 0.48;
                float ssrWeight = clamp(fresnel * maxMix, 0.0, maxMix) * edgeFade * nonRiderMask * foamSuppress * waterMask;
                col = mix(col, reflCol, ssrWeight);
            }
        }

        return float4(col, riderAlpha);
    }

    // MARK: - Depth-Reprojected Temporal Anti-Aliasing (TAA) Helpers & Resolve Pass

    inline float3 karisToTone(float3 c) {
        float lum = dot(c, float3(0.2126, 0.7152, 0.0722));
        return c / (1.0 + max(lum, 0.0));
    }

    inline float3 karisFromTone(float3 c) {
        float lum = min(dot(c, float3(0.2126, 0.7152, 0.0722)), 0.96);
        return c / max(1.0 - lum, 0.04);
    }

    inline float3 rgbToYCoCg(float3 c) {
        return float3(
             0.25 * c.r + 0.50 * c.g + 0.25 * c.b,
             0.50 * c.r - 0.50 * c.b,
            -0.25 * c.r + 0.50 * c.g - 0.25 * c.b
        );
    }

    inline float3 yCoCgToRGB(float3 c) {
        float tmp = c.x - c.z;
        return float3(tmp + c.y, c.x + c.z, tmp - c.y);
    }

    inline float3 clipToAABB(float3 aabbMin, float3 aabbMax, float3 history) {
        float3 pClip = 0.5 * (aabbMax + aabbMin);
        float3 eClip = 0.5 * (aabbMax - aabbMin) + float3(1e-5);
        float3 vClip = history - pClip;
        float3 aUnit = abs(vClip / eClip);
        float maUnit = max(aUnit.x, max(aUnit.y, aUnit.z));
        if (maUnit > 1.0) {
            return pClip + vClip / maUnit;
        }
        return history;
    }

    // 5-tap Jimenez/Karis Catmull-Rom bicubic history lookup (preserves crisp text & foliage without bilinear blur)
    float3 sampleCatmullRom5(texture2d<float> tex, sampler linSamp, float2 uv, float2 texSize, float2 invTexSize) {
        float2 samplePos = uv * texSize;
        float2 texPos1 = floor(samplePos - 0.5) + 0.5;
        float2 f = samplePos - texPos1;

        float2 w0 = f * (-0.5 + f * (1.0 - 0.5 * f));
        float2 w1 = 1.0 + f * f * (-2.5 + 1.5 * f);
        float2 w2 = f * (0.5 + f * (2.0 - 1.5 * f));
        float2 w3 = f * f * (-0.5 + 0.5 * f);

        float2 w12 = w1 + w2;
        float2 offset12 = w2 / max(w12, float2(1e-5));

        float2 texPos0  = (texPos1 - 1.0) * invTexSize;
        float2 texPos3  = (texPos1 + 2.0) * invTexSize;
        float2 texPos12 = (texPos1 + offset12) * invTexSize;

        float wTop    = w12.x * w0.y;
        float wLeft   = w0.x  * w12.y;
        float wCenter = w12.x * w12.y;
        float wRight  = w3.x  * w12.y;
        float wBot    = w12.x * w3.y;

        float3 result = float3(0.0);
        result += sanitizeHDR(tex.sample(linSamp, float2(texPos12.x, texPos0.y)).rgb,  32.0) * wTop;
        result += sanitizeHDR(tex.sample(linSamp, float2(texPos0.x,  texPos12.y)).rgb, 32.0) * wLeft;
        result += sanitizeHDR(tex.sample(linSamp, float2(texPos12.x, texPos12.y)).rgb, 32.0) * wCenter;
        result += sanitizeHDR(tex.sample(linSamp, float2(texPos3.x,  texPos12.y)).rgb, 32.0) * wRight;
        result += sanitizeHDR(tex.sample(linSamp, float2(texPos12.x, texPos3.y)).rgb,  32.0) * wBot;
        float wSum = wTop + wLeft + wCenter + wRight + wBot;
        return max(result / max(wSum, 1e-4), float3(0.0));
    }

    fragment float4 taaResolveFragment(
        PostOut in [[stage_in]],
        texture2d<float> currHDR [[texture(0)]],
        texture2d<float> historyHDR [[texture(1)]],
        depth2d<float> depthTex [[texture(2)]],
        constant TAAParams& p [[buffer(0)]]
    ) {
        constexpr sampler pointSamp(coord::normalized, filter::nearest, address::clamp_to_edge);
        constexpr sampler linSamp(coord::normalized, filter::linear, address::clamp_to_edge);

        float3 currRaw = sanitizeHDR(currHDR.sample(pointSamp, in.uv).rgb, 32.0);
        if (p.blendFactor >= 0.999) {
            return float4(currRaw, 1.0);
        }

        // 1. Closest-depth dilation in Reversed-Z (max depth = closest surface in 5-tap 3x3 X-pattern: center + diagonals)
        //    so thin foreground silhouettes (signposts, poles, branches, bike spokes) use foreground reprojection velocity.
        float bestDepth = depthTex.sample(pointSamp, in.uv);
        float2 bestOffset = float2(0.0);
        const float2 depthOffsets[4] = {
            float2(-1.0, -1.0), float2(1.0, -1.0),
            float2(-1.0,  1.0), float2(1.0,  1.0)
        };
        for (int i = 0; i < 4; i++) {
            float d = depthTex.sample(pointSamp, in.uv + depthOffsets[i] * p.texelSize);
            if (d > bestDepth) {
                bestDepth = d;
                bestOffset = depthOffsets[i];
            }
        }

        float2 dilUV = in.uv + bestOffset * p.texelSize;
        float dilMask = currHDR.sample(pointSamp, dilUV).a;
        bool isRiderPixel = (dilMask < 0.90);
        float4x4 activeReproj = isRiderPixel ? p.riderReprojMatrix : p.reprojMatrix;

        float2 dilNDC = float2(dilUV.x * 2.0 - 1.0, 1.0 - dilUV.y * 2.0);
        float4 prevClip = activeReproj * float4(dilNDC, bestDepth, 1.0);
        if (prevClip.w <= 1e-5) {
            return float4(currRaw, 1.0);
        }
        float2 prevDilNDC = prevClip.xy / prevClip.w;
        float2 prevDilUV = float2(prevDilNDC.x * 0.5 + 0.5, 0.5 - prevDilNDC.y * 0.5);
        float2 velocity = prevDilUV - dilUV;
        float2 prevUV = in.uv + velocity;
        if (any(prevUV < float2(0.0)) || any(prevUV > float2(1.0))) {
            return float4(currRaw, 1.0);
        }

        // 2. Sharp 5-tap Catmull-Rom history sample
        float2 texSize = float2(float(historyHDR.get_width()), float(historyHDR.get_height()));
        float3 histRaw = sampleCatmullRom5(historyHDR, linSamp, prevUV, texSize, p.texelSize);

        // 3. 3x3 YCoCg variance AABB in Karis-tonemapped HDR space (rejects ghosting & suppresses HDR fireflies)
        float3 currYCoCg = rgbToYCoCg(karisToTone(currRaw));
        float3 m1 = float3(0.0);
        float3 m2 = float3(0.0);
        float3 minC = float3(1e6);
        float3 maxC = float3(-1e6);
        for (int dy = -1; dy <= 1; dy++) {
            for (int dx = -1; dx <= 1; dx++) {
                float2 off = float2(float(dx), float(dy)) * p.texelSize;
                float3 s = sanitizeHDR(currHDR.sample(pointSamp, in.uv + off).rgb, 32.0);
                float3 ycc = rgbToYCoCg(karisToTone(s));
                m1 += ycc;
                m2 += ycc * ycc;
                minC = min(minC, ycc);
                maxC = max(maxC, ycc);
            }
        }
        float3 mean = m1 * (1.0 / 9.0);
        float3 sigma = sqrt(max(m2 * (1.0 / 9.0) - mean * mean, float3(0.0)));
        float3 aabbMin = min(currYCoCg, max(minC, mean - sigma * 1.35));
        float3 aabbMax = max(currYCoCg, min(maxC, mean + sigma * 1.35));

        float3 histYCoCg = clipToAABB(aabbMin, aabbMax, rgbToYCoCg(karisToTone(histRaw)));

        // 4. Velocity-adaptive blend: strong 8-frame accumulation on steady mid/far scenery (poles, signs, foliage),
        //    faster response on high-velocity foreground motion (near asphalt & rider) for zero smear.
        float pixelVel = length(velocity / max(p.texelSize, float2(1e-6)));
        float alpha = mix(p.blendFactor, min(0.38, p.blendFactor * 2.6), smoothstep(0.5, 18.0, pixelVel));
        float3 blendedYCoCg = mix(histYCoCg, currYCoCg, alpha);
        float3 blendedRGB = max(yCoCgToRGB(blendedYCoCg), float3(0.0));
        return float4(sanitizeHDR(karisFromTone(blendedRGB), 32.0), 1.0);
    }

    // Soft-knee HDR highlight extractor with NaN/Inf scrubbing & firefly clamp (prevents bloom blobs!)
    fragment float4 bloomPrefilterFragment(
        PostOut in [[stage_in]],
        texture2d<float> hdrTex [[texture(0)]],
        constant BloomParams& p [[buffer(0)]]
    ) {
        constexpr sampler linSamp(coord::normalized, filter::linear, address::clamp_to_edge);
        float2 d = p.texelSize * 0.5;
        // 4-tap box prefilter suppresses single-pixel specular aliasing & scrubs non-finite texels before thresholding
        float3 c0 = sanitizeHDR(hdrTex.sample(linSamp, in.uv + float2(-d.x, -d.y)).rgb, 16.0);
        float3 c1 = sanitizeHDR(hdrTex.sample(linSamp, in.uv + float2( d.x, -d.y)).rgb, 16.0);
        float3 c2 = sanitizeHDR(hdrTex.sample(linSamp, in.uv + float2(-d.x,  d.y)).rgb, 16.0);
        float3 c3 = sanitizeHDR(hdrTex.sample(linSamp, in.uv + float2( d.x,  d.y)).rgb, 16.0);
        // Karis-weighted average prevents single bright sub-pixel glints from pulsing bloom
        float w0 = 1.0 / (1.0 + max(c0.r, max(c0.g, c0.b)));
        float w1 = 1.0 / (1.0 + max(c1.r, max(c1.g, c1.b)));
        float w2 = 1.0 / (1.0 + max(c2.r, max(c2.g, c2.b)));
        float w3 = 1.0 / (1.0 + max(c3.r, max(c3.g, c3.b)));
        float3 col = (c0 * w0 + c1 * w1 + c2 * w2 + c3 * w3) / max(w0 + w1 + w2 + w3, 1e-4);

        float br = max(col.r, max(col.g, col.b));
        float soft = clamp(br - p.threshold + p.knee, 0.0, 2.0 * p.knee);
        soft = (soft * soft) / max(4.0 * p.knee, 1e-4);
        float contrib = max(soft, br - p.threshold) / max(br, 1e-4);
        return float4(col * max(0.0, contrib), 1.0);
    }

    // 5-tap Dual-Kawase bilinear downsample
    fragment float4 bloomDownsampleFragment(
        PostOut in [[stage_in]],
        texture2d<float> srcTex [[texture(0)]],
        constant BloomParams& p [[buffer(0)]]
    ) {
        constexpr sampler linSamp(coord::normalized, filter::linear, address::clamp_to_edge);
        float2 d = p.texelSize;
        float3 sum = srcTex.sample(linSamp, in.uv).rgb * 4.0;
        sum += srcTex.sample(linSamp, in.uv + float2(-d.x, -d.y)).rgb;
        sum += srcTex.sample(linSamp, in.uv + float2( d.x, -d.y)).rgb;
        sum += srcTex.sample(linSamp, in.uv + float2(-d.x,  d.y)).rgb;
        sum += srcTex.sample(linSamp, in.uv + float2( d.x,  d.y)).rgb;
        return float4(sum * 0.125, 1.0);
    }

    // 9-tap tent upsample (blended additively onto next finer bloom mip for silky atmospheric glow)
    fragment float4 bloomUpsampleFragment(
        PostOut in [[stage_in]],
        texture2d<float> srcTex [[texture(0)]],
        constant BloomParams& p [[buffer(0)]]
    ) {
        constexpr sampler linSamp(coord::normalized, filter::linear, address::clamp_to_edge);
        float2 d = p.texelSize * 1.15;
        float3 sum = srcTex.sample(linSamp, in.uv).rgb * 4.0;
        sum += srcTex.sample(linSamp, in.uv + float2(-d.x,  0.0)).rgb * 2.0;
        sum += srcTex.sample(linSamp, in.uv + float2( d.x,  0.0)).rgb * 2.0;
        sum += srcTex.sample(linSamp, in.uv + float2( 0.0, -d.y)).rgb * 2.0;
        sum += srcTex.sample(linSamp, in.uv + float2( 0.0,  d.y)).rgb * 2.0;
        sum += srcTex.sample(linSamp, in.uv + float2(-d.x, -d.y)).rgb;
        sum += srcTex.sample(linSamp, in.uv + float2( d.x, -d.y)).rgb;
        sum += srcTex.sample(linSamp, in.uv + float2(-d.x,  d.y)).rgb;
        sum += srcTex.sample(linSamp, in.uv + float2( d.x,  d.y)).rgb;
        return float4(sum * (1.0 / 16.0), 1.0);
    }

    // Stephen Hill fitted ACES Filmic RRT + ODT curve (preserves deep alpine sky blues & sunlit highlight rolloff!)
    float3 acesFilmicFitted(float3 color) {
        // sRGB/Rec.709 linear -> AP1 (column-major matrices)
        const float3x3 ACESInputMat = float3x3(
            float3(0.59719, 0.07600, 0.02840),
            float3(0.35458, 0.90834, 0.13383),
            float3(0.04823, 0.01566, 0.83777)
        );
        const float3x3 ACESOutputMat = float3x3(
            float3( 1.60475, -0.10208, -0.00327),
            float3(-0.53108,  1.10813, -0.07276),
            float3(-0.07367, -0.00605,  1.07602)
        );
        float3 v = ACESInputMat * max(color, float3(0.0));
        float3 a = v * (v + 0.0245786) - 0.000090537;
        float3 b = v * (0.983729 * v + 0.4329510) + 0.238081;
        return clamp(ACESOutputMat * (a / b), 0.0, 1.0);
    }

    fragment float4 tonemapFragment(
        PostOut in [[stage_in]],
        texture2d<float> hdrTex [[texture(0)]],
        texture2d<float> bloomTex [[texture(1)]],
        constant TonemapParams& tp [[buffer(0)]]
    ) {
        constexpr sampler linSamp(coord::normalized, filter::linear, address::clamp_to_edge);
        float3 hdr = sanitizeHDR(hdrTex.sample(linSamp, in.uv).rgb, 65000.0);
        float3 bloom = sanitizeHDR(bloomTex.sample(linSamp, in.uv).rgb, 65000.0);

        // Combine HDR scene + delicate physical bloom glow, apply exposure, and filmic ACES tonemap
        float3 col = (hdr + bloom * tp.bloomStrength) * tp.exposure;
        col = acesFilmicFitted(col);

        // Encode linear -> display sRGB + subtle interleaved-gradient-noise dither to eliminate 8-bit sky banding!
        float3 srgb = linearToSrgb(col);
        float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
        srgb = clamp(srgb + (ign - 0.5) * (1.0 / 255.0), 0.0, 1.0);
        return float4(srgb, 1.0);
    }

    // MARK: - USDZ / glTF 2.0 External PBR Asset Pass (Cook-Torrance GGX + Tangent Normal Maps + IBL + 3-Cascade CSM)

    struct PBRAssetVertexIn {
        float3 position [[attribute(0)]];
        float3 normal   [[attribute(1)]];
        float4 tangent  [[attribute(2)]];
        float4 color    [[attribute(3)]];
        float2 uv       [[attribute(4)]];
    };

    struct PBRMaterialUniforms {
        float4 baseColorFactor;   // linear RGBA
        float4 emissiveAndAlpha;  // rgb = linear emissive, w = alphaCutoff (< 0 means opaque)
        float4 pbrParams;         // x = metallic, y = roughness, z = normalScale, w = occlusionStrength
        float4 flags;             // x = hasNormalMap, y = hasMetallicRoughnessMap, z = doubleSided, w = hueVariation
    };

    struct PBRAssetOut {
        float4 clipPos [[position]];
        float3 worldPos;
        float3 worldNormal;
        float3 worldTangent;
        float tangentSign;
        float4 color;
        float2 uv;
        float viewDist;
        float hueShift;
        float distFade;
    };

    struct ShadowPBRAssetOut {
        float4 clipPos [[position]];
        float2 uv;
        float colorAlpha;
    };

    inline void evalPBRWildlifeRigidPose(
        WildlifeInstance inst,
        int pbrAnimKind,
        float t,
        thread float3& outCenter,
        thread float& outYaw,
        thread float& outRoll,
        thread float& outPitch
    ) {
        const float TWO_PI = 6.283185307;
        float baseYaw = inst.motionParams.x;
        float orbitOrWalk = inst.motionParams.y;
        float phase = inst.motionParams.z;
        float speed = inst.behaviorParams.z;

        outCenter = inst.positionAndScale.xyz;
        outYaw = baseYaw;
        outRoll = 0.0;
        outPitch = 0.0;

        if (pbrAnimKind == 1) {
            // Dynamic CPU-simulated flocking corvid (crow / jay): live position, pitch & bankRoll already computed on CPU!
            outPitch = orbitOrWalk;
            outRoll = speed;
        } else if (pbrAnimKind == 3 || pbrAnimKind == 4) {
            // Dynamic CPU-simulated terrain-walking/running ground animal (Brachiosaurus, Triceratops, Stag, Bear, Ibex, Grouse):
            // live grounded 3D position, heading & terrain slope pitch already computed on CPU!
            outPitch = orbitOrWalk;
            float gaitBlend = clamp(inst.behaviorParams.w, 0.0, 1.0);
            float runBlend  = clamp(inst.poseParams.z, 0.0, 1.0);
            if (gaitBlend > 0.01) {
                outCenter.y += abs(sin(phase)) * (0.035 + 0.085 * runBlend) * gaitBlend;
                outPitch += sin(phase) * 0.07 * runBlend;
            }
        } else if (pbrAnimKind == 2) {
            // Small songbird (bluebird / wren): perched hops + periodic undulating flit-arcs (never walks ovals in mid-air!)
            float flitAmp = max(0.0, orbitOrWalk);
            float cycleT = fract(t * (0.14 * max(0.3, speed)) + phase * 0.159155);
            float flitU = clamp((cycleT - 0.62) / 0.38, 0.0, 1.0);
            float inFlight = (flitAmp > 0.3) ? (smoothstep(0.0, 0.07, flitU) * (1.0 - smoothstep(0.93, 1.0, flitU))) : 0.0;
            if (inFlight > 0.001) {
                float ang = flitU * TWO_PI;
                float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
                float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
                outCenter.xz += fwdBase * ((1.0 - cos(ang)) * 0.50 * flitAmp) + rightBase * (sin(ang) * 0.42 * flitAmp);
                outCenter.y += sin(flitU * 3.14159265) * (0.95 + 0.24 * flitAmp) + sin(flitU * 18.84955) * 0.12 * inFlight;
                float2 velXZ = fwdBase * (sin(ang) * 0.50 * flitAmp) + rightBase * (cos(ang) * 0.42 * flitAmp);
                float horizSpd = length(velXZ);
                if (horizSpd > 0.05) {
                    outYaw = atan2(velXZ.x, -velXZ.y);
                }
                float dy = cos(flitU * 3.14159265) * (0.48 + 0.12 * flitAmp);
                outPitch = clamp(atan2(dy, max(0.4, horizSpd)), -0.45, 0.50) * inFlight;
                outRoll = -0.26 * inFlight;
            } else {
                outCenter.y += pow(max(0.0, sin(fmod(t * 2.1 * max(0.3, speed) + phase, TWO_PI))), 10.0) * 0.042;
            }
        } else if (pbrAnimKind == 5) {
            // Shore & wading birds (Heron / Ibis): stationary stalking/probing at verified shallow water edge
        } else if (pbrAnimKind == 6) {
            // Water swimmers & bank-resting wildlife (Goose / Otter / Beaver / Muskrat)
            bool inWater = (inst.poseParams.y > 0.5);
            if (inWater) {
                int sKind = int(round(inst.poseParams.x));
                float spd = max(0.45, speed);
                if (orbitOrWalk > 0.15) {
                    float a = orbitOrWalk;
                    float b = max(0.35, (inst.poseParams.w > 0.10) ? inst.poseParams.w : (a * 0.42));
                    float swimSpd = ((sKind == 1) ? 1.30 : ((sKind == 0) ? 0.50 : ((sKind == 2) ? 0.60 : 0.56))) * spd;
                    float perim = max(2.0, 3.14159265 * (a + b));
                    float ang = fmod(t * (swimSpd * TWO_PI / perim) + phase, TWO_PI);
                    float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
                    float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
                    float fwdOff = cos(ang) * a;
                    outCenter.xz += fwdBase * fwdOff + rightBase * (sin(ang) * b);
                    outCenter.y -= fwdOff * inst.behaviorParams.w;
                    float dfwd = -sin(ang) * a;
                    float2 velXZ = fwdBase * dfwd + rightBase * (cos(ang) * b);
                    float horizLen = max(0.05, length(velXZ));
                    outYaw = atan2(velXZ.x, -velXZ.y);
                    outPitch = clamp(atan2(-dfwd * inst.behaviorParams.w, horizLen), -0.22, 0.22);
                }
                outCenter.y += sin(fmod(t * 2.3 * spd + phase, TWO_PI)) * ((sKind == 0) ? 0.015 : 0.011);
            }
        } else if (orbitOrWalk > 12.0) {
            // Soaring thermal flyer (eagle / pterodactyl / vulture)
            float ang = fmod(t * 0.34 * speed + phase, TWO_PI);
            outCenter.x += cos(ang) * orbitOrWalk;
            outCenter.z += sin(ang) * orbitOrWalk;
            outCenter.y += sin(fmod(ang * 2.0 + phase, TWO_PI)) * 1.4;
            outYaw = atan2(-sin(ang), -cos(ang));
            outRoll = 0.24;
        } else if (orbitOrWalk > 0.15) {
            // Walking animal strolling along its smooth contour oval
            float L = orbitOrWalk;
            float W = orbitOrWalk * 0.28;
            float walkSpeed = 1.05 * speed;
            float loopOmega = walkSpeed / max(1.2, L);
            float ang = fmod(t * loopOmega + phase, TWO_PI);
            float2 fwdBase = float2(sin(baseYaw), -cos(baseYaw));
            float2 rightBase = float2(cos(baseYaw), sin(baseYaw));
            outCenter.xz += fwdBase * (cos(ang) * L) + rightBase * (sin(ang) * W);
            float2 velXZ = fwdBase * (-sin(ang) * L) + rightBase * (cos(ang) * W);
            outYaw = atan2(velXZ.x, -velXZ.y);
            outCenter.y += abs(sin(fmod(t * 2.6 * speed + phase, TWO_PI))) * 0.035;
        }
    }

    vertex PBRAssetOut pbrStaticVertex(PBRAssetVertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
        PBRAssetOut out;
        float4 wp = u.modelMatrix * float4(in.position, 1.0);
        float3x3 m3 = float3x3(u.modelMatrix[0].xyz, u.modelMatrix[1].xyz, u.modelMatrix[2].xyz);
        out.worldPos = wp.xyz;
        out.worldNormal = normalize(m3 * in.normal);
        out.worldTangent = normalize(m3 * in.tangent.xyz);
        out.tangentSign = in.tangent.w;
        out.clipPos = u.viewProjection * wp;
        out.color = in.color;
        out.uv = in.uv;
        out.viewDist = length(wp.xyz - u.cameraPos.xyz);
        out.hueShift = 0.0;
        out.distFade = 1.0;
        return out;
    }

    vertex ShadowPBRAssetOut shadowPBRStaticVertex(PBRAssetVertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
        ShadowPBRAssetOut out;
        float4 wp = u.modelMatrix * float4(in.position, 1.0);
        out.clipPos = u.lightViewProjection * wp;
        out.uv = in.uv;
        out.colorAlpha = in.color.a;
        return out;
    }

    vertex PBRAssetOut pbrNatureVertex(
        PBRAssetVertexIn in [[stage_in]],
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
        float3 rotPos = float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c);
        float3 worldPos = instPos + rotPos + u.modelMatrix[3].xyz;

        // Subtle wind breeze sway proportional to height above root (uses canonical instPos for seamless wrap!)
        float t = u.cameraPos.w;
        float swayH = clamp(in.position.y * 0.08, 0.0, 1.0);
        float breeze = sin(t * 1.15 + instPos.x * 0.09 + instPos.z * 0.07 + phase) * 0.07 * scale * swayH * swayH;
        worldPos.x += breeze;
        worldPos.z += breeze * 0.55;

        float3 rn = float3(in.normal.x * c - in.normal.z * s, in.normal.y, in.normal.x * s + in.normal.z * c);
        float3 rt = float3(in.tangent.x * c - in.tangent.z * s, in.tangent.y, in.tangent.x * s + in.tangent.z * c);

        float vDist = length(worldPos - u.cameraPos.xyz);
        bool isSkyPBR = (int(round(u.forwardDir.w)) == 3);
        float skyFadeStart = (u.wildlifeGaitParams.x > 1.0) ? u.wildlifeGaitParams.x : 1800.0;
        float skyFadeEnd   = (u.wildlifeGaitParams.y > skyFadeStart) ? u.wildlifeGaitParams.y : 2150.0;
        float distFade = isSkyPBR
            ? (1.0 - smoothstep(skyFadeStart, skyFadeEnd, vDist))
            : (1.0 - smoothstep(540.0, 680.0, vDist));

        PBRAssetOut out;
        out.clipPos = u.viewProjection * float4(worldPos, 1.0);
        out.worldPos = worldPos;
        out.worldNormal = normalize(rn);
        out.worldTangent = normalize(rt);
        out.tangentSign = in.tangent.w;
        out.color = in.color;
        out.uv = in.uv;
        out.viewDist = vDist;
        out.hueShift = hueShift;
        out.distFade = distFade;
        return out;
    }

    vertex ShadowPBRAssetOut shadowPBRNatureVertex(
        PBRAssetVertexIn in [[stage_in]],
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
        float3 worldPos = instPos + float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c) + u.modelMatrix[3].xyz;

        float t = u.cameraPos.w;
        float swayH = clamp(in.position.y * 0.08, 0.0, 1.0);
        float breeze = sin(t * 1.15 + instPos.x * 0.09 + instPos.z * 0.07 + phase) * 0.07 * scale * swayH * swayH;
        worldPos.x += breeze;
        worldPos.z += breeze * 0.55;

        ShadowPBRAssetOut out;
        out.clipPos = u.lightViewProjection * float4(worldPos, 1.0);
        out.uv = in.uv;
        out.colorAlpha = in.color.a;
        return out;
    }

    vertex PBRAssetOut pbrWildlifeVertex(
        PBRAssetVertexIn in [[stage_in]],
        constant RideUniforms& u [[buffer(1)]],
        const device WildlifeInstance* instances [[buffer(2)]],
        uint iid [[instance_id]]
    ) {
        WildlifeInstance inst = instances[iid];
        PBRAssetOut out;
        float density = u.wildlifeParams.x;
        bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
        int pbrAnimKind = int(round(u.wildlifeParams.z));
        bool isPrehistoricGated = (pbrAnimKind != 1) && (pbrAnimKind != 3) && (pbrAnimKind != 4) && (pbrAnimKind != 5) && (pbrAnimKind != 6) && (inst.behaviorParams.w > 0.5 && !allowPrehistoric);
        if (inst.behaviorParams.x > density || isPrehistoricGated) {
            out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
            out.worldPos = float3(0);
            out.worldNormal = float3(0, 1, 0);
            out.worldTangent = float3(1, 0, 0);
            out.tangentSign = 1.0;
            out.color = float4(1);
            out.uv = float2(0);
            out.viewDist = 1e6;
            out.hueShift = 0.0;
            out.distFade = 0.0;
            return out;
        }

        float3 center;
        float yaw;
        float roll;
        float pitch;
        evalPBRWildlifeRigidPose(inst, pbrAnimKind, u.cameraPos.w, center, yaw, roll, pitch);
        float scale = inst.positionAndScale.w;

        float cr = cos(roll), sr = sin(roll);
        float3 p = in.position * scale;
        p = float3(p.x * cr - p.y * sr, p.x * sr + p.y * cr, p.z);
        float3 nL = float3(in.normal.x * cr - in.normal.y * sr, in.normal.x * sr + in.normal.y * cr, in.normal.z);
        float3 tL = float3(in.tangent.x * cr - in.tangent.y * sr, in.tangent.x * sr + in.tangent.y * cr, in.tangent.z);

        if (abs(pitch) > 1e-4) {
            float cp = cos(pitch), sp = sin(pitch);
            p  = float3(p.x,  p.y  * cp - p.z  * sp, p.y  * sp + p.z  * cp);
            nL = float3(nL.x, nL.y * cp - nL.z * sp, nL.y * sp + nL.z * cp);
            tL = float3(tL.x, tL.y * cp - tL.z * sp, tL.y * sp + tL.z * cp);
        }

        float cy = cos(yaw), sy = sin(yaw);
        float3 worldPos = center + float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy) + u.modelMatrix[3].xyz;
        float3 wn = float3(nL.x * cy - nL.z * sy, nL.y, nL.x * sy + nL.z * cy);
        float3 wt = float3(tL.x * cy - tL.z * sy, tL.y, tL.x * sy + tL.z * cy);

        float vDist = length(worldPos - u.cameraPos.xyz);
        bool isSkyPBRW = (int(round(u.forwardDir.w)) == 3);
        float distFade = isSkyPBRW
            ? (1.0 - smoothstep(720.0, 960.0, vDist))
            : (1.0 - smoothstep(460.0, 620.0, vDist));

        out.clipPos = u.viewProjection * float4(worldPos, 1.0);
        out.worldPos = worldPos;
        out.worldNormal = normalize(wn);
        out.worldTangent = normalize(wt);
        out.tangentSign = in.tangent.w;
        out.color = in.color;
        out.uv = in.uv;
        out.viewDist = vDist;
        out.hueShift = inst.behaviorParams.y;
        out.distFade = distFade;
        return out;
    }

    vertex ShadowPBRAssetOut shadowPBRWildlifeVertex(
        PBRAssetVertexIn in [[stage_in]],
        constant RideUniforms& u [[buffer(1)]],
        const device WildlifeInstance* instances [[buffer(2)]],
        uint iid [[instance_id]]
    ) {
        WildlifeInstance inst = instances[iid];
        ShadowPBRAssetOut out;
        float density = u.wildlifeParams.x;
        bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
        int pbrAnimKind = int(round(u.wildlifeParams.z));
        bool isPrehistoricGated = (pbrAnimKind != 1) && (pbrAnimKind != 3) && (pbrAnimKind != 4) && (pbrAnimKind != 5) && (pbrAnimKind != 6) && (inst.behaviorParams.w > 0.5 && !allowPrehistoric);
        if (inst.behaviorParams.x > density || isPrehistoricGated) {
            out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
            out.uv = float2(0);
            out.colorAlpha = 1.0;
            return out;
        }
        float3 center;
        float yaw;
        float roll;
        float pitch;
        evalPBRWildlifeRigidPose(inst, pbrAnimKind, u.cameraPos.w, center, yaw, roll, pitch);
        float scale = inst.positionAndScale.w;
        float cr = cos(roll), sr = sin(roll);
        float3 p = in.position * scale;
        p = float3(p.x * cr - p.y * sr, p.x * sr + p.y * cr, p.z);
        if (abs(pitch) > 1e-4) {
            float cp = cos(pitch), sp = sin(pitch);
            p = float3(p.x, p.y * cp - p.z * sp, p.y * sp + p.z * cp);
        }
        float cy = cos(yaw), sy = sin(yaw);
        float3 worldPos = center + float3(p.x * cy - p.z * sy, p.y, p.x * sy + p.z * cy) + u.modelMatrix[3].xyz;
        out.clipPos = u.lightViewProjection * float4(worldPos, 1.0);
        out.uv = in.uv;
        out.colorAlpha = in.color.a;
        return out;
    }

    fragment void shadowPBRAssetMaskFragment(
        ShadowPBRAssetOut in [[stage_in]],
        constant PBRMaterialUniforms& mat [[buffer(1)]],
        texture2d<float> baseColorTex [[texture(1)]]
    ) {
        constexpr sampler maskSamp(coord::normalized, filter::linear, mip_filter::linear, address::repeat);
        float alpha = baseColorTex.sample(maskSamp, in.uv).a * mat.baseColorFactor.a * in.colorAlpha;
        if (mat.emissiveAndAlpha.w >= 0.0 && alpha < mat.emissiveAndAlpha.w) {
            discard_fragment();
        }
    }

    // Physical Linear HDR Cook-Torrance GGX PBR Fragment Shader (matches Ride's HDR + 3-Cascade CSM + IBL exposure!)
    fragment SceneFragOut pbrAssetFragment(
        PBRAssetOut in [[stage_in]],
        bool isFrontFacing [[front_facing]],
        constant RideUniforms& u [[buffer(0)]],
        constant PBRMaterialUniforms& mat [[buffer(1)]],
        depth2d_array<float> shadowMap [[texture(0)]],
        texture2d<float> baseColorTex [[texture(1)]],
        texture2d<float> normalTex [[texture(2)]],
        texture2d<float> metallicRoughnessTex [[texture(3)]],
        texture2d<float> occlusionTex [[texture(4)]],
        texture2d<float> emissiveTex [[texture(5)]],
        texture3d<float> skyCloudDeckLightTex [[texture(8)]],
        texture3d<float> skyCloudPuffLightTex [[texture(9)]]
    ) {
        float fade = clamp(in.distFade, 0.0, 1.0);
        if (fade <= 0.004) { discard_fragment(); }
        if (fade < 0.995) {
            float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
            if (fade < ign * 0.86 + 0.06) { discard_fragment(); }
        }

        constexpr sampler pbrSamp(
            coord::normalized,
            filter::linear,
            mip_filter::linear,
            max_anisotropy(8),
            address::repeat
        );

        float4 baseSample = baseColorTex.sample(pbrSamp, in.uv) * mat.baseColorFactor * in.color;
        if (mat.emissiveAndAlpha.w >= 0.0 && baseSample.a < mat.emissiveAndAlpha.w) {
            discard_fragment();
        }

        float3 albedo = max(baseSample.rgb, float3(0.0));
        // Subtle per-instance natural hue variation so repeated USDZ/glTF trees or wildlife look organic
        float hueAmt = mat.flags.w * in.hueShift;
        if (abs(hueAmt) > 0.001) {
            albedo *= max(float3(0.65), float3(1.0 + hueAmt * 0.55, 1.0 + hueAmt * 0.25, 1.0 - hueAmt * 0.45));
        }

        float faceSign = (!isFrontFacing && mat.flags.z > 0.5) ? -1.0 : 1.0;
        float3 N = normalize(in.worldNormal) * faceSign;
        float3 geomN = N;

        // Tangent-space normal mapping (Gram-Schmidt orthonormalized TBN with handedness sign; flip T & N on backfaces)
        if (mat.flags.x > 0.5) {
            float3 T = (in.worldTangent * faceSign) - N * dot(in.worldTangent * faceSign, N);
            float tLenSq = dot(T, T);
            if (tLenSq > 1e-6) {
                T *= rsqrt(tLenSq);
                float3 B = cross(N, T) * (in.tangentSign >= 0.0 ? 1.0 : -1.0) * faceSign;
                float3 tsN = normalTex.sample(pbrSamp, in.uv).xyz * 2.0 - 1.0;
                tsN.xy *= mat.pbrParams.z;
                N = normalize(T * tsN.x + B * tsN.y + N * tsN.z);
            }
        }

        float4 mrSample = metallicRoughnessTex.sample(pbrSamp, in.uv);
        float metallic  = clamp(mat.pbrParams.x * (mat.flags.y > 0.5 ? mrSample.b : 1.0), 0.0, 1.0);
        float roughness = clamp(mat.pbrParams.y * (mat.flags.y > 0.5 ? mrSample.g : 1.0), 0.045, 1.0);
        float ao = mix(1.0, occlusionTex.sample(pbrSamp, in.uv).r, mat.pbrParams.w);
        float3 emissive = emissiveTex.sample(pbrSamp, in.uv).rgb * mat.emissiveAndAlpha.rgb;

        int style = int(round(u.forwardDir.w));
        bool isSkyIslands = (style == 3);
        bool isAlpine = (style == 1) || isSkyIslands;
        float3 sunD = normalize(u.sunDir.xyz);
        float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
        float skyWeather = isSkyIslands
            ? evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz)
            : 0.0;
        float3 sunLight = isSkyIslands ? evalSkySunLight(skyWeather) : (isAlpine ? float3(3.35, 3.18, 2.82) : float3(3.25, 2.92, 2.24));
        float3 skyAmbTint = isSkyIslands ? evalSkyAmbientTint(skyWeather) : float3(1.0);
        float shadow = sampleShadow(in.worldPos, geomN, sunD, in.viewDist, u, shadowMap, 0.052);
        if (isSkyIslands) {
            shadow *= evalSkyIslandsCloudShadow(in.worldPos, u.cameraPos.w, skyCloudDeckLightTex, skyCloudPuffLightTex);
        }

        // Cook-Torrance GGX Direct Sun BRDF (calibrated to match Ride's linear HDR irradiance scale!)
        float ndl = max(0.0, dot(N, sunD));
        float ndv = clamp(dot(N, viewDir), 0.004, 1.0);
        float3 H = sunD + viewDir;
        float hLenSq = dot(H, H);
        H = (hLenSq > 1e-6) ? (H * rsqrt(hLenSq)) : N;
        float ndh = max(0.0, dot(N, H));
        float vdh = clamp(dot(viewDir, H), 0.0, 1.0);

        float3 F0 = mix(float3(0.04), albedo, metallic);
        float a = roughness * roughness;
        float a2 = a * a;
        float dDenom = ndh * ndh * (a2 - 1.0) + 1.0;
        float D = a2 / max(3.14159265 * dDenom * dDenom, 1e-4);

        float k = (roughness + 1.0);
        k = (k * k) * 0.125;
        float gV = ndv / (ndv * (1.0 - k) + k);
        float gL = ndl / (ndl * (1.0 - k) + k);
        float G = gV * gL;

        float3 F = F0 + (1.0 - F0) * pow(max(0.0, 1.0 - vdh), 5.0);
        float3 specDirect = (D * G * F) / max(4.0 * ndv * ndl, 1e-4);
        float3 kD = (1.0 - F) * (1.0 - metallic);
        float3 direct = (kD * albedo + specDirect * 3.14159265) * sunLight * ndl * shadow;

        // Analytical Linear Hemispherical Diffuse & Roughness-Filtered Specular Sky/Mountain IBL
        float3 F_ibl = F0 + (max(float3(1.0 - roughness), F0) - F0) * pow(max(0.0, 1.0 - ndv), 5.0);
        float3 kD_ibl = (1.0 - F_ibl) * (1.0 - metallic);
        float3 diffuseIBL = kD_ibl * albedo * (evalDiffuseIBL(N, isAlpine) * skyAmbTint) * ao;
        float3 reflDir = reflect(-viewDir, N);
        float3 specIBL = evalSpecularIBL(reflDir, roughness, sunD, isAlpine) * F_ibl * mix(0.45, 1.0, ao) * mix(0.55, 1.0, shadow);

        float3 col = diffuseIBL + specIBL + direct + emissive;
        col = (style == 3)
            ? skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, skyWeather)
            : (isAlpine
                ? alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD)
                : naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, style == 2));

        SceneFragOut out;
        out.color = float4(col, (mat.emissiveAndAlpha.w >= 0.0) ? baseSample.a : 1.0);
        out.waterMask = 0.0;
        return out;
    }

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

    // MARK: - Translucent Sky Islands Atmospheric Effects & Glider Wing Sail Shader

    vertex WorldOut skyEffectsVertex(VertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
        WorldOut out;
        float4 worldPos = u.modelMatrix * float4(in.position, 1.0);
        out.clipPos = u.viewProjection * worldPos;
        out.worldPos = worldPos.xyz;
        out.localPos = in.position;
        out.worldNormal = normalize((u.modelMatrix * float4(in.normal, 0.0)).xyz);
        out.localNormal = in.normal;
        out.color = in.color;
        out.uv = in.uv;
        out.extra = in.extra;
        out.viewDist = length(worldPos.xyz - u.cameraPos.xyz);
        return out;
    }

    inline bool evalSkyEffectsRaw(
        WorldOut in,
        constant RideUniforms& u,
        bool applyCloudShadow,
        texture3d<float> skyCloudDeckLightTex,
        texture3d<float> skyCloudPuffLightTex,
        thread float3& outCol,
        thread float& outAlpha
    ) {
        int kind = int(round(in.extra.x));
        float flowCoord = in.extra.y;
        float phase = in.extra.z;
        float spanLen = max(1.0, in.extra.w);
        float t = u.cameraPos.w;
        float3 sunD = normalize(u.sunDir.xyz);
        float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
        float3 n = normalize(in.worldNormal);

        float3 col = float3(1.0);
        float alpha = 0.0;
        float currentProminence = clamp(u.shadowCascadeParams.w > 0.0 ? u.shadowCascadeParams.w : 1.0, 0.5, 2.5);
        float currentBoost = clamp((currentProminence - 1.0) / 1.5, 0.0, 1.0);
        float cloudShadow = applyCloudShadow ? evalSkyIslandsCloudShadow(in.worldPos, t, skyCloudDeckLightTex, skyCloudPuffLightTex) : 1.0;
        float skyWeather = evalSkyPointWeather(evalSkyWorkoutEnergy(u.skyWorkoutParams), u.skyWeatherFront, in.worldPos, u.cameraPos.xyz, u.forwardDir.xyz);
        float weatherDim = mix(1.0, 0.56, pow(clamp(skyWeather, 0.0, 1.0), 0.90));
        float3 weatherTint = mix(float3(1.0), float3(0.76, 0.84, 1.02), clamp(skyWeather, 0.0, 1.0));

        if (kind == 0) {
            // Plunging Sky Island Waterfall Curtain: bright daylight turquoise aerated plumes & sparkling white spray!
            float across = in.uv.x;
            float edgeSoft = sin(clamp(across, 0.0, 1.0) * 3.14159265);
            float vFall = flowCoord * (spanLen * 0.14) - t * 2.6 + phase;
            float streamA = fbm2(float2(across * 5.2 + phase, vFall));
            float streamB = vnoise2(float2(across * 13.0 - phase, vFall * 1.85));
            float braids = smoothstep(0.22, 0.82, streamA * 0.65 + streamB * 0.35);

            float lipSolid = 1.0 - smoothstep(0.0, 0.16, flowCoord);
            float bottomDissolve = 1.0 - smoothstep(0.62, 1.0, flowCoord);
            float mistBloom = smoothstep(0.45, 0.85, flowCoord) * (1.0 - smoothstep(0.82, 1.0, flowCoord));

            float backlit = pow(max(0.0, dot(-viewDir, sunD)), 2.5);
            float3 aquaCore = float3(0.32, 0.78, 0.94);
            float3 sunlitFoam = float3(1.50, 1.54, 1.58) + float3(0.45, 0.48, 0.50) * backlit;
            col = mix(aquaCore, sunlitFoam, clamp(braids * 0.78 + lipSolid * 0.35 + mistBloom * 0.45, 0.0, 1.0));
            col *= mix(0.46, 1.0, cloudShadow) * weatherDim * weatherTint;
            alpha = clamp((0.26 + 0.64 * braids + lipSolid * 0.32 + mistBloom * 0.25) * pow(edgeSoft, 0.65) * bottomDissolve, 0.0, 0.88);
        } else if (kind == 1) {
            // Warm Rising Updraft Thermal Column: rich radiant solar amber-gold wisps contrasting crisply against bright blue sky & white clouds!
            float across = in.uv.x;
            float edgeFade = pow(max(0.0, sin(clamp(across, 0.0, 1.0) * 3.14159265)), mix(1.30, 0.78, currentBoost));
            float endFade = smoothstep(0.0, 0.14, flowCoord) * (1.0 - smoothstep(0.84, 1.0, flowCoord));
            float riseScroll = flowCoord * 7.5 - t * 1.45 + phase;
            float bandWave = 0.5 + 0.5 * sin(riseScroll * 3.14159265);
            float wisps = fbm2(float2(across * 3.2, riseScroll * 0.65));

            float moteNoise = vnoise2(float2(across * 14.0 + phase, riseScroll * 3.2));
            float motes = smoothstep(0.82, 0.95, moteNoise) * 1.8;

            float3 amberCore = mix(float3(1.92, 0.96, 0.14), float3(2.38, 0.68, 0.03), currentBoost);
            float3 sunGold   = mix(float3(2.45, 1.46, 0.28), float3(2.85, 1.20, 0.08), currentBoost);
            float3 moteTint  = mix(float3(1.85, 1.24, 0.34), float3(2.25, 1.08, 0.12), currentBoost);
            col = mix(amberCore, sunGold, clamp(bandWave * 0.62 + wisps * 0.38, 0.0, 1.0)) + moteTint * motes;
            float camNearFade = smoothstep(10.0, 26.0, in.viewDist);
            float distSoft = (1.0 - smoothstep(850.0, 1550.0, in.viewDist)) * camNearFade;
            float maxAlpha = mix(0.54, 0.88, currentBoost);
            alpha = clamp((0.15 + 0.27 * bandWave * wisps + motes * 0.26) * currentProminence * edgeFade * endFade * distSoft, 0.0, maxAlpha);
        } else if (kind == 2) {
            // Cool Sinking Downdraft Column: rich royal-indigo & deep violet descending mist curtains reading crisply against daylight sky & clouds!
            float across = in.uv.x;
            float edgeFade = pow(max(0.0, sin(clamp(across, 0.0, 1.0) * 3.14159265)), mix(1.30, 0.78, currentBoost));
            float endFade = smoothstep(0.0, 0.14, flowCoord) * (1.0 - smoothstep(0.84, 1.0, flowCoord));
            float sinkScroll = flowCoord * 6.8 + t * 1.35 + phase;
            float bandWave = 0.5 + 0.5 * sin(sinkScroll * 3.14159265);
            float veil = fbm2(float2(across * 3.6, sinkScroll * 0.7));

            float3 deepIndigo = mix(float3(0.18, 0.26, 1.36), float3(0.08, 0.12, 1.78), currentBoost);
            float3 royalViolet = mix(float3(0.42, 0.34, 1.62), float3(0.28, 0.16, 2.08), currentBoost);
            col = mix(deepIndigo, royalViolet, clamp(bandWave * 0.55 + veil * 0.45, 0.0, 1.0));
            float camNearFade = smoothstep(10.0, 26.0, in.viewDist);
            float distSoft = (1.0 - smoothstep(850.0, 1550.0, in.viewDist)) * camNearFade;
            float maxAlpha = mix(0.50, 0.86, currentBoost);
            alpha = clamp((0.15 + 0.27 * bandWave * veil) * currentProminence * edgeFade * endFade * distSoft, 0.0, maxAlpha);
        } else if (kind == 3) {
            // Luminous Horizontal Jet Stream Slipstream Ribbon: vivid emerald-teal & electric aqua wind-shear streamlines!
            float across = in.uv.x;
            float edgeFade = pow(max(0.0, sin(clamp(across, 0.0, 1.0) * 3.14159265)), mix(1.50, 0.88, currentBoost));
            float endFade = smoothstep(0.0, 0.12, flowCoord) * (1.0 - smoothstep(0.88, 1.0, flowCoord));
            float chevron = abs(across - 0.5) * 0.26;
            float streamScroll = (flowCoord * (spanLen * 0.085) - chevron) - t * 2.9 + phase;
            float pulse = pow(0.5 + 0.5 * sin(streamScroll * 3.14159265), 2.4);
            float streak = fbm2(float2(across * 4.5, streamScroll * 0.55));

            float3 tealWind = mix(float3(0.02, 0.72, 0.68), float3(0.005, 0.94, 0.76), currentBoost);
            float3 aquaCore = mix(float3(0.10, 1.18, 1.06), float3(0.015, 1.38, 1.12), currentBoost);
            col = mix(tealWind, aquaCore, clamp(pulse * 0.72 + streak * 0.28, 0.0, 1.0));
            float camNearFade = smoothstep(11.0, 28.0, in.viewDist);
            float distSoft = (1.0 - smoothstep(950.0, 1680.0, in.viewDist)) * camNearFade;
            float maxAlpha = mix(0.54, 0.88, currentBoost);
            float baseBody = mix(0.13, 0.20, currentBoost);
            alpha = clamp((baseBody + 0.30 * pulse + 0.12 * streak) * currentProminence * edgeFade * endFade * distSoft, 0.0, maxAlpha);
        } else if (kind == 4) {
            // Translucent Sunlit Gossamer Mylar Airplane Membrane under crisp daylight sunshine (+ real 3D cloud shadows!)
            float spanU = clamp(in.uv.x, 0.0, 1.0);
            float chordV = clamp(in.uv.y, 0.0, 1.0);
            float isCanopy = smoothstep(0.65, 0.95, flowCoord);
            float isTail = smoothstep(0.15, 0.45, flowCoord) * (1.0 - isCanopy);
            float ribFreq = mix(8.5, 4.0, isTail);
            float ribWave = pow(0.5 + 0.5 * cos(spanU * ribFreq * 3.14159265 * 2.0), 16.0) * (1.0 - isCanopy);
            float microGrid = 0.95 + 0.05 * sin(spanU * 180.0) * sin(chordV * 110.0);
            float backlit = pow(max(0.0, dot(-viewDir, sunD)), 2.0);
            float topLit = max(0.0, abs(dot(n, sunD)));

            float3 baseTint = srgbToLinear(in.color.rgb);
            float effortLoad = clamp(u.skyWorkoutParams.x, 0.0, 1.0);
            float aeroRipple = sin(spanU * 26.0 + chordV * 14.0 - (t * 10.0 + u.skyWorkoutParams.w * 21.5)) * 0.5 + 0.5;
            float tautSheen = smoothstep(0.32, 0.95, chordV) * aeroRipple * effortLoad * (1.0 - isCanopy);
            float3 sailSun = evalSkySunLight(skyWeather) * 0.54;
            float3 sailAmb = mix(float3(0.54, 0.64, 0.78), float3(0.28, 0.36, 0.52), skyWeather);
            float3 dayTrans = mix(float3(1.48, 1.46, 1.38), float3(0.92, 1.02, 1.18), skyWeather) * (0.46 + 0.82 * backlit) * cloudShadow;
            float3 specSheen = mix(float3(1.26, 1.24, 1.18), float3(1.38, 1.44, 1.56), skyWeather) * (pow(max(0.0, abs(dot(n, normalize(sunD + viewDir)))), 28.0) * 0.44 + tautSheen * 0.26) * cloudShadow;
            col = baseTint * (sailAmb + sailSun * (0.42 + 0.58 * topLit) * cloudShadow) * microGrid
                + dayTrans * 0.44 * (1.0 - ribWave * 0.45)
                + specSheen;
            col *= (1.0 - ribWave * 0.22);
            float leadBoost = (1.0 - smoothstep(0.0, 0.14, chordV)) * 0.18 * (1.0 - isCanopy);
            float trailSoft = 1.0 - smoothstep(0.84, 1.0, chordV) * 0.22;
            float wingAlpha = clamp((0.50 + ribWave * 0.22 + leadBoost) * trailSoft, 0.34, 0.82);
            float canopyAlpha = clamp(0.14 + 0.16 * pow(1.0 - abs(dot(n, viewDir)), 1.6), 0.12, 0.32);
            alpha = mix(wingAlpha, canopyAlpha, isCanopy);
        } else if (kind == 5) {
            // Subtle Pedal-Driven Spinning Pusher-Propeller Motion-Blur Halo Disc
            float2 d = (in.uv - float2(0.5)) * 2.0;
            float r = length(d);
            if (r > 1.0 || r < 0.08) { return false; }
            float ang = atan2(d.y, d.x);
            float bladeArc = pow(abs(cos(ang - phase)), 2.4);
            float radialEnv = smoothstep(0.08, 0.24, r) * (1.0 - smoothstep(0.78, 1.0, r));
            float tipRing = exp(-pow((r - 0.90) / 0.08, 2.0)) * 0.55;
            float sunGlint = pow(max(0.0, abs(dot(normalize(float3(d.x, d.y, 0.35)), sunD))), 5.0) * cloudShadow;

            float3 dayBlur = mix(float3(0.38, 0.40, 0.42), float3(1.36, 1.36, 1.32) * mix(0.55, 1.0, cloudShadow), clamp(bladeArc * 0.72 + sunGlint * 0.55, 0.0, 1.0));
            col = dayBlur + float3(0.72, 0.70, 0.64) * sunGlint * 0.62;
            alpha = clamp((0.08 + 0.24 * bladeArc + tipRing * (0.40 + 0.60 * bladeArc)) * radialEnv * clamp(flowCoord, 0.0, 1.0), 0.0, 0.36);
        } else if (kind == 6) {
            // Island Highland Spring Pond & Meandering Brook Water Surface (kind == 6):
            // uses canonical `in.localPos.xz` for wrap-invariant ripples & crisp azure daylight sky reflections + cloud shadows!
            bool isStream = (flowCoord >= 0.5);
            float2 wp = in.localPos.xz;
            float edgeSoft = 1.0;
            float rip1 = 0.0;
            float rip2 = 0.0;
            float shoreFoam = 0.0;

            if (!isStream) {
                float rShore = clamp(in.uv.x, 0.0, 1.0);
                edgeSoft = 1.0 - smoothstep(0.84, 1.0, rShore);
                rip1 = fbm2(wp * 0.32 + float2(t * 0.18, -t * 0.14) + phase);
                rip2 = vnoise2(wp * 1.15 - float2(t * 0.26, t * 0.21));
                shoreFoam = smoothstep(0.74, 0.96, rShore) * (0.45 + 0.55 * rip2);
            } else {
                float across = clamp(in.uv.x, 0.0, 1.0);
                float downstream = in.uv.y * (spanLen * 0.24) - t * 1.85 + phase;
                edgeSoft = pow(sin(across * 3.14159265), 0.55);
                rip1 = fbm2(float2(across * 4.2 + phase, downstream));
                rip2 = vnoise2(float2(across * 10.5 - phase, downstream * 1.75));
                float bankFoam = 1.0 - smoothstep(0.04, 0.28, min(across, 1.0 - across));
                float lipRush = smoothstep(0.76, 1.0, in.uv.y);
                shoreFoam = clamp(bankFoam * (0.40 + 0.60 * rip2) + lipRush * (0.45 + 0.55 * rip1), 0.0, 1.0);
            }

            float3 waterN = normalize(float3((rip1 - 0.5) * 0.16, 1.0, (rip2 - 0.5) * 0.16));
            float ndv = clamp(dot(waterN, viewDir), 0.0, 1.0);
            float fresnel = 0.08 + 0.88 * pow(1.0 - ndv, 4.0);
            float3 halfV = normalize(sunD + viewDir);
            float sunSparkle = pow(max(0.0, dot(waterN, halfV)), 72.0) * 3.2 * cloudShadow;

            float3 deepTeal = mix(float3(0.05, 0.28, 0.42), float3(0.025, 0.12, 0.22), skyWeather);
            float3 shallowAqua = mix(float3(0.14, 0.56, 0.64), float3(0.07, 0.26, 0.36), skyWeather);
            float3 skyReflect = mix(
                mix(float3(0.62, 0.82, 1.04), float3(0.24, 0.56, 0.98), clamp(waterN.y * 0.65, 0.0, 1.0)),
                mix(float3(0.22, 0.30, 0.44), float3(0.08, 0.14, 0.26), clamp(waterN.y * 0.65, 0.0, 1.0)),
                skyWeather
            );
            float3 waterBody = mix(deepTeal, shallowAqua, clamp(rip1 * 0.65 + (isStream ? 0.35 : in.uv.x * 0.45), 0.0, 1.0)) * mix(0.54, 1.0, cloudShadow);
            col = mix(waterBody, skyReflect, clamp(fresnel * 0.78, 0.0, 0.85)) + evalSkySunLight(skyWeather) * 0.48 * sunSparkle;
            col = mix(col, float3(1.38, 1.42, 1.46) * weatherDim * mix(0.55, 1.0, cloudShadow), shoreFoam * 0.65);
            // Coordinate surface water fade strictly before the 2150 m Far LOD terrain transition (matching tree fade)
            // so streams and tarns never float above coarser Far LOD triangles while waterfalls remain visible across the sky!
            float waterDistFade = 1.0 - smoothstep(1750.0, 2150.0, in.viewDist);
            alpha = clamp((0.68 + 0.24 * fresnel + 0.18 * shoreFoam) * edgeSoft * waterDistFade, 0.0, 0.92);
        } else if (kind == 7) {
            // Organic Diegetic Ahead-of-Nose Forecast Wind-Stream (kind == 7):
            // dual flanking silky airflow ribbons curving along the live flight arc, time-mapped over 0..25 s
            // with an approaching atmospheric wavefront gliding steadily toward the wings on interval transitions!
            float across = clamp(in.uv.x, 0.0, 1.0);
            float uArc = clamp(in.uv.y, 0.0, 1.0);
            float prom = clamp(in.extra.y, 0.0, 1.25);
            float waveSigned = clamp(in.extra.w, -1.0, 1.0);
            float localEffort = clamp(in.color.a, 0.0, 1.0);

            // Monotonic flow scroll streaming from horizon (u = 1) back toward the wings (u = 0)
            float flowClock = t * 2.0 + u.skyWorkoutParams.w * 1.45;
            float streamPos = uArc * 10.5 + flowClock;

            // Layered silky laminar filaments inside a softly feathered atmospheric envelope
            float w1 = sin(uArc * 14.0 + flowClock * 0.85) * 0.12;
            float w2 = cos(uArc * 21.0 + flowClock * 1.15 + 1.4) * 0.10;
            float coreA = exp(-pow((across - (0.50 + w1)) / mix(0.20, 0.14, localEffort), 2.0));
            float coreB = exp(-pow((across - (0.28 + w2)) / 0.11, 2.0)) * 0.56;
            float coreC = exp(-pow((across - (0.72 - w2)) / 0.11, 2.0)) * 0.56;
            float threads = clamp(coreA * 0.86 + max(coreB, coreC) * 0.60, 0.0, 1.20);
            float vapor = fbm2(float2(across * 3.8, streamPos * 0.70));
            float crestWave = pow(0.5 + 0.5 * sin(streamPos * 3.14159265), mix(1.6, 2.8, localEffort));

            float edgeSoft = pow(max(0.0, sin(across * 3.14159265)), mix(1.38, 0.86, currentBoost));
            float headTailFade = smoothstep(0.0, 0.07, uArc) * (1.0 - smoothstep(0.76, 1.0, uArc));

            // Keep pure sunlit chromatic pigment (no white washout) so streamlines read crisply over bright white cloud decks
            // AND cobalt azure skies, with a slender sunlit spine glint along the center filament!
            float3 baseLin = srgbToLinear(in.color.rgb);
            float spineGlint = pow(coreA, 2.8) * (0.28 + 0.44 * crestWave);
            float3 glintCol = mix(float3(0.75, 1.45, 1.85), float3(2.25, 1.32, 0.48), localEffort);
            float3 windCol = baseLin * (1.36 + 0.80 * crestWave * mix(0.35, 1.0, localEffort) + 0.30 * vapor)
                           + glintCol * spineGlint * 0.40;

            // Smooth multi-transition atmospheric wavefront crests (entry & exit C1-enveloped on CPU per vertex)
            float waveMask = abs(waveSigned);
            if (waveMask > 0.001) {
                float3 waveCol = (waveSigned > 0.0)
                    ? float3(2.45, 1.24, 0.20)
                    : float3(0.16, 1.42, 1.98);
                windCol = mix(windCol, waveCol, clamp(waveMask * 0.82, 0.0, 0.86));
            }

            // Subtle companion flanking forecast ribbons (`kind == 7`): keep clean & refined alongside the world-scale weather front
            col = windCol * mix(0.68, 1.0, cloudShadow);
            float bodyAlpha = (0.11 + 0.28 * threads * (0.42 + 0.58 * vapor) + 0.16 * crestWave * mix(0.28, 1.0, localEffort)) * prom;
            float waveAlpha = waveMask * (0.34 + 0.22 * coreA);
            float maxAlpha = mix(0.54, 0.78, currentBoost);
            alpha = clamp((bodyAlpha + waveAlpha) * currentProminence * edgeSoft * headTailFade, 0.0, maxAlpha);
        } else if (kind == 8) {
            // Crisp Aerodynamic Gossamer Wingtip Condensation Ribbons (kind == 8):
            // sleek luminous silver-white vortex trails with sunlit outer rim contrasting boldly against storm clouds & sky!
            float across = clamp(in.uv.x, 0.0, 1.0);
            float uTail = clamp(in.uv.y, 0.0, 1.0);
            float strength = clamp(in.extra.y, 0.0, 1.0);
            float edgeSoft = pow(max(0.0, sin(across * 3.14159265)), 1.55);
            float tipAttach = smoothstep(0.0, 0.020, uTail);
            float tailDissolve = pow(1.0 - smoothstep(0.16, 1.0, uTail), 1.18);

            float wakeScroll = uTail * 10.5 - (t * 5.2 + u.skyWorkoutParams.w * 2.6) + phase;
            float wisp = 0.55 + 0.45 * fbm2(float2(across * 3.6 + phase, wakeScroll * 0.85));
            float coreThread = exp(-pow((across - 0.50) / 0.16, 2.0));

            float3 mistOuter = mix(float3(0.68, 0.80, 0.96), float3(0.84, 0.90, 1.02), strength);
            float3 crispCore = mix(float3(1.16, 1.26, 1.40), float3(1.58, 1.64, 1.74), strength);
            col = mix(mistOuter, crispCore, clamp(coreThread * 0.68 + wisp * 0.24, 0.0, 1.0)) * mix(0.72, 1.0, cloudShadow);
            float maxAlpha = mix(0.48, 0.70, currentBoost);
            alpha = clamp((0.16 + 0.40 * (0.60 * coreThread + 0.40 * wisp)) * strength * currentProminence * edgeSoft * tipAttach * tailDissolve, 0.0, maxAlpha);
        } else if (kind == 9) {
            // Wide Horizon-Spanning Atmospheric Weather-Front Curtain (`kind == 9`):
            //   frontDir > 0: approaching brooding storm squall wall with diagonal wind-sheared rain/mist shafts
            //   frontDir < 0: approaching radiant golden-azure sunlit clearing break ("cresting the pass")!
            float uArc = clamp(in.uv.x, 0.0, 1.0);
            float vH   = clamp(in.uv.y, 0.0, 1.0);
            float frontStrength = clamp(in.extra.y, 0.0, 1.0);
            bool isStormWall = (in.extra.z > 0.0);

            float sideFade = pow(max(0.0, sin(uArc * 3.14159265)), 0.75);
            float vertFade = smoothstep(0.0, 0.16, vH) * (1.0 - smoothstep(0.68, 1.0, vH));
            float camNearFade = smoothstep(8.0, 34.0, in.viewDist);

            if (isStormWall) {
                // Wind-sheared diagonal squall curtains & dramatic silver-slate anvil veil
                float slantU = uArc * 7.5 + vH * 2.2 - t * 0.22;
                float shaftsA = fbm2(float2(slantU, vH * 2.4 + t * 0.38));
                float shaftsB = vnoise2(float2(slantU * 2.4 + 3.1, vH * 5.2 + t * 0.85));
                float curtain = smoothstep(0.24, 0.82, shaftsA * 0.65 + shaftsB * 0.35);
                float upperAnvil = smoothstep(0.36, 0.82, vH) * (0.45 + 0.55 * shaftsA);
                float rimGlint = smoothstep(0.45, 0.76, vH) * (1.0 - smoothstep(0.76, 0.96, vH)) * pow(curtain, 1.6);

                float3 squallBase = float3(0.09, 0.14, 0.24);
                float3 squallMist = float3(0.24, 0.31, 0.44);
                float3 shearRim   = float3(0.95, 0.86, 0.74);
                col = mix(squallBase, squallMist, clamp(curtain * 0.72 + upperAnvil * 0.35, 0.0, 1.0)) + shearRim * rimGlint * 0.55;
                alpha = clamp((0.20 + 0.44 * curtain + 0.18 * upperAnvil) * frontStrength * sideFade * vertFade * camNearFade, 0.0, 0.66);
            } else {
                // Radiant warm golden-azure sunlit clearing break pouring through the storm edge!
                float rayU = uArc * 6.0 - vH * 1.6 + t * 0.12;
                float raysA = fbm2(float2(rayU, vH * 1.8 - t * 0.16));
                float raysB = 0.5 + 0.5 * sin(rayU * 5.2 + raysA * 2.6);
                float godRays = smoothstep(0.25, 0.86, raysA * 0.55 + raysB * 0.45);
                float horizonBloom = (1.0 - smoothstep(0.10, 0.65, vH)) * 0.65 + 0.35;

                float3 clearAzure = float3(0.68, 1.06, 1.48);
                float3 sunGold    = float3(1.88, 1.56, 0.96);
                col = mix(clearAzure, sunGold, clamp(godRays * 0.65 + horizonBloom * 0.35, 0.0, 1.0));
                alpha = clamp((0.16 + 0.38 * godRays) * horizonBloom * frontStrength * sideFade * vertFade * camNearFade, 0.0, 0.56);
            }
        } else if (kind == 10) {
            // Crisp Full-Viewport 3D Headwind / Wind-Shear Streaks (`kind == 10`):
            // taut aerodynamic mist filaments whipping past the Gossamer wings during active effort intervals!
            float across = clamp(in.uv.x, 0.0, 1.0);
            float along  = clamp(in.uv.y, 0.0, 1.0);
            float windStr = clamp(in.extra.y, 0.0, 1.0);
            float streakAlpha = clamp(in.color.a, 0.0, 1.0);

            float crossCore = exp(-pow((across - 0.5) / 0.28, 2.0));
            float tipTaper = smoothstep(0.0, 0.28, along) * (1.0 - smoothstep(0.55, 1.0, along));
            float mistNoise = 0.70 + 0.30 * vnoise2(float2(across * 3.0 + phase * 7.0, along * 5.0 - t * 6.0));
            float camNearFade = smoothstep(2.6, 7.5, in.viewDist);
            float distFade = 1.0 - smoothstep(38.0, 68.0, in.viewDist);

            float3 mistCool = float3(0.74, 0.84, 0.98);
            float3 glintTip = float3(1.24, 1.32, 1.44);
            col = mix(mistCool, glintTip, clamp(crossCore * 0.60 + along * 0.25, 0.0, 1.0));
            alpha = clamp(crossCore * tipTaper * mistNoise * streakAlpha * mix(0.24, 0.48, windStr) * camNearFade * distFade, 0.0, 0.46);
        } else if (kind == 11) {
            // Classic Glider Kingpost Aviation-Silk Tell-Tale Streamer (`kind == 11`):
            // vivid vermilion-coral pennant fluttering gently in recovery -> whipping razor-taut in VO2!
            float across = clamp(in.uv.x, 0.0, 1.0);
            float along  = clamp(in.uv.y, 0.0, 1.0);
            float effortLoad = clamp(in.extra.y, 0.0, 1.0);
            float edgeSoft = smoothstep(0.0, 0.14, across) * (1.0 - smoothstep(0.86, 1.0, across));
            float tipFade = 1.0 - smoothstep(0.88, 1.0, along) * 0.35;
            float weave = 0.88 + 0.12 * sin(along * 22.0 - (t * 6.0 + u.skyWorkoutParams.w * 21.5));
            float backlit = pow(max(0.0, dot(-viewDir, sunD)), 2.0);

            float3 silkBase = srgbToLinear(mix(float3(0.92, 0.22, 0.12), float3(1.00, 0.36, 0.10), effortLoad * along));
            float3 silkLit = silkBase * (evalSkyAmbientTint(skyWeather) * 0.65 + evalSkySunLight(skyWeather) * (0.42 + 0.40 * backlit) * cloudShadow) * weave;
            col = silkLit + float3(0.28, 0.10, 0.04) * effortLoad;
            alpha = clamp(0.92 * edgeSoft * tipFade, 0.0, 0.95);
        }

        if (alpha <= 0.004) { return false; }
        if (kind != 4 && kind != 5 && kind != 10 && kind != 11) {
            col = skyIslandsAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD, skyWeather);
        }
        outCol = col;
        outAlpha = alpha;
        return true;
    }

    // Main-pass Sky Islands pond/brook shader & direct unit-test entrypoint (preserves exact prominence/alpha contract).
    fragment SceneFragOut skyEffectsFragment(
        WorldOut in [[stage_in]],
        constant RideUniforms& u [[buffer(0)]],
        texture3d<float> skyCloudDeckLightTex [[texture(8)]],
        texture3d<float> skyCloudPuffLightTex [[texture(9)]]
    ) {
        float3 col = float3(0.0);
        float alpha = 0.0;
        int kind = int(round(in.extra.x));
        if (!evalSkyEffectsRaw(in, u, kind == 6, skyCloudDeckLightTex, skyCloudPuffLightTex, col, alpha)) {
            discard_fragment();
        }
        SceneFragOut out;
        out.color = float4(col, alpha);
        out.waterMask = 0.0;
        return out;
    }

    // Post-far-cloud translucent shader for Sky Islands waterfalls (kind 0), thermals (1, 2), jet streams (3),
    // Gossamer Mylar wing sails / prop blur (4, 5), forecast wind-stream (7), and wingtip slipstreams (8):
    // - Clouds BEHIND wings/waterfalls/thermals/wind-streams are already composited -> ZERO distant cloud bleed!
    // - Clouds IN FRONT OF distant effects (between nearSplit=18m and in.viewDist) naturally obscure them
    //   using fine adaptive steps through the shared 3D macro volume LUTs so even mid-distance puffs fully occlude distant effects!
    fragment float4 skyEffectsVolumetricFragment(
        WorldOut in [[stage_in]],
        texture3d<float> deckTowerVolTex [[texture(0)]],
        texture3d<float> puffVolTex [[texture(1)]],
        constant RideUniforms& u [[buffer(0)]],
        texture3d<float> skyCloudDeckLightTex [[texture(8)]],
        texture3d<float> skyCloudPuffLightTex [[texture(9)]]
    ) {
        float3 col = float3(0.0);
        float alpha = 0.0;
        if (!evalSkyEffectsRaw(in, u, true, skyCloudDeckLightTex, skyCloudPuffLightTex, col, alpha)) {
            discard_fragment();
        }

        int kind = int(round(in.extra.x));
        const float nearSplit = 18.0;
        bool isVolumetricRibbon = (kind == 7 || kind == 8 || kind == 9 || kind == 10);
        if (isVolumetricRibbon) {
            // Dissolve seamlessly inside dense volumetric cloud whiteout cores (zero neon glow bleeding inside clouds!)
            float tLocal = u.cameraPos.w;
            SkyCloudMacroResult mHere = evalSkyCloudMacroVol(in.worldPos, tLocal, deckTowerVolTex, puffVolTex);
            alpha *= (1.0 - smoothstep(0.16, 0.72, mHere.density) * 0.88);
            if (alpha <= 0.004) { discard_fragment(); }
        }
        if ((kind <= 3 || kind == 7 || kind == 8 || kind == 9 || kind == 10) && in.viewDist > nearSplit + 1.0) {
            float3 camPos = u.cameraPos.xyz;
            float3 rayDir = (in.worldPos - camPos) / max(in.viewDist, 1e-4);
            float3 sunD = normalize(u.sunDir.xyz);
            float t = u.cameraPos.w;
            float s = nearSplit;
            float fgT = 1.0;
            float3 fgL = float3(0.0);
            float sunAmt = max(0.0, dot(rayDir, sunD));
            float localEnergy = evalSkyWorkoutEnergy(u.skyWorkoutParams);
            float2 fwdXZ = u.forwardDir.xz;
            float fwdLen = length(fwdXZ);
            float2 camFwdH = (fwdLen > 1e-4) ? (fwdXZ / fwdLen) : float2(0.0, -1.0);
            float rayFwdScale = max(0.0, dot(rayDir.xz, camFwdH));
            bool isWideCurtain = (kind == 9);
            bool isNearStreak = (kind == 10);
            int maxSteps = isNearStreak ? 6 : (isWideCurtain ? 12 : 64);
            for (int i = 0; i < maxSteps && s < in.viewDist; i++) {
                float rawStep = isNearStreak
                    ? 10.0
                    : (isWideCurtain ? clamp(52.0 + s * 0.16, 52.0, 185.0) : clamp(16.0 + s * 0.045, 16.0, 82.0));
                float stepDt = min(rawStep, in.viewDist - s);
                float sampleDist = s + 0.5 * stepDt;
                float3 sp = camPos + rayDir * sampleDist;
                SkyCloudMacroResult m = evalSkyCloudMacroVol(sp, t, deckTowerVolTex, puffVolTex);
                if (m.density > 0.015) {
                    float stepTau = m.density * stepDt * 0.056;
                    float stepT = exp(-stepTau);
                    float cw = pow(evalSkySpatialWeather(localEnergy, u.skyWeatherFront, sampleDist * rayFwdScale), 0.90);
                    float3 cDark  = mix(float3(0.42, 0.58, 0.84), float3(0.10, 0.14, 0.24), cw);
                    float3 cLight = mix(float3(1.52, 1.54, 1.56), float3(0.66, 0.72, 0.84), cw);
                    float3 approxCloud = mix(cDark, cLight, clamp(m.hNorm * 0.72 + sunAmt * 0.28, 0.0, 1.0));
                    fgL += fgT * approxCloud * (1.0 - stepT);
                    fgT *= stepT;
                    if (fgT < 0.02) {
                        fgT = 0.0;
                        break;
                    }
                }
                s += stepDt;
            }
            // Exact radiative-transfer blend identity with foreground cloud already in framebuffer:
            // (1 - A) * (fgL + fgT * bg) + A * (fgL + fgT * col) == fgL + fgT * ((1 - A) * bg + A * col)!
            col = fgL + fgT * col;
            alpha *= smoothstep(0.02, 0.22, fgT);
            if (alpha <= 0.004) { discard_fragment(); }
        }

        return float4(sanitizeHDR(col, 32.0), alpha);
    }
    """
}
