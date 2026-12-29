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
    float deformingRiderClip;    // 1.0 in Kelp World (tighter variance clip on flapping manta wings), 0.0 otherwise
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
    float maxAODist = (int(round(p.projAndStyle.w)) == 4) ? 72.0 : 195.0;
    if (viewDist > maxAODist) {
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
    float maxAODist = (int(round(p.projAndStyle.w)) == 4) ? 72.0 : 195.0;
    if (centerDist > maxAODist) {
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
    int ssStyle = int(round(p.projAndStyle.w));
    bool isSkyIslandsStyle = (ssStyle == 3);
    bool isKelpWorldStyle = (ssStyle == 4);
    float waterMask = (isSkyIslandsStyle || isKelpWorldStyle) ? 0.0 : (smoothstep(0.08, 0.45, wmRaw) * nonRiderEdge);
    bool isRider = (riderAlpha < 0.90);

    float3 P = reconstructCamRelFromDepth(in.uv, dC, p.invViewProjection);
    float viewDist = length(P);

    // 1. Apply depth-aware bilateral upsampled GTAO on non-water geometry (eliminates silhouette dark halos!)
    //    In Kelp World, fade GTAO tightly over 28..72 m so mid/far Beer-Lambert underwater scatter stays clean and luminous.
    float maxAODist = isKelpWorldStyle ? 72.0 : 195.0;
    if (waterMask < 0.85 && viewDist < maxAODist) {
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
        float kelpDistFade = isKelpWorldStyle ? (1.0 - smoothstep(28.0, 72.0, viewDist)) : 1.0;
        float aoStrength = (isRider ? 0.40 : 0.76) * kelpDistFade;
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
    bool tightenDeformingRider = (p.deformingRiderClip > 0.5) && isRiderPixel;
    float sigmaScale = tightenDeformingRider ? 0.85 : 1.35;
    float3 aabbMin = min(currYCoCg, max(minC, mean - sigma * sigmaScale));
    float3 aabbMax = max(currYCoCg, min(maxC, mean + sigma * sigmaScale));

    float3 histYCoCg = clipToAABB(aabbMin, aabbMax, rgbToYCoCg(karisToTone(histRaw)));

    // 4. Velocity-adaptive blend: strong 8-frame accumulation on steady mid/far scenery (poles, signs, foliage),
    //    faster response on high-velocity foreground motion (near asphalt & rider) for zero smear.
    float pixelVel = length(velocity / max(p.texelSize, float2(1e-6)));
    float alpha = mix(p.blendFactor, min(0.38, p.blendFactor * 2.6), smoothstep(0.5, 18.0, pixelVel));
    if (tightenDeformingRider) {
        alpha = max(alpha, 0.38);
    }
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
