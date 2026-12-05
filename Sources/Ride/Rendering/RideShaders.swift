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
        float4 cameraPos;       // xyz = camera world pos, w = time
        float4 forwardDir;      // xyz = camera forward dir, w = visualStyle (0..4)
        float4 zoneColor;       // rgb = active PowerZone color, w = powerFraction
        float4 rideParams;      // x = riderDistance, y = speedMS, z = cadenceRPM, w = ergCompliance
        float4 sunDir;          // xyz = normalized sun direction, w = grade
        float4 wildlifeParams;  // x = density (0..1), y = includePrehistoric (0/1), z = riderUnclip, w = riderBikeLean
        float4 markerParams;    // x = sectionMarkerStyle (0 = roadSign, 1 = overheadGate), yzw = reserved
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
        float3 worldNormal;
        float4 color;
        float2 uv;
        float4 extra;
        float viewDist;
    };

    struct NatureInstance {
        float4 positionAndScale; // xyz = world pos, w = scale
        float4 params;           // x = yaw, y = hueShift (-1..1), z = swayPhase, w = courseDist
    };

    struct NatureOut {
        float4 clipPos [[position]];
        float3 worldPos;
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

    float3 evalForestSkyBase(float3 rayDir, float3 sunD) {
        float h = clamp(rayDir.y, -0.3, 1.0);
        float3 zenith  = float3(0.14, 0.40, 0.76);
        float3 midSky  = float3(0.42, 0.68, 0.92);
        float3 horizon = float3(0.84, 0.90, 0.93);
        float3 col = mix(horizon, midSky, smoothstep(-0.02, 0.26, h));
        col = mix(col, zenith, smoothstep(0.20, 0.76, h));
        float sunDot = max(0.0, dot(rayDir, sunD));
        col += float3(1.0, 0.88, 0.66) * pow(sunDot, 6.0) * 0.28;
        col += float3(1.0, 0.94, 0.80) * pow(sunDot, 36.0) * 0.42;
        return col;
    }

    float3 evalAlpineSkyBase(float3 rayDir, float3 sunD) {
        float h = clamp(rayDir.y, -0.3, 1.0);
        float3 zenith  = float3(0.06, 0.25, 0.64);
        float3 midSky  = float3(0.28, 0.58, 0.90);
        float3 horizon = float3(0.82, 0.91, 0.98);
        float3 col = mix(horizon, midSky, smoothstep(-0.02, 0.24, h));
        col = mix(col, zenith, smoothstep(0.18, 0.72, h));
        float sunDot = max(0.0, dot(rayDir, sunD));
        col += float3(1.0, 0.92, 0.76) * pow(sunDot, 7.0) * 0.26;
        col += float3(1.0, 0.96, 0.86) * pow(sunDot, 42.0) * 0.45;
        return col;
    }

    float3 naturalAtmosphericFog(float3 col, float viewDist, float3 worldPos, float3 cameraPos, float3 sunDir) {
        float3 rayDir = normalize(worldPos - cameraPos);
        float sunAmt = max(0.0, dot(rayDir, sunDir));
        float3 coolMist = float3(0.68, 0.80, 0.90);
        float3 warmMist = float3(0.95, 0.88, 0.74);
        float3 fogColor = mix(coolMist, warmMist, pow(sunAmt, 3.0) * 0.65);

        // Gentle valley height fog + crisp aerial perspective
        float heightFade = exp(-max(0.0, worldPos.y - cameraPos.y + 8.0) * 0.012);
        float fogDensity = 0.00185 * (0.72 + 0.42 * heightFade);
        float fog = 1.0 - exp(-pow(viewDist * fogDensity, 1.38));
        float3 fogged = mix(col, fogColor, clamp(fog, 0.0, 0.88));

        // Smoothly dissolve into exact background sky color well before farZ (1150m) -> ZERO horizon mountain pop-in!
        float3 exactSky = evalForestSkyBase(rayDir, sunDir);
        float horizonDissolve = smoothstep(660.0, 1080.0, viewDist);
        return mix(fogged, exactSky, horizonDissolve);
    }

    float3 alpineAtmosphericFog(float3 col, float viewDist, float3 worldPos, float3 cameraPos, float3 sunDir) {
        float3 rayDir = normalize(worldPos - cameraPos);
        float sunAmt = max(0.0, dot(rayDir, sunDir));
        float3 crispBlue = float3(0.74, 0.86, 0.96);
        float3 warmSun = float3(0.98, 0.93, 0.84);
        float3 fogColor = mix(crispBlue, warmSun, pow(sunAmt, 4.0) * 0.55);

        // High-altitude crisp air: clear foreground/midground depth with smooth atmospheric veil
        float heightFade = exp(-max(0.0, worldPos.y - cameraPos.y + 12.0) * 0.014);
        float fogDensity = 0.00135 * (0.75 + 0.35 * heightFade);
        float fog = 1.0 - exp(-pow(viewDist * fogDensity, 1.45));
        float3 fogged = mix(col, fogColor, clamp(fog, 0.0, 0.82));

        // Smoothly dissolve into exact alpine sky gradient before farZ (1150m) -> ZERO distant mountain pop-in!
        float3 exactSky = evalAlpineSkyBase(rayDir, sunDir);
        float horizonDissolve = smoothstep(680.0, 1090.0, viewDist);
        return mix(fogged, exactSky, horizonDissolve);
    }

    float gridLine(float coord, float spacing, float width) {
        float scaled = coord / spacing;
        float dist = abs(fract(scaled - 0.5) - 0.5) / max(fwidth(scaled), 0.0005);
        return 1.0 - smoothstep(width * 0.5, width * 1.4, dist);
    }

    // Smooth 9-tap Poisson-disk PCF hardware directional shadow sampling with frustum-edge fade
    float sampleShadow(
        float3 worldPos,
        float3 worldNormal,
        float3 sunD,
        float4x4 lightVP,
        depth2d<float> shadowMap,
        float normalOffset
    ) {
        constexpr sampler shadowSampler(
            coord::normalized,
            filter::linear,
            address::clamp_to_edge,
            compare_func::less_equal
        );

        float ndl = max(0.0, dot(worldNormal, sunD));
        float3 biasedPos = worldPos + worldNormal * (normalOffset * (1.0 - 0.55 * ndl));
        float4 lightClip = lightVP * float4(biasedPos, 1.0);
        float3 ndc = lightClip.xyz / max(lightClip.w, 1e-5);

        float2 uv = float2(ndc.x * 0.5 + 0.5, 0.5 - ndc.y * 0.5);
        if (uv.x <= 0.002 || uv.x >= 0.998 || uv.y <= 0.002 || uv.y >= 0.998 || ndc.z <= 0.0 || ndc.z >= 1.0) {
            return 1.0;
        }

        // Smoothly fade shadows out near the outer 18% border of the orthographic shadow box
        float2 edgeDist = min(uv, 1.0 - uv);
        float edgeFade = smoothstep(0.0, 0.18, min(edgeDist.x, edgeDist.y));

        float2 texel = float2(1.0 / float(shadowMap.get_width()), 1.0 / float(shadowMap.get_height()));
        float depthRef = ndc.z - (0.00018 + 0.00055 * (1.0 - ndl));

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

        float radius = 1.65;
        float sum = 0.0;
        for (int i = 0; i < 9; i++) {
            sum += shadowMap.sample_compare(shadowSampler, uv + poisson[i] * texel * radius, depthRef);
        }
        float shadow = sum / 9.0;
        return mix(1.0, shadow, edgeFade);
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
        out.clipPos = float4(positions[vid], 0.9999, 1.0);
        out.ndc = positions[vid];
        return out;
    }

    fragment float4 skyFragment(SkyOut in [[stage_in]], constant RideUniforms& u [[buffer(0)]]) {
        // Reconstruct world-space ray direction from NDC
        float4 farClip = float4(in.ndc.x, in.ndc.y, 1.0, 1.0);
        float4 worldFar = u.invViewProjection * farClip;
        float3 rayDir = normalize(worldFar.xyz / worldFar.w - u.cameraPos.xyz);

        int style = int(round(u.forwardDir.w));
        float h = clamp(rayDir.y, -0.3, 1.0);
        float t = u.cameraPos.w;
        float pFrac = u.zoneColor.w;
        float3 zCol = u.zoneColor.rgb;
        float3 sunD = normalize(u.sunDir.xyz);

        // -----------------------------------------------------------
        // STYLE 0: NEON HORIZON (Synthwave / OutRun Sunset)
        // -----------------------------------------------------------
        if (style == 0) {
            float3 zenith  = float3(0.03, 0.02, 0.11);
            float3 midSky  = float3(0.18, 0.04, 0.30);
            float3 horizon = mix(float3(0.95, 0.18, 0.52), float3(1.0, 0.38, 0.18), clamp((pFrac - 0.7) * 1.2, 0.0, 1.0));

            float3 col = mix(horizon, midSky, smoothstep(-0.02, 0.24, h));
            col = mix(col, zenith, smoothstep(0.18, 0.68, h));

            // Glowing horizon mist band
            float band = exp(-abs(h - 0.01) * 18.0);
            col += float3(1.0, 0.30, 0.60) * band * 0.45;

            // Giant OutRun retro segmented sun framed dramatically over the road ahead
            float3 horizFwd = normalize(float3(u.forwardDir.x, 0.0, u.forwardDir.z));
            float sunElev = max(0.16, u.forwardDir.y + 0.13);
            float3 sunCenter = normalize(horizFwd + float3(0.0, sunElev, 0.0));
            float sunCos = dot(rayDir, sunCenter);
            float sunAngle = acos(clamp(sunCos, -1.0, 1.0));
            float sunRadius = 0.135;

            // Sun halo
            col += float3(1.0, 0.26, 0.55) * exp(-sunAngle * 5.0) * 0.65;

            if (sunAngle < sunRadius) {
                float localY = clamp((rayDir.y - (sunCenter.y - sunRadius)) / (2.0 * sunRadius), 0.0, 1.0);
                float3 sunTop = float3(1.00, 0.95, 0.45);
                float3 sunBot = float3(1.00, 0.16, 0.54);
                float3 sunCol = mix(sunBot, sunTop, localY);

                // Classic horizontal OutRun scanline cutouts in lower 62% of sun
                float cutMask = 1.0;
                if (localY < 0.62) {
                    float stripes = fract(localY * 13.0);
                    float gapWidth = mix(0.46, 0.08, localY / 0.62);
                    cutMask = smoothstep(gapWidth - 0.03, gapWidth + 0.03, stripes);
                }
                float edgeAA = smoothstep(sunRadius, sunRadius - 0.004, sunAngle);
                col = mix(col, sunCol, edgeAA * cutMask);
            }

            // Crisp pinpoint stars in upper night sky
            if (h > 0.12) {
                float2 starGrid = float2(atan2(rayDir.x, -rayDir.z) * 180.0, rayDir.y * 240.0);
                float2 cell = floor(starGrid);
                float2 local = fract(starGrid) - 0.5;
                float rnd = hash12(cell);
                if (rnd > 0.985) {
                    float d = length(local);
                    float star = smoothstep(0.24, 0.04, d);
                    float twinkle = 0.65 + 0.35 * sin(t * 2.5 + rnd * 90.0);
                    col += float3(0.90, 0.95, 1.0) * star * twinkle * smoothstep(0.12, 0.34, h);
                }
            }

            return float4(col, 1.0);
        }

        // -----------------------------------------------------------
        // STYLE 1: LOW-POLY ALPINE (Crisp Mountain Sky + Golden Haze)
        // -----------------------------------------------------------
        if (style == 1) {
            // Subtle atmospheric drama shift as intervals get harder
            float heat = clamp((pFrac - 0.80) * 1.6, 0.0, 1.0);
            float3 zenith  = mix(float3(0.10, 0.34, 0.70), float3(0.13, 0.22, 0.50), heat);
            float3 midSky  = mix(float3(0.36, 0.66, 0.94), float3(0.56, 0.56, 0.80), heat);
            float3 horizon = mix(float3(0.86, 0.93, 0.99), float3(0.99, 0.74, 0.54), heat * 0.80 + 0.12);

            float3 col = mix(horizon, midSky, smoothstep(-0.02, 0.28, h));
            col = mix(col, zenith, smoothstep(0.22, 0.72, h));

            // Alpine sun disc + warm Mie scattering
            float3 horizFwd = normalize(float3(u.forwardDir.x, 0.0, u.forwardDir.z));
            float3 alpineSun = normalize(horizFwd + float3(0.28, 0.32, 0.0));
            float sunDot = max(0.0, dot(rayDir, alpineSun));
            col += float3(1.0, 0.88, 0.68) * pow(sunDot, 10.0) * 0.38;
            col += float3(1.0, 0.98, 0.90) * smoothstep(0.9972, 0.9990, sunDot) * 1.15;

            // Soft horizontal alpine cloud streaks
            if (h > 0.04 && h < 0.45) {
                float2 cloudUV = float2(atan2(rayDir.x, -rayDir.z) * 2.8 + t * 0.008, h * 11.0);
                float wave = sin(cloudUV.x * 2.1 + sin(cloudUV.y * 1.6)) * cos(cloudUV.y * 2.3 + cloudUV.x * 0.7);
                float bandFade = smoothstep(0.04, 0.14, h) * (1.0 - smoothstep(0.24, 0.44, h));
                float cloudMask = smoothstep(0.35, 0.75, wave) * bandFade;
                col = mix(col, float3(0.98, 0.98, 0.99), cloudMask * 0.32);
            }

            return float4(col, 1.0);
        }

        // -----------------------------------------------------------
        // STYLE 2: VECTOR GRID (Retro Wireframe Arcade / Tron)
        // -----------------------------------------------------------
        if (style == 2) {
            float3 zenith  = float3(0.01, 0.02, 0.04);
            float3 horizon = zCol * 0.28 + float3(0.02, 0.08, 0.10);
            float3 col = mix(horizon, zenith, smoothstep(0.0, 0.34, max(0.0, h)));

            // Thin glowing horizon radar line
            float hLine = exp(-abs(h - 0.005) * 90.0);
            col += zCol * hLine * 0.9;

            // Minimalist vector beacon circle framed above the pass ahead
            float3 horizFwd = normalize(float3(u.forwardDir.x, 0.0, u.forwardDir.z));
            float3 sunCenter = normalize(horizFwd + float3(0.0, max(0.17, u.forwardDir.y + 0.14), 0.0));
            float ang = acos(clamp(dot(rayDir, sunCenter), -1.0, 1.0));
            float ring = exp(-abs(ang - 0.105) * 190.0);
            float innerRing = exp(-abs(ang - 0.072) * 210.0);
            col += zCol * (ring * 0.9 + innerRing * 0.4);

            // Crisp pinpoint vector stars
            if (h > 0.08) {
                float2 starGrid = float2(atan2(rayDir.x, -rayDir.z) * 170.0, rayDir.y * 220.0);
                float2 cell = floor(starGrid);
                float2 local = fract(starGrid) - 0.5;
                float rnd = hash12(cell);
                if (rnd > 0.988) {
                    float star = smoothstep(0.22, 0.03, length(local));
                    col += (zCol * 0.6 + 0.4) * star * smoothstep(0.08, 0.24, h);
                }
            }
            return float4(col, 1.0);
        }

        // -----------------------------------------------------------
        // STYLE 3: FOREST VALLEY (Natural Sunlit Sky & Cumulus Clouds)
        // -----------------------------------------------------------
        if (style == 3) {
            float3 zenith  = float3(0.14, 0.40, 0.76);
            float3 midSky  = float3(0.42, 0.68, 0.92);
            float3 horizon = float3(0.84, 0.90, 0.93);

            float3 col = mix(horizon, midSky, smoothstep(-0.02, 0.26, h));
            col = mix(col, zenith, smoothstep(0.20, 0.76, h));

            // Warm sunlit Mie scattering glow around sunD
            float sunDot = max(0.0, dot(rayDir, sunD));
            col += float3(1.0, 0.88, 0.66) * pow(sunDot, 6.0) * 0.28;
            col += float3(1.0, 0.94, 0.80) * pow(sunDot, 36.0) * 0.42;
            col += float3(1.0, 0.99, 0.92) * smoothstep(0.9978, 0.9993, sunDot) * 1.1;

            // Soft layered cumulus clouds projected onto sky dome
            if (h > 0.015) {
                float2 domeUV = rayDir.xz / (h + 0.19) * 0.72 + float2(t * 0.0045, -t * 0.0022);
                float cBase = fbm2(domeUV * 1.15);
                float cDetail = fbm2(domeUV * 2.8 + float2(4.2, -1.7));
                float cloudDensity = smoothstep(0.47, 0.76, cBase * 0.72 + cDetail * 0.36);

                // Sunlit bright tops + soft cool-blue shadowed cloud bases
                float litOffset = fbm2((domeUV + sunD.xz * 0.08) * 1.15);
                float sunShade = clamp(0.55 + (cBase - litOffset) * 2.6 + sunDot * 0.35, 0.0, 1.0);
                float3 cloudDark = float3(0.68, 0.76, 0.86);
                float3 cloudLight = mix(float3(0.98, 0.98, 0.96), float3(1.0, 0.95, 0.84), pow(sunDot, 3.0) * 0.6);
                float3 cloudCol = mix(cloudDark, cloudLight, sunShade);

                float horizonFade = smoothstep(0.015, 0.14, h) * (1.0 - smoothstep(0.65, 0.96, h) * 0.35);
                col = mix(col, cloudCol, cloudDensity * horizonFade * 0.82);
            }

            return float4(col, 1.0);
        }

        // -----------------------------------------------------------
        // STYLE 4: ALPINE HIGH (Crisp High-Altitude Cerulean Sky & Cirrus)
        // -----------------------------------------------------------
        {
            float3 zenith  = float3(0.06, 0.25, 0.64);
            float3 midSky  = float3(0.28, 0.58, 0.90);
            float3 horizon = float3(0.82, 0.91, 0.98);

            float3 col = mix(horizon, midSky, smoothstep(-0.02, 0.24, h));
            col = mix(col, zenith, smoothstep(0.18, 0.72, h));

            // Bright crisp high-altitude alpine sun & clean atmospheric halo
            float sunDot = max(0.0, dot(rayDir, sunD));
            col += float3(1.0, 0.92, 0.76) * pow(sunDot, 7.0) * 0.26;
            col += float3(1.0, 0.96, 0.86) * pow(sunDot, 42.0) * 0.45;
            col += float3(1.0, 0.99, 0.94) * smoothstep(0.9980, 0.9994, sunDot) * 1.25;

            // High-altitude wispy alpine clouds & sculpted fair-weather cumulus
            if (h > 0.02) {
                float2 domeUV = rayDir.xz / (h + 0.22) * 0.65 + float2(t * 0.005, -t * 0.0018);
                float cBase = fbm2(domeUV * 1.05);
                float cWisp = fbm2(float2(domeUV.x * 2.6, domeUV.y * 1.2) + float2(-2.1, 3.4));
                float cloudDensity = smoothstep(0.50, 0.78, cBase * 0.64 + cWisp * 0.40);

                float litOffset = fbm2((domeUV + sunD.xz * 0.07) * 1.05);
                float sunShade = clamp(0.62 + (cBase - litOffset) * 2.4 + sunDot * 0.30, 0.0, 1.0);
                float3 cloudDark = float3(0.72, 0.80, 0.90);
                float3 cloudLight = mix(float3(0.99, 0.99, 1.00), float3(1.0, 0.97, 0.90), pow(sunDot, 3.0) * 0.45);
                float3 cloudCol = mix(cloudDark, cloudLight, sunShade);

                float horizonFade = smoothstep(0.02, 0.14, h) * (1.0 - smoothstep(0.60, 0.95, h) * 0.45);
                col = mix(col, cloudCol, cloudDensity * horizonFade * 0.74);
            }

            return float4(col, 1.0);
        }
    }

    // MARK: - World Geometry Pass

    vertex WorldOut worldVertex(VertexIn in [[stage_in]], constant RideUniforms& u [[buffer(1)]]) {
        WorldOut out;
        // Instantly hide overhead crossbeam section gates when Road Sign mode is active (preserving low roadside rails!)
        if (u.markerParams.x < 0.5 && int(round(in.extra.x)) == 2 && in.extra.y > 1.0) {
            out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
            out.worldPos = float3(0);
            out.worldNormal = float3(0, 1, 0);
            out.color = float4(0);
            out.uv = float2(0);
            out.extra = float4(0);
            out.viewDist = 1e6;
            return out;
        }
        float4 worldPos = u.modelMatrix * float4(in.position, 1.0);
        out.worldPos = worldPos.xyz;
        out.worldNormal = normalize((u.modelMatrix * float4(in.normal, 0.0)).xyz);
        out.clipPos = u.viewProjection * worldPos;
        out.color = in.color;
        out.uv = in.uv;
        out.extra = in.extra;
        out.viewDist = length(worldPos.xyz - u.cameraPos.xyz);
        return out;
    }

    fragment float4 worldFragment(
        WorldOut in [[stage_in]],
        constant RideUniforms& u [[buffer(0)]],
        depth2d<float> shadowMap [[texture(0)]]
    ) {
        int style = int(round(u.forwardDir.w));
        int matID = int(round(in.extra.x));
        float relH = in.extra.y;
        float localPower = in.extra.z;
        float emissive = in.extra.w;
        float t = u.cameraPos.w;
        float3 n = normalize(in.worldNormal);
        float3 sunD = normalize(u.sunDir.xyz);
        float3 activeZoneCol = u.zoneColor.rgb;
        float3 localZoneCol = in.color.rgb;
        float distAlongRoad = in.uv.y;
        float roadU = in.uv.x;
        float cadencePulse = 0.78 + 0.22 * sin(t * (u.rideParams.z / 60.0) * 6.28318);

        float3 col = float3(0.5);

        // ===========================================================
        // STYLE 0: NEON HORIZON (Synthwave / OutRun)
        // ===========================================================
        if (style == 0) {
            float3 fogColor = mix(float3(0.35, 0.06, 0.34), float3(0.65, 0.14, 0.42), clamp((u.zoneColor.w - 0.65) * 1.1, 0.0, 1.0));

            if (matID == 0) {
                // Glossy midnight synthwave road
                col = float3(0.06, 0.04, 0.14);
                float laneGrid = gridLine(distAlongRoad, 8.0, 0.9) * 0.22;
                col += float3(0.28, 0.12, 0.55) * laneGrid;

                // Glowing cyan outer edge lines
                float edgeStripe = smoothstep(0.90, 0.95, abs(roadU)) * (1.0 - smoothstep(0.98, 1.03, abs(roadU)));
                col = mix(col, float3(0.15, 0.95, 1.0) * 1.25, edgeStripe);

                // Dashed neon center line colored by local interval zone
                float centerMask = 1.0 - smoothstep(0.025, 0.05, abs(roadU));
                float dashMask = step(0.42, fract(distAlongRoad / 12.0));
                col = mix(col, localZoneCol * 1.35, centerMask * dashMask);

                // Forward-pointing climb chevrons painted on hard climbs (>= 86% FTP)
                if (localPower > 0.86 && abs(roadU) < 0.72) {
                    float chevCoord = fract((distAlongRoad + abs(roadU) * 4.2) / 14.0 - t * 0.45);
                    float chev = smoothstep(0.0, 0.05, chevCoord) * (1.0 - smoothstep(0.10, 0.16, chevCoord));
                    col += localZoneCol * chev * 0.65;
                }
            } else if (matID == 1) {
                // Dark indigo faceted mountains with crisp magenta/cyan synthwave grid
                float ndl = max(0.12, dot(n, sunD));
                float3 baseMtn = mix(float3(0.06, 0.03, 0.16), float3(0.16, 0.05, 0.28), ndl);
                float gx = gridLine(in.worldPos.x, 12.0, 1.15);
                float gz = gridLine(in.worldPos.z, 12.0, 1.15);
                float grid = max(gx, gz);
                float ridgeGlow = smoothstep(18.0, 55.0, relH);
                float3 gridCol = mix(float3(0.95, 0.18, 0.72), float3(0.15, 0.92, 1.0), ridgeGlow * 0.7);
                col = baseMtn + gridCol * grid * (0.65 + ridgeGlow * 0.45);
            } else if (matID == 2) {
                // Glowing zone-colored summit arches & road rails
                float pulse = 0.85 + 0.15 * sin(t * 4.0 + distAlongRoad * 0.1);
                col = localZoneCol * (1.15 * pulse) + float3(0.20, 0.10, 0.28) * 0.3;
            } else if (matID == 3) {
                // Roadside stylized crystal neon spires
                float ndl = max(0.2, dot(n, sunD));
                col = mix(float3(0.12, 0.05, 0.30), float3(0.18, 0.85, 0.98), emissive * 0.65) * (0.6 + 0.6 * ndl);
                col += float3(0.95, 0.20, 0.72) * smoothstep(2.0, 6.5, relH) * 0.35;
            } else if (matID == 4) {
                // Glowing neon speed bollards
                col = mix(float3(0.12, 0.95, 1.0), localZoneCol, 0.5) * 1.25;
            } else {
                // Cyber cyclist avatar (Neon Horizon)
                float ndl = max(0.18, dot(n, sunD));
                float part = emissive;
                if (part > 0.88) {
                    col = in.color.rgb * 1.45;
                } else if (part > 0.62) {
                    col = mix(in.color.rgb * 0.25, activeZoneCol, 0.88) * (0.72 + 0.55 * ndl) * cadencePulse;
                } else if (part > 0.38) {
                    col = mix(in.color.rgb, float3(0.20, 0.24, 0.36), 0.35) * (0.55 + 0.75 * ndl) + activeZoneCol * 0.14;
                } else if (part > 0.12) {
                    col = in.color.rgb * (0.48 + 0.62 * ndl);
                } else {
                    col = in.color.rgb * (0.55 + 0.65 * ndl) + float3(0.03, 0.04, 0.09);
                }
            }

            float fog = 1.0 - exp(-pow(in.viewDist * 0.0029, 1.45));
            col = mix(col, fogColor, clamp(fog, 0.0, 0.96));
        }

        // ===========================================================
        // STYLE 1: LOW-POLY ALPINE (Crisp Faceted Mountain Pass)
        // ===========================================================
        else if (style == 1) {
            float heat = clamp((u.zoneColor.w - 0.80) * 1.5, 0.0, 1.0);
            float3 fogColor = mix(float3(0.76, 0.86, 0.95), float3(0.95, 0.78, 0.64), heat * 0.75 + 0.1);
            float shadow = sampleShadow(in.worldPos, n, sunD, u.lightViewProjection, shadowMap, (matID == 5) ? 0.045 : ((matID == 1) ? 0.16 : 0.08));
            float ndl = max(0.0, dot(n, sunD)) * shadow;
            float hemi = n.y * 0.5 + 0.5;
            float3 sunLight = mix(float3(1.0, 0.96, 0.88), float3(1.0, 0.82, 0.60), heat);
            float3 skyAmb = mix(float3(0.30, 0.42, 0.56), float3(0.45, 0.62, 0.82), hemi);
            float3 lighting = skyAmb * 0.58 + sunLight * ndl * 0.82;

            if (matID == 0) {
                // Crisp alpine tarmac
                float3 tarmac = (abs(roadU) > 1.0) ? float3(0.48, 0.46, 0.42) : float3(0.20, 0.22, 0.26);
                col = tarmac * lighting;

                // Painted crisp white edge stripes
                float edgeStripe = smoothstep(0.89, 0.93, abs(roadU)) * (1.0 - smoothstep(0.97, 1.01, abs(roadU)));
                col = mix(col, float3(0.96, 0.97, 0.98) * (0.75 + 0.35 * ndl), edgeStripe);

                // Yellow dashed centerline
                float centerMask = 1.0 - smoothstep(0.022, 0.045, abs(roadU));
                float dashMask = step(0.45, fract(distAlongRoad / 11.0));
                col = mix(col, float3(0.98, 0.78, 0.18) * (0.75 + 0.35 * ndl), centerMask * dashMask);

                // Forward-pointing painted road chevrons on steep climbs
                if (localPower > 0.90 && abs(roadU) < 0.6) {
                    float paintCoord = fract((distAlongRoad + abs(roadU) * 3.5) / 18.0);
                    float paint = smoothstep(0.0, 0.04, paintCoord) * (1.0 - smoothstep(0.08, 0.12, paintCoord));
                    col = mix(col, mix(float3(0.96, 0.96, 0.96), localZoneCol, 0.55), paint * 0.42);
                }
                col *= bikeContactAO(roadU, 4.6, distAlongRoad, u.rideParams.x, u.wildlifeParams.z, u.wildlifeParams.w);
            } else if (matID == 1) {
                // Elevation & slope-based faceted alpine biome: meadow -> conifer -> granite -> snow!
                float3 meadow  = float3(0.24, 0.54, 0.26);
                float3 forest  = float3(0.16, 0.38, 0.24);
                float3 granite = float3(0.42, 0.44, 0.48);
                float3 snow    = float3(0.94, 0.96, 0.99);

                float3 albedo = mix(meadow, forest, smoothstep(2.0, 12.0, relH));
                // Steep cliffs show granite rock
                float cliff = smoothstep(0.74, 0.48, n.y);
                albedo = mix(albedo, granite, max(cliff * 0.85, smoothstep(14.0, 26.0, relH)));
                // High peaks get bright crisp alpine snow caps
                float snowLine = smoothstep(24.0, 38.0, relH) * smoothstep(0.32, 0.62, n.y);
                albedo = mix(albedo, snow, snowLine);

                col = albedo * lighting;
            } else if (matID == 2) {
                // Clean painted race gantry arches & low stone/painted guardrails
                if (relH > 2.0) {
                    // Summit gantry arch in crisp race colors
                    col = mix(localZoneCol, float3(1.0), 0.18) * (0.65 + 0.55 * ndl);
                } else {
                    // Clean alpine road curb / guardrail (subtle red/white alternating)
                    float stripe = step(0.5, fract(distAlongRoad / 5.0));
                    float3 curbCol = mix(float3(0.92, 0.93, 0.94), localZoneCol, stripe * 0.75);
                    col = curbCol * (0.62 + 0.48 * ndl);
                }
            } else if (matID == 3) {
                // Stylized low-poly evergreen alpine pines
                float3 pineBase = mix(float3(0.09, 0.30, 0.18), float3(0.16, 0.46, 0.25), emissive);
                col = pineBase * lighting;
            } else if (matID == 4) {
                // Alpine roadside distance posts (white with red/orange reflector cap)
                col = float3(0.95, 0.96, 0.97) * (0.7 + 0.4 * ndl);
            } else {
                // Racing cyclist in crisp team kit (Low-Poly Alpine)
                float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
                float3 halfVec = normalize(sunD + viewDir);
                float wrapNdl = clamp((dot(n, sunD) + 0.30) / 1.30, 0.0, 1.0) * mix(0.28, 1.0, shadow);
                float part = emissive;
                if (part > 0.88) {
                    col = in.color.rgb * 1.25;
                } else if (part > 0.62) {
                    float3 kitCol = mix(in.color.rgb, activeZoneCol, 0.82);
                    col = kitCol * (skyAmb * 0.52 + sunLight * wrapNdl * 0.85);
                } else if (part > 0.38) {
                    float spec = pow(max(0.0, dot(n, halfVec)), 32.0) * 0.28 * shadow;
                    col = in.color.rgb * lighting + sunLight * spec;
                } else if (part > 0.12) {
                    col = in.color.rgb * (skyAmb * 0.48 + sunLight * wrapNdl * 0.84);
                } else {
                    col = in.color.rgb * (skyAmb * 0.50 + sunLight * ndl * 0.78);
                }
            }

            float fog = 1.0 - exp(-pow(in.viewDist * 0.0022, 1.50));
            col = mix(col, fogColor, clamp(fog, 0.0, 0.90));
            // Match exact Low-Poly Alpine sky gradient before farZ so distant peaks never pop at horizon
            float3 rayDir = normalize(in.worldPos - u.cameraPos.xyz);
            float rh = clamp(rayDir.y, -0.3, 1.0);
            float3 skyZ = mix(float3(0.10, 0.34, 0.70), float3(0.13, 0.22, 0.50), heat);
            float3 skyM = mix(float3(0.36, 0.66, 0.94), float3(0.56, 0.56, 0.80), heat);
            float3 skyH = mix(float3(0.86, 0.93, 0.99), float3(0.99, 0.74, 0.54), heat * 0.80 + 0.12);
            float3 exactSky = mix(mix(skyH, skyM, smoothstep(-0.02, 0.28, rh)), skyZ, smoothstep(0.22, 0.72, rh));
            col = mix(col, exactSky, smoothstep(680.0, 1080.0, in.viewDist));
        }

        // ===========================================================
        // STYLE 2: VECTOR GRID (Tron / Battlezone Topographic Arcade)
        // ===========================================================
        else if (style == 2) {
            float3 fogColor = float3(0.01, 0.03, 0.05) + activeZoneCol * 0.08;

            if (matID == 0) {
                col = float3(0.015, 0.025, 0.04);
                float edge = smoothstep(0.92, 0.97, abs(roadU)) * (1.0 - smoothstep(0.99, 1.04, abs(roadU)));
                float center = (1.0 - smoothstep(0.018, 0.038, abs(roadU))) * step(0.5, fract(distAlongRoad / 10.0));
                float crossTicks = gridLine(distAlongRoad, 6.0, 0.85) * 0.35;
                col += activeZoneCol * (edge * 1.4 + center * 1.1 + crossTicks);
            } else if (matID == 1) {
                // Dark obsidian terrain with glowing topographic elevation contours + grid!
                col = float3(0.01, 0.018, 0.03);
                float contour = gridLine(in.worldPos.y, 4.5, 1.15);
                float gx = gridLine(in.worldPos.x, 16.0, 0.9);
                float gz = gridLine(in.worldPos.z, 16.0, 0.9);
                float wire = max(contour * 1.1, max(gx, gz) * 0.45);
                float3 lineCol = mix(float3(0.08, 0.85, 0.72), localZoneCol, smoothstep(8.0, 42.0, relH));
                col += lineCol * wire;
            } else if (matID == 2) {
                col = localZoneCol * 1.3;
            } else if (matID == 3) {
                // Wireframe beacon cones
                float contour = gridLine(in.worldPos.y, 1.5, 1.2);
                col = float3(0.02, 0.05, 0.07) + activeZoneCol * (0.25 + contour * 0.9);
            } else if (matID == 4) {
                col = activeZoneCol * 1.35;
            } else {
                float ndl = max(0.2, dot(n, sunD));
                float part = emissive;
                if (part > 0.88) {
                    col = in.color.rgb * 1.35;
                } else if (part > 0.62) {
                    col = mix(float3(0.85), activeZoneCol, 0.75) * (0.75 + 0.45 * ndl) * cadencePulse;
                } else if (part > 0.38) {
                    col = float3(0.10, 0.16, 0.22) * (0.7 + 0.6 * ndl) + activeZoneCol * 0.28;
                } else {
                    col = float3(0.06, 0.10, 0.14) * (0.65 + 0.6 * ndl) + activeZoneCol * 0.14;
                }
            }

            float fog = 1.0 - exp(-pow(in.viewDist * 0.0031, 1.4));
            col = mix(col, fogColor, clamp(fog, 0.0, 0.96));
        }

        // ===========================================================
        // STYLE 3: FOREST VALLEY (Detailed Natural Woodland & Meadows)
        // ===========================================================
        else if (style == 3) {
            float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
            float3 sunLight = float3(1.00, 0.94, 0.80);
            float3 skyAmb = mix(float3(0.24, 0.30, 0.24), float3(0.42, 0.56, 0.74), n.y * 0.5 + 0.5);
            float shadow = sampleShadow(in.worldPos, n, sunD, u.lightViewProjection, shadowMap, (matID == 0) ? 0.022 : ((matID == 5) ? 0.038 : 0.060));

            // Drifting soft cloud & canopy dappled sunlight across valley
            float dapple = 0.80 + 0.26 * smoothstep(0.32, 0.74, fbm2(in.worldPos.xz * 0.015 + float2(t * 0.035, -t * 0.02)));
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
                float bumpStrength = mix(0.24, 0.52, looseness) * (1.0 - bankT * 0.5);
                float3 gravelN = normalize(n + float3((gC - gX) * bumpStrength, 0.0, (gC - gZ) * bumpStrength));

                // Gentle dappled sunlight + soft roadside shadows + real directional tree/rider shadows
                float treeEdgeShade = smoothstep(0.55, 1.02, abs(roadU)) * (0.12 * fbm2(wp * 0.18));
                float ndl = max(0.0, dot(gravelN, sunD)) * sunVis * (1.0 - treeEdgeShade);
                // Matte mineral finish with just a faint dusty sun sheen on the rolled wheel tracks
                float3 halfVec = normalize(sunD + viewDir);
                float spec = pow(max(0.0, dot(gravelN, halfVec)), 14.0) * (0.025 + 0.035 * trackMask) * (1.0 - bankT) * shadow;
                float contactAO = bikeContactAO(roadU, 4.6, distAlongRoad, u.rideParams.x, u.wildlifeParams.z, u.wildlifeParams.w);
                col = (roadAlbedo * (skyAmb * 0.54 + sunLight * ndl * 0.90) + sunLight * spec) * contactAO;
            } else if (matID == 1) {
                // Hydrology-first geomorphological terrain: river cobble bars, floodplain meadows,
                // mossy tributary gullies, stratified eroded granite cliffs, & alpine snow couloirs!
                float2 wp = in.worldPos.xz;
                float wetness  = clamp(in.color.r, 0.0, 1.0);
                float gully    = clamp(in.color.g, 0.0, 1.0);
                float sediment = clamp(in.color.b, 0.0, 1.0);
                float ridge    = clamp(in.color.a, 0.0, 1.0);

                float macroPatch = fbm2(wp * 0.028);
                float midTuft    = fbm2(wp * 0.24);
                float fineBlade  = fbm2(wp * 2.4);
                float pebbleTex  = vnoise2(wp * 6.8);

                // Perturb terrain normal for organic undulating meadow turf & rocky striations
                float nEps = 0.55;
                float hC = fbm2(wp * 0.30);
                float hX = fbm2((wp + float2(nEps, 0.0)) * 0.30);
                float hZ = fbm2((wp + float2(0.0, nEps)) * 0.30);
                float strataBump = sin(in.worldPos.y * 1.15 + macroPatch * 4.5) * 0.14 * (1.0 - n.y);
                float3 bumpN = normalize(n + float3((hC - hX) * 0.72, strataBump, (hC - hZ) * 0.72));

                // 1. Base meadow & alluvial floodplain turf
                float3 emeraldGrass = float3(0.20, 0.43, 0.14);
                float3 sunlitMeadow = float3(0.36, 0.51, 0.16);
                float3 riparianLush = float3(0.14, 0.36, 0.12);
                float3 meadow = mix(emeraldGrass, sunlitMeadow, smoothstep(0.28, 0.72, macroPatch) * (1.0 - gully * 0.45));
                // Moist tributary gullies and river floodplains grow noticeably deeper, lusher green
                meadow = mix(meadow, riparianLush, clamp(gully * 0.65 + sediment * 0.30, 0.0, 0.78));
                meadow *= (0.82 + 0.36 * fineBlade);

                // Subtle wildflower speckles in gentle valley meadows away from river water
                float distFromRoad = abs(roadU);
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

                // 2. River cobble bars, wet riverbanks & submerged pebble streambeds (driven by hydrology wetness!)
                float3 dryCobble = mix(float3(0.42, 0.40, 0.36), float3(0.56, 0.54, 0.48), pebbleTex);
                float3 wetCobble = mix(float3(0.16, 0.17, 0.16), float3(0.26, 0.25, 0.22), pebbleTex);
                float3 bankStone = mix(dryCobble, wetCobble, smoothstep(0.35, 0.82, wetness));
                float cobbleMask = smoothstep(0.24, 0.76, wetness);
                albedo = mix(albedo, bankStone, cobbleMask * 0.94);

                // 3. Mid-to-high forested slopes: deep mottled conifer-forest canopy floor
                float forestFloorMix = smoothstep(7.0, 26.0, relH) * (1.0 - cobbleMask);
                float canopyMottle = fbm2(wp * 0.13);
                float3 distantForest = mix(float3(0.08, 0.22, 0.11), float3(0.16, 0.34, 0.15), canopyMottle);
                // Shaded tributary ravines read darker and more deeply carved
                distantForest *= (1.0 - gully * 0.24);
                albedo = mix(albedo, distantForest, forestFloorMix * 0.82);

                // 4. Stratified weathered granite & shale cliffs + eroded watershed ridge crests!
                float cliff = smoothstep(0.80, 0.50, n.y);
                float ridgeRock = ridge * smoothstep(14.0, 42.0, relH) * 0.65;
                float rockMask = clamp(max(cliff * 0.94, ridgeRock), 0.0, 0.95);
                float strataBand = sin(in.worldPos.y * 0.58 + fbm2(wp * 0.04) * 5.0) * 0.5 + 0.5;
                float rockGrain = fbm2(wp * 0.26 + float2(in.worldPos.y * 0.22, 0.0));
                float3 darkShale   = float3(0.26, 0.26, 0.27);
                float3 warmGranite = float3(0.50, 0.47, 0.42);
                float3 lichenTint  = float3(0.34, 0.38, 0.30);
                float3 rockCol = mix(darkShale, warmGranite, clamp(rockGrain * 0.68 + strataBand * 0.32, 0.0, 1.0));
                rockCol = mix(rockCol, lichenTint, smoothstep(0.62, 0.84, n.y) * 0.30);
                albedo = mix(albedo, rockCol, rockMask * (1.0 - cobbleMask * 0.5));

                // Talus / scree aprons accumulating below steep cliffs in upper draws
                float screeMask = smoothstep(18.0, 42.0, relH) * sediment * smoothstep(0.85, 0.62, n.y) * 0.48;
                albedo = mix(albedo, dryCobble * 0.85, screeMask);

                // 5. High alpine snow: lingers first inside shaded concave couloirs/gullies & high ledges!
                float couloirSnowBoost = gully * 12.0;
                float snowLine = smoothstep(38.0 - couloirSnowBoost, 62.0 - couloirSnowBoost, relH) * smoothstep(0.42, 0.72, n.y);
                albedo = mix(albedo, float3(0.92, 0.95, 0.98), snowLine * 0.82);

                float ndl = max(0.0, dot(bumpN, sunD)) * sunVis;
                // Subtle ambient occlusion inside carved drainage ravines & gullies
                float valleyAO = 1.0 - gully * 0.16;
                float3 bounce = float3(0.14, 0.18, 0.08) * (1.0 - clamp(bumpN.y, 0.0, 1.0));
                // Wet river cobbles catch a faint damp sun sheen
                float3 halfVec = normalize(sunD + viewDir);
                float wetSpec = pow(max(0.0, dot(bumpN, halfVec)), 28.0) * smoothstep(0.50, 0.92, wetness) * 0.26 * shadow;
                col = albedo * (skyAmb * 0.52 + bounce + sunLight * ndl * 0.92) * valleyAO + sunLight * wetSpec;
            } else if (matID == 6) {
                // Animated strictly-downhill alpine river & cascading mountain creek water!
                // roadU in [-1, 1] across stream, streamD increases strictly DOWNHILL.
                float bankU = abs(roadU);          // 0 = channel center, 1 = submerged shoreline edge
                float streamD = distAlongRoad;     // strictly increasing downhill distance (meters)
                float riffleAmt = clamp(relH, 0.14, 1.0);
                // Real hydraulic velocity profile: center thalweg flows faster than shallow banks (creates natural downstream V-chevrons!)
                float centerBoost = 1.0 - bankU * bankU * 0.42;
                float flowSpeed = mix(2.4, 5.8, riffleAmt);
                float flowCoord = streamD - t * flowSpeed * (0.85 + 0.30 * centerBoost);

                // Dual overlapping strictly-downstream ripple & elongated current-streak fields
                float2 wUV1 = float2(roadU * 3.8 + fbm2(float2(streamD * 0.08, 1.3)) * 0.8, flowCoord * 0.24);
                float2 wUV2 = float2(roadU * 7.2 - 1.9, (streamD - t * flowSpeed * 1.35) * 0.48);
                float r1 = fbm2(wUV1);
                float r2 = vnoise2(wUV2 * 2.0);
                float rX = fbm2(wUV1 + float2(0.16, 0.0)) - r1;
                float rZ = fbm2(wUV1 + float2(0.0, 0.16)) - r1;
                float normalRough = mix(1.35, 2.35, riffleAmt);
                float3 waterN = normalize(float3(rX * normalRough, 1.0, rZ * normalRough + (r2 - 0.5) * (0.28 + 0.35 * riffleAmt)));

                // Schlick Fresnel sky reflection vs deep glacial teal water absorption
                float ndv = max(0.0, dot(waterN, viewDir));
                float fresnel = clamp(0.06 + 0.90 * pow(1.0 - ndv, 4.0), 0.06, 0.94);

                float3 deepWater = float3(0.07, 0.24, 0.30);
                float3 aeratedWater = float3(0.16, 0.42, 0.48); // aerated turquoise whitewater on steeper rapids
                float3 shallowWater = float3(0.22, 0.34, 0.28); // sunlit river pebbles showing through shallows
                float shallowMask = smoothstep(0.54, 0.94, bankU);
                float3 waterBody = mix(mix(deepWater, aeratedWater, smoothstep(0.35, 0.90, riffleAmt) * 0.65), shallowWater, shallowMask);

                float3 reflDir = reflect(-viewDir, waterN);
                float reflSkyT = clamp(reflDir.y * 0.8 + 0.25, 0.0, 1.0);
                float3 skyRefl = mix(float3(0.66, 0.78, 0.88), float3(0.26, 0.50, 0.82), reflSkyT);
                skyRefl = mix(skyRefl, float3(0.16, 0.30, 0.18), smoothstep(0.62, 0.96, bankU) * 0.40);

                col = mix(waterBody, skyRefl, fresnel * mix(0.80, 0.52, riffleAmt));
                col *= mix(0.68, 1.0, shadow);

                // Crisp sparkling sun glints dancing down the current
                float3 halfVec = normalize(sunD + viewDir);
                float sparkle = pow(max(0.0, dot(waterN, halfVec)), 84.0) * 1.35 * sunVis;
                col += sunLight * sparkle;

                // Directional downhill whitewater streaks, shoreline foam & steep cascade ledges
                float streakField = fbm2(float2(roadU * 9.5, flowCoord * 0.16));
                float cascadeSteps = smoothstep(0.55, 0.92, sin(streamD * 0.55 + r1 * 3.2) * 0.5 + 0.5) * smoothstep(0.45, 0.92, riffleAmt);
                float shoreFoam = smoothstep(0.74, 0.96, bankU) * smoothstep(0.42, 0.72, r1 * 0.7 + r2 * 0.3);
                float rapidFoam = smoothstep(0.52, 0.80, streakField * 0.65 + r2 * 0.35) * smoothstep(0.30, 0.95, riffleAmt);
                float foam = clamp(shoreFoam * 0.70 + rapidFoam * 0.78 + cascadeSteps * 0.48, 0.0, 0.92);
                col = mix(col, float3(0.93, 0.96, 0.98) * (0.64 + 0.38 * sunVis), foam);
            } else if (matID == 2) {
                // Natural timber gantry pillars + crisp zone-colored race banner crossbar
                float ndl = max(0.0, dot(n, sunD)) * shadow;
                if (emissive > 0.5) {
                    col = mix(localZoneCol, float3(0.98), 0.12) * (0.55 + 0.60 * ndl);
                } else {
                    float woodGrain = vnoise2(float2(in.worldPos.x * 4.0 + in.worldPos.z * 4.0, in.worldPos.y * 2.5));
                    float3 timber = mix(float3(0.24, 0.16, 0.10), float3(0.36, 0.24, 0.15), woodGrain);
                    col = timber * (skyAmb * 0.55 + sunLight * ndl * 0.82);
                }
            } else if (matID == 4) {
                // Weathered cedar roadside trail posts with subtle white reflector top band
                float ndl = max(0.0, dot(n, sunD)) * shadow;
                float3 cedar = float3(0.35, 0.24, 0.15);
                float capBand = smoothstep(0.72, 0.82, relH) * (1.0 - smoothstep(0.90, 0.96, relH));
                float3 postCol = mix(cedar, float3(0.94, 0.93, 0.88), capBand);
                col = postCol * (skyAmb * 0.58 + sunLight * ndl * 0.82);
            } else {
                // Natural sunlit human cyclist & gravel bike (Forest Valley)
                float riderShadow = mix(0.26, 1.0, shadow);
                float ndl = max(0.0, dot(n, sunD)) * dapple * riderShadow;
                float wrapNdl = clamp((dot(n, sunD) + 0.34) / 1.34, 0.0, 1.0) * dapple * riderShadow;
                float3 halfVec = normalize(sunD + viewDir);
                float part = emissive;

                if (part > 0.88) {
                    // Bright red LED taillight
                    col = in.color.rgb * 1.30;
                } else if (part > 0.62) {
                    // Technical cycling jersey colored by active training zone with natural fabric weave sheen
                    float3 kitCol = mix(in.color.rgb * 0.85, activeZoneCol, 0.78);
                    float rim = pow(1.0 - max(0.0, dot(n, viewDir)), 3.0) * 0.12;
                    col = kitCol * (skyAmb * 0.56 + sunLight * wrapNdl * 0.88) + skyAmb * rim;
                } else if (part > 0.38) {
                    // Gloss helmet shell, painted bike frame, metallic rims & shoes
                    float spec = pow(max(0.0, dot(n, halfVec)), 36.0) * 0.34 * dapple * shadow;
                    col = in.color.rgb * (skyAmb * 0.52 + sunLight * ndl * 0.86) + sunLight * spec;
                } else if (part > 0.12) {
                    // Natural warm human skin (soft wrap shading + faint warm subsurface scatter)
                    float3 warmSub = float3(0.14, 0.05, 0.03) * (1.0 - wrapNdl) * 0.45;
                    col = in.color.rgb * (skyAmb * 0.50 + warmSub + sunLight * wrapNdl * 0.88);
                } else {
                    // Matte bib shorts, rubber tires, saddle, gloves, bar tape
                    float spec = pow(max(0.0, dot(n, halfVec)), 14.0) * 0.05 * dapple * shadow;
                    col = in.color.rgb * (skyAmb * 0.54 + sunLight * ndl * 0.84) + sunLight * spec;
                }
            }

            col = naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
        }

        // ===========================================================
        // STYLE 4: ALPINE HIGH (Realistic High-Alpine Pass, Tarns & Stone Bridges)
        // ===========================================================
        else {
            float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
            float3 sunLight = float3(1.00, 0.97, 0.90);
            float3 skyAmb = mix(float3(0.24, 0.31, 0.38), float3(0.42, 0.60, 0.84), n.y * 0.5 + 0.5);
            float shadow = sampleShadow(in.worldPos, n, sunD, u.lightViewProjection, shadowMap, (matID == 0) ? 0.022 : ((matID == 5) ? 0.038 : 0.060));
            float cloudShadow = 0.88 + 0.16 * smoothstep(0.30, 0.72, fbm2(in.worldPos.xz * 0.011 + float2(t * 0.025, -t * 0.015)));
            float sunVis = cloudShadow * shadow;

            if (matID == 0) {
                // Realistic weathered high-alpine pass asphalt (no border blocks, no center striping!)
                float2 wp = in.worldPos.xz;
                float isBridgeDeck = step(0.5, emissive);
                float macroPatch = fbm2(wp * 0.09);
                float medTex = fbm2(wp * 1.15);
                float fineAgg = vnoise2(wp * 14.5);
                float microGrit = vnoise2(wp * 34.0);

                // Subtle organic dual tire-wear lanes + weathered mineral tarmac variation
                float uAbs = abs(roadU);
                float wheelWear = exp(-pow((uAbs - 0.38) * 4.5, 2.0));
                float centerCrown = exp(-pow(uAbs * 4.8, 2.0));

                float3 weatheredTarmac = float3(0.27, 0.28, 0.30);
                float3 wornTrack       = float3(0.21, 0.22, 0.24);
                float3 sunBleached     = float3(0.35, 0.36, 0.37);
                float3 graniteFleck    = float3(0.56, 0.56, 0.54);

                float3 asphalt = mix(weatheredTarmac, wornTrack, wheelWear * 0.65);
                asphalt = mix(asphalt, sunBleached, centerCrown * 0.25 + macroPatch * 0.22);
                asphalt += ((fineAgg - 0.5) * 0.58 + (microGrit - 0.5) * 0.42) * 0.085;

                // Subtle quartz / crushed granite aggregate glints embedded in alpine tarmac
                float fleck = smoothstep(0.80, 0.94, fineAgg);
                asphalt = mix(asphalt, graniteFleck, fleck * 0.20);

                // Subtle weathered tar-sealed alpine frost cracks (rare, crisp, natural)
                float crackWave = sin(distAlongRoad * 0.22 + fbm2(wp * 0.35) * 7.5);
                float crackMask = (1.0 - smoothstep(0.0, 0.045, abs(crackWave))) * smoothstep(0.58, 0.78, macroPatch) * (1.0 - isBridgeDeck * 0.6);
                asphalt = mix(asphalt, float3(0.11, 0.11, 0.12), crackMask * 0.55);

                // Organic slightly weathered asphalt edge into crushed-granite gravel shoulder & alpine turf
                float edgeJitter = (fbm2(wp * 0.85) - 0.5) * 0.10;
                float uEdge = uAbs + edgeJitter * (1.0 - isBridgeDeck);
                float shoulderT = smoothstep(0.91, 1.06, uEdge) * (1.0 - isBridgeDeck);
                float grassT = smoothstep(1.04, 1.28, uEdge) * (1.0 - isBridgeDeck);
                float3 graniteGravel = float3(0.50, 0.49, 0.45) + (fineAgg - 0.5) * 0.14;
                float3 vergeTurf = mix(float3(0.22, 0.44, 0.16), float3(0.34, 0.50, 0.18), macroPatch);
                float3 shoulderCol = mix(graniteGravel, vergeTurf, grassT * (0.65 + 0.35 * medTex));
                float3 roadAlbedo = mix(asphalt, shoulderCol, shoulderT);

                // Fine mineral asphalt bump normal
                float bEps = 0.08;
                float gC = fineAgg * 0.6 + medTex * 0.4;
                float gX = vnoise2((wp + float2(bEps, 0.0)) * 14.5) * 0.6 + fbm2((wp + float2(bEps, 0.0)) * 1.15) * 0.4;
                float gZ = vnoise2((wp + float2(0.0, bEps)) * 14.5) * 0.6 + fbm2((wp + float2(0.0, bEps)) * 1.15) * 0.4;
                float bumpStr = mix(0.24, 0.42, shoulderT);
                float3 roadN = normalize(n + float3((gC - gX) * bumpStr, 0.0, (gC - gZ) * bumpStr));

                float ndl = max(0.0, dot(roadN, sunD)) * sunVis;
                float3 halfVec = normalize(sunD + viewDir);
                // Smooth polished tire lanes catch crisp alpine sunlight sheen (muted cleanly inside tree/bridge/rider shadows)
                float spec = pow(max(0.0, dot(roadN, halfVec)), 28.0) * (0.045 + 0.075 * wheelWear) * (1.0 - shoulderT) * shadow;
                float contactAO = bikeContactAO(roadU, 4.35, distAlongRoad, u.rideParams.x, u.wildlifeParams.z, u.wildlifeParams.w);
                col = (roadAlbedo * (skyAmb * 0.62 + sunLight * ndl * 0.90) + sunLight * spec) * contactAO;
            } else if (matID == 1) {
                // Smooth High-Alpine Terrain: sunlit alpine meadows -> sub-alpine turf -> weathered granite cliffs -> luminous snow peaks!
                float2 wp = in.worldPos.xz;
                float wetness  = clamp(in.color.r, 0.0, 1.0);
                float gully    = clamp(in.color.g, 0.0, 1.0);
                float sediment = clamp(in.color.b, 0.0, 1.0);
                float ridge    = clamp(in.color.a, 0.0, 1.0);

                float macroPatch = fbm2(wp * 0.025);
                float fineTurf   = fbm2(wp * 2.2);
                float pebbleTex  = vnoise2(wp * 7.2);

                // Micro-relief normal perturbation for organic meadow turf & rocky alpine strata
                float nEps = 0.50;
                float hC = fbm2(wp * 0.28);
                float hX = fbm2((wp + float2(nEps, 0.0)) * 0.28);
                float hZ = fbm2((wp + float2(0.0, nEps)) * 0.28);
                float strataBump = sin(in.worldPos.y * 0.95 + macroPatch * 4.0) * 0.18 * (1.0 - n.y);
                float3 bumpN = normalize(n + float3((hC - hX) * 0.68, strataBump, (hC - hZ) * 0.68));

                // 1. Vibrant sunlit alpine pasture & meadow turf
                float3 lushMeadow   = float3(0.22, 0.47, 0.17);
                float3 warmAlpine   = float3(0.38, 0.53, 0.20);
                float3 deepPasture  = float3(0.15, 0.36, 0.16);
                float3 meadow = mix(lushMeadow, warmAlpine, smoothstep(0.30, 0.74, macroPatch));
                meadow = mix(meadow, deepPasture, clamp(gully * 0.50 + smoothstep(6.0, 18.0, relH) * 0.55, 0.0, 0.80));
                meadow *= (0.84 + 0.32 * fineTurf);

                // Sweeping distant wildflower & lupine color washes on sunlit meadows + crisp close-up alpine flower flecks!
                float distFromRoad = abs(roadU);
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

                // 2. Glacial cobble shorelines & rocky streambeds around tarns and bridges
                float3 dryCobble = mix(float3(0.50, 0.49, 0.46), float3(0.64, 0.63, 0.59), pebbleTex);
                float3 wetCobble = mix(float3(0.20, 0.22, 0.23), float3(0.32, 0.33, 0.31), pebbleTex);
                float3 bankStone = mix(dryCobble, wetCobble, smoothstep(0.32, 0.82, wetness));
                float cobbleMask = smoothstep(0.22, 0.74, wetness);
                albedo = mix(albedo, bankStone, cobbleMask * 0.94);

                // 3. Dramatic stratified alpine granite & gneiss cliffs (faithful to Low-Poly Alpine's bold peaks!)
                float cliff = smoothstep(0.82, 0.52, n.y);
                float elevRock = smoothstep(14.0, 27.0, relH) * 0.85;
                float rockMask = clamp(max(cliff * 0.95, max(elevRock, ridge * smoothstep(10.0, 26.0, relH) * 0.78)), 0.0, 0.96);
                float strata = sin(in.worldPos.y * 0.62 + fbm2(wp * 0.045) * 4.5) * 0.5 + 0.5;
                float rockGrain = fbm2(wp * 0.24 + float2(in.worldPos.y * 0.20, 0.0));
                float3 darkGneiss   = float3(0.28, 0.30, 0.34);
                float3 paleGranite  = float3(0.58, 0.58, 0.57);
                float3 alpineLichen = float3(0.38, 0.42, 0.34);
                float3 rockCol = mix(darkGneiss, paleGranite, clamp(rockGrain * 0.65 + strata * 0.35, 0.0, 1.0));
                rockCol = mix(rockCol, alpineLichen, smoothstep(0.65, 0.86, n.y) * 0.26);
                albedo = mix(albedo, rockCol, rockMask * (1.0 - cobbleMask * 0.45));

                // Glacial scree / talus aprons along upper gullies
                float screeMask = smoothstep(15.0, 32.0, relH) * sediment * smoothstep(0.86, 0.60, n.y) * 0.45;
                albedo = mix(albedo, dryCobble * 0.90, screeMask);

                // 4. Crisp luminous alpine snowfields & snow-capped peaks (matching Low-Poly Alpine's iconic snowline!)
                float couloirBoost = gully * 8.0;
                float snowNoise = (fbm2(wp * 0.06) - 0.5) * 5.5;
                float snowLine = smoothstep(18.5 - couloirBoost + snowNoise, 32.5 - couloirBoost + snowNoise, relH)
                               * smoothstep(0.30, 0.64, n.y);
                float3 snowAlbedo = float3(0.95, 0.97, 1.00);
                albedo = mix(albedo, snowAlbedo, snowLine * 0.94);

                float ndl = max(0.0, dot(bumpN, sunD)) * sunVis;
                float valleyAO = 1.0 - gully * 0.14;
                float3 halfVec = normalize(sunD + viewDir);
                float wetSpec = pow(max(0.0, dot(bumpN, halfVec)), 32.0) * smoothstep(0.48, 0.90, wetness) * 0.28 * shadow;
                float snowGlint = pow(max(0.0, dot(bumpN, halfVec)), 48.0) * snowLine * (0.14 + 0.18 * vnoise2(wp * 18.0)) * shadow;
                // Cool glacial sky fill in shadows makes alpine snow & granite pop realistically
                float3 shadowAmb = mix(skyAmb * 0.60, float3(0.48, 0.66, 0.90) * 0.66, snowLine);
                col = albedo * (shadowAmb + sunLight * ndl * 0.92) * valleyAO + sunLight * (wetSpec + snowGlint);
            } else if (matID == 6) {
                // Alpine Glacial Water: crystal turquoise tarns (emissive > 0.5) OR rushing downhill meltwater streams!
                float isLake = step(0.5, emissive);
                float3 halfVec = normalize(sunD + viewDir);

                if (isLake > 0.5) {
                    // Mirror-calm turquoise glacial tarn with gentle wind ripples & crisp mountain-sky Fresnel reflections
                    float2 wp = in.worldPos.xz;
                    float radialU = clamp(abs(roadU), 0.0, 1.0);
                    float w1 = fbm2(wp * 0.22 + float2(t * 0.16, -t * 0.11));
                    float w2 = vnoise2(wp * 0.85 - float2(t * 0.24, t * 0.18));
                    float rX = fbm2(wp * 0.22 + float2(0.18 + t * 0.16, -t * 0.11)) - w1;
                    float rZ = fbm2(wp * 0.22 + float2(t * 0.16, 0.18 - t * 0.11)) - w1;
                    float3 lakeN = normalize(float3(rX * 0.55, 1.0, rZ * 0.55 + (w2 - 0.5) * 0.08));

                    float ndv = max(0.0, dot(lakeN, viewDir));
                    float fresnel = clamp(0.08 + 0.90 * pow(1.0 - ndv, 4.2), 0.08, 0.95);

                    // Iconic glacier-flour alpine lake palette: deep sapphire center -> vivid turquoise mid -> pale pebble shallows
                    float3 deepGlacier  = float3(0.05, 0.26, 0.42);
                    float3 midTurquoise = float3(0.10, 0.46, 0.56);
                    float3 shoreShallow = float3(0.32, 0.48, 0.45);
                    float3 waterBody = mix(deepGlacier, midTurquoise, smoothstep(0.15, 0.72, radialU));
                    waterBody = mix(waterBody, shoreShallow, smoothstep(0.70, 0.96, radialU));

                    float3 reflDir = reflect(-viewDir, lakeN);
                    float reflT = clamp(reflDir.y * 0.85 + 0.20, 0.0, 1.0);
                    float3 skyRefl = mix(float3(0.76, 0.88, 0.98), float3(0.16, 0.42, 0.82), reflT);
                    // Faint reflected snow-peak glint along the water horizon
                    float peakRefl = smoothstep(0.04, 0.18, reflDir.y) * (1.0 - smoothstep(0.18, 0.36, reflDir.y));
                    skyRefl = mix(skyRefl, float3(0.88, 0.93, 0.98), peakRefl * 0.30);

                    col = mix(waterBody, skyRefl, fresnel * 0.82);
                    col *= mix(0.72, 1.0, shadow);
                    float sparkle = pow(max(0.0, dot(lakeN, halfVec)), 120.0) * 1.45 * sunVis;
                    col += sunLight * sparkle;

                    float shoreFoam = smoothstep(0.84, 0.98, radialU) * smoothstep(0.45, 0.75, w1 * 0.65 + w2 * 0.35);
                    col = mix(col, float3(0.93, 0.97, 0.99) * mix(0.74, 1.0, shadow), shoreFoam * 0.45);
                } else {
                    // Strictly-downhill alpine meltwater stream rushing through granite gorges & under stone bridges!
                    float bankU = abs(roadU);
                    float streamD = distAlongRoad;
                    float riffleAmt = clamp(relH, 0.22, 1.0);
                    float centerBoost = 1.0 - bankU * bankU * 0.42;
                    float flowSpeed = mix(2.8, 6.2, riffleAmt);
                    float flowCoord = streamD - t * flowSpeed * (0.85 + 0.30 * centerBoost);

                    float2 wUV1 = float2(roadU * 4.0 + fbm2(float2(streamD * 0.09, 1.3)) * 0.75, flowCoord * 0.26);
                    float2 wUV2 = float2(roadU * 7.6 - 1.9, (streamD - t * flowSpeed * 1.38) * 0.50);
                    float r1 = fbm2(wUV1);
                    float r2 = vnoise2(wUV2 * 2.0);
                    float rX = fbm2(wUV1 + float2(0.16, 0.0)) - r1;
                    float rZ = fbm2(wUV1 + float2(0.0, 0.16)) - r1;
                    float normalRough = mix(1.45, 2.40, riffleAmt);
                    float3 waterN = normalize(float3(rX * normalRough, 1.0, rZ * normalRough + (r2 - 0.5) * (0.30 + 0.36 * riffleAmt)));

                    float ndv = max(0.0, dot(waterN, viewDir));
                    float fresnel = clamp(0.06 + 0.90 * pow(1.0 - ndv, 4.0), 0.06, 0.94);

                    float3 deepGlacial  = float3(0.06, 0.28, 0.40);
                    float3 aeratedCyan  = float3(0.18, 0.49, 0.58);
                    float3 shallowRock  = float3(0.28, 0.40, 0.38);
                    float3 waterBody = mix(mix(deepGlacial, aeratedCyan, smoothstep(0.32, 0.90, riffleAmt) * 0.72), shallowRock, smoothstep(0.56, 0.94, bankU));

                    float3 reflDir = reflect(-viewDir, waterN);
                    float reflT = clamp(reflDir.y * 0.8 + 0.25, 0.0, 1.0);
                    float3 skyRefl = mix(float3(0.72, 0.86, 0.96), float3(0.22, 0.48, 0.84), reflT);
                    col = mix(waterBody, skyRefl, fresnel * mix(0.76, 0.48, riffleAmt));
                    col *= mix(0.64, 1.0, shadow);

                    float sparkle = pow(max(0.0, dot(waterN, halfVec)), 90.0) * 1.40 * sunVis;
                    col += sunLight * sparkle;

                    float streakField = fbm2(float2(roadU * 9.5, flowCoord * 0.17));
                    float cascadeSteps = smoothstep(0.55, 0.92, sin(streamD * 0.58 + r1 * 3.0) * 0.5 + 0.5) * smoothstep(0.42, 0.92, riffleAmt);
                    float shoreFoam = smoothstep(0.72, 0.96, bankU) * smoothstep(0.40, 0.72, r1 * 0.7 + r2 * 0.3);
                    float rapidFoam = smoothstep(0.50, 0.80, streakField * 0.65 + r2 * 0.35) * smoothstep(0.28, 0.95, riffleAmt);
                    float foam = clamp(shoreFoam * 0.72 + rapidFoam * 0.80 + cascadeSteps * 0.50, 0.0, 0.94);
                    col = mix(col, float3(0.94, 0.97, 1.00) * (0.64 + 0.38 * sunVis), foam);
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

                // Darken underside arch barrel vault for realistic ambient occlusion over the stream
                float vaultAO = (n.y < -0.3) ? 0.60 : 1.0;
                float wrapStoneNdl = clamp((dot(n, sunD) + 0.22) / 1.22, 0.0, 1.0) * sunVis;
                float3 halfVec = normalize(sunD + viewDir);
                float spec = pow(max(0.0, dot(n, halfVec)), 18.0) * 0.09 * (1.0 - mortarMask) * shadow;
                col = finalStone * (skyAmb * 0.58 + sunLight * wrapStoneNdl * 0.92) * vaultAO + sunLight * spec;
            } else if (matID == 2) {
                // Clean weathered alpine timber gantry pillars + crisp zone banner crossbar
                float ndl = max(0.0, dot(n, sunD)) * shadow;
                if (emissive > 0.5) {
                    col = mix(localZoneCol, float3(0.98), 0.15) * (0.58 + 0.56 * ndl);
                } else {
                    float woodGrain = vnoise2(float2(in.worldPos.x * 4.0 + in.worldPos.z * 4.0, in.worldPos.y * 2.5));
                    float3 timber = mix(float3(0.32, 0.24, 0.17), float3(0.46, 0.36, 0.26), woodGrain);
                    col = timber * (skyAmb * 0.56 + sunLight * ndl * 0.84);
                }
            } else {
                // Crisp high-altitude sunlit human cyclist & road bike (Alpine High)
                float riderShadow = mix(0.28, 1.0, shadow);
                float ndl = max(0.0, dot(n, sunD)) * cloudShadow * riderShadow;
                float wrapNdl = clamp((dot(n, sunD) + 0.32) / 1.32, 0.0, 1.0) * cloudShadow * riderShadow;
                float3 halfVec = normalize(sunD + viewDir);
                float part = emissive;

                if (part > 0.88) {
                    col = in.color.rgb * 1.30;
                } else if (part > 0.62) {
                    float3 kitCol = mix(in.color.rgb * 0.85, activeZoneCol, 0.80);
                    float rim = pow(1.0 - max(0.0, dot(n, viewDir)), 3.0) * 0.14;
                    col = kitCol * (skyAmb * 0.56 + sunLight * wrapNdl * 0.90) + skyAmb * rim;
                } else if (part > 0.38) {
                    float spec = pow(max(0.0, dot(n, halfVec)), 40.0) * 0.38 * cloudShadow * shadow;
                    col = in.color.rgb * (skyAmb * 0.52 + sunLight * ndl * 0.88) + sunLight * spec;
                } else if (part > 0.12) {
                    float3 warmSub = float3(0.14, 0.05, 0.03) * (1.0 - wrapNdl) * 0.42;
                    col = in.color.rgb * (skyAmb * 0.52 + warmSub + sunLight * wrapNdl * 0.90);
                } else {
                    float spec = pow(max(0.0, dot(n, halfVec)), 16.0) * 0.06 * cloudShadow * shadow;
                    col = in.color.rgb * (skyAmb * 0.54 + sunLight * ndl * 0.86) + sunLight * spec;
                }
            }

            col = alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
        }

        return float4(col, 1.0);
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
        float3 rotPos = float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c);
        float3 rotNorm = normalize(float3(in.normal.x * c - in.normal.z * s, in.normal.y, in.normal.x * s + in.normal.z * c));

        float3 worldPos = instPos + rotPos;
        int matID = int(round(in.extra.x));
        float t = u.cameraPos.w;

        // Smooth distance-based fade computed from exact course-ahead distance (matches CPU draw window!)
        // Guarantees every tree, fern & grass tuft dissolves from 0% -> 100% smoothly well before culling — ZERO popping!
        float aheadDist = inst.params.w - u.rideParams.x;
        float distFade = 1.0;
        if (matID == 11) {
            distFade = 1.0 - smoothstep(95.0, 175.0, aheadDist);
            // Gently nestle distant grass tips into the matching green meadow turf as they dissolve
            float grassYScale = mix(0.32, 1.0, distFade);
            worldPos.y = instPos.y + rotPos.y * grassYScale;
        } else if (matID == 12 || matID == 13) {
            // Sweeping lupine spires & wildflower patches stay vivid across distant meadows and dissolve smoothly
            distFade = 1.0 - smoothstep(145.0, 245.0, aheadDist);
            float flwYScale = mix(0.55, 1.0, distFade);
            worldPos.y = instPos.y + rotPos.y * flwYScale;
        } else if (matID == 10) {
            distFade = 1.0 - smoothstep(135.0, 230.0, aheadDist);
        } else {
            // Trees (conifers, broadleaves, birches, trunks) stay full height (NO sprouting!) and dissolve softly in mist
            distFade = 1.0 - smoothstep(460.0, 665.0, aheadDist);
        }

        // Organic multi-frequency wind breeze animation
        if (matID == 11 || matID == 12 || matID == 13) {
            // Grass blades, tall lupine spires & meadow wildflowers: roots pinned (extra.y == 0), tops nod in the breeze!
            float tipFactor = pow(clamp(in.extra.y, 0.0, 1.0), (matID == 11) ? 1.55 : 1.45);
            float gust = sin(t * 2.1 + worldPos.x * 0.24 + worldPos.z * 0.19 + phase)
                       + 0.42 * sin(t * 4.5 + worldPos.x * 0.65 - worldPos.z * 0.48);
            float baseAmp = (matID == 12) ? 0.11 : ((matID == 13) ? 0.12 : 0.14);
            float swayAmp = baseAmp * scale * tipFactor * distFade;
            worldPos.x += gust * swayAmp;
            worldPos.z += gust * swayAmp * 0.55;
            worldPos.y -= abs(gust) * swayAmp * 0.16;
        } else if (matID == 10) {
            // Woodland ferns: gentle frond flutter
            float tipFactor = clamp(in.extra.w, 0.0, 1.0);
            float gust = sin(t * 1.8 + worldPos.x * 0.20 + phase);
            worldPos.x += gust * 0.07 * scale * tipFactor;
            worldPos.y += cos(t * 2.3 + phase) * 0.03 * scale * tipFactor;
        } else if (matID == 7 || matID == 8) {
            // Tree boughs & leafy crowns: subtle breathing canopy sway
            float swayW = clamp(in.extra.y * in.extra.w, 0.0, 1.0);
            float breeze = sin(t * 1.15 + instPos.x * 0.09 + instPos.z * 0.07 + phase)
                         + 0.35 * sin(t * 2.6 + worldPos.y * 0.7 + phase);
            worldPos.x += breeze * 0.09 * scale * swayW;
            worldPos.z += breeze * 0.05 * scale * swayW;
        }

        NatureOut out;
        out.worldPos = worldPos;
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

    // Pointed organic serrated leaf signed-distance helper in local leaf space
    float singleLeafSDF(float2 p, float2 center, float angle, float size) {
        float2 d = p - center;
        float ca = cos(angle);
        float sa = sin(angle);
        float2 q = float2(d.x * ca + d.y * sa, -d.x * sa + d.y * ca) / size;
        // Taper gracefully into a pointed leaf tip (+y) and narrow base (-y)
        float pinch = clamp(1.0 - max(0.0, q.y) * 0.52 - max(0.0, -q.y) * 0.30, 0.24, 1.0);
        float serrate = sin(q.y * 16.0) * 0.045;
        float2 s = float2(q.x * 1.55 / pinch, q.y * 0.92);
        return (length(s) - 0.88 - serrate) * size;
    }

    // Evaluates a lush 9-leaf twig spray in UV [0..1]^2; returns alpha coverage [0..1]
    float evalLeafSpray(float2 uv, thread float& leafShade, thread float& veinMask, thread float& isTwig) {
        // 9 overlapping leaves radiating along an organic twig spray
        const float2 centers[9] = {
            float2(0.50, 0.80), // terminal tip leaf
            float2(0.28, 0.67), // upper-left
            float2(0.72, 0.66), // upper-right
            float2(0.22, 0.45), // mid-left
            float2(0.78, 0.44), // mid-right
            float2(0.50, 0.53), // center fill leaf
            float2(0.32, 0.25), // lower-left
            float2(0.68, 0.24), // lower-right
            float2(0.50, 0.28)  // lower-center fill
        };
        const float angles[9] = {
             0.05,  0.62, -0.64,  1.02, -1.04, -0.14,  0.82, -0.80,  0.18
        };
        const float sizes[9] = {
            0.20, 0.19, 0.19, 0.20, 0.20, 0.21, 0.18, 0.18, 0.17
        };
        const float shades[9] = {
            1.14, 0.96, 1.06, 0.88, 1.02, 1.08, 0.82, 0.92, 0.86
        };

        float minD = 10.0;
        leafShade = 1.0;
        veinMask = 0.0;
        isTwig = 0.0;

        for (int i = 0; i < 9; i++) {
            float ld = singleLeafSDF(uv, centers[i], angles[i], sizes[i]);
            if (ld < minD) {
                minD = ld;
                leafShade = shades[i];
                // Midrib vein highlight down the center of the winning leaf
                float2 dv = uv - centers[i];
                float ca = cos(angles[i]);
                float sa = sin(angles[i]);
                float lx = abs(dv.x * ca + dv.y * sa);
                veinMask = 1.0 - smoothstep(0.005, 0.022, lx);
            }
        }

        // Thin central woody twig connecting the leaves
        float twigDist = abs(uv.x - 0.50 - sin(uv.y * 5.0) * 0.02);
        if (uv.y > 0.04 && uv.y < 0.72 && twigDist < 0.018 && minD > 0.0) {
            minD = min(minD, twigDist - 0.015);
            isTwig = 1.0;
        }

        return smoothstep(0.024, -0.018, minD);
    }

    fragment float4 natureFragment(
        NatureOut in [[stage_in]],
        constant RideUniforms& u [[buffer(0)]],
        depth2d<float> shadowMap [[texture(0)]]
    ) {
        int style = int(round(u.forwardDir.w));
        bool isAlpine = (style == 4);
        int matID = int(round(in.extra.x));
        float hNorm = clamp(in.extra.y, 0.0, 1.0);
        float ao = clamp(in.extra.z, 0.2, 1.15);
        float flagW = in.extra.w;
        float t = u.cameraPos.w;

        float3 n = normalize(in.worldNormal);
        float3 sunD = normalize(u.sunDir.xyz);
        float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
        float3 sunLight = isAlpine ? float3(1.00, 0.97, 0.90) : float3(1.00, 0.94, 0.80);
        float3 skyAmb = isAlpine
            ? mix(float3(0.22, 0.28, 0.34), float3(0.42, 0.62, 0.86), n.y * 0.5 + 0.5)
            : mix(float3(0.18, 0.24, 0.20), float3(0.42, 0.58, 0.76), n.y * 0.5 + 0.5);
        float dapple = isAlpine
            ? (0.90 + 0.14 * smoothstep(0.30, 0.72, fbm2(in.worldPos.xz * 0.011 + float2(t * 0.025, -t * 0.015))))
            : (0.84 + 0.22 * smoothstep(0.32, 0.72, fbm2(in.worldPos.xz * 0.015 + float2(t * 0.035, -t * 0.02))));
        // Foliage gets softer normal-offset shadow lookup so translucent leaves/needles never self-shadow harshly
        float shadowNormOff = (matID == 11 || matID == 12 || matID == 13) ? 0.06 : 0.18;
        float rawShadow = sampleShadow(in.worldPos, (matID == 11 || matID == 12 || matID == 13) ? float3(0, 1, 0) : n, sunD, u.lightViewProjection, shadowMap, shadowNormOff);
        // Translucent foliage transmits soft scattered sunlight even inside canopy shade; grass receives full crisp tree shadows!
        float foliageShadow = (matID == 11 || matID == 6 || matID == 9) ? rawShadow : mix(0.36, 1.0, rawShadow);
        float sunVis = dapple * foliageShadow;

        float3 col = in.color.rgb;
        float alpha = 1.0;

        if (matID == 6) {
            // Furrowed dark cedar / oak bark with mossy lower roots
            float furrow = fbm2(float2(in.uv.x * 16.0, in.localPos.y * 2.2));
            float fineBark = vnoise2(float2(in.uv.x * 38.0, in.localPos.y * 8.0));
            float3 darkBark = float3(0.18, 0.12, 0.08);
            float3 warmBark = float3(0.36, 0.25, 0.16);
            float3 bark = mix(darkBark, warmBark, furrow * 0.75 + fineBark * 0.25);
            float mossMask = (1.0 - smoothstep(0.0, 1.6, in.localPos.y)) * smoothstep(0.35, 0.72, furrow);
            bark = mix(bark, float3(0.16, 0.28, 0.12), mossMask * 0.65);

            float ndl = max(0.0, dot(n, sunD)) * sunVis;
            float baseAO = smoothstep(-0.3, 1.4, in.localPos.y) * 0.45 + 0.55;
            col = bark * (skyAmb * 0.52 + sunLight * ndl * 0.84) * baseAO;
        } else if (matID == 9) {
            // Silver birch pale bark with iconic dark horizontal lenticel stripes & rough dark base
            float band = vnoise2(float2(in.uv.x * 5.0, in.localPos.y * 7.5));
            float darkStripe = smoothstep(0.70, 0.86, band);
            float3 birchWhite = float3(0.86, 0.84, 0.79);
            float3 birchDark  = float3(0.22, 0.20, 0.18);
            float baseRough = 1.0 - smoothstep(0.1, 1.25, in.localPos.y);
            float3 bark = mix(birchWhite, birchDark, max(darkStripe * 0.78, baseRough * 0.72));

            float ndl = max(0.0, dot(n, sunD)) * sunVis;
            col = bark * (skyAmb * 0.55 + sunLight * ndl * 0.84);
        } else if (matID == 7) {
            // Feathered Douglas Fir / Alpine Spruce boughs with procedural alpha-cutout pine needle shoots!
            float cx = abs(in.uv.x - 0.5) * 2.0; // 0 = branch stem, 1 = outer fringe
            float vy = clamp(in.uv.y, 0.0, 1.0);
            float shootPhase = (vy - cx * 0.24) * 26.0;
            float shoots = 0.52 + 0.48 * pow(abs(sin(shootPhase)), 0.75);
            float needleNoise = vnoise2(float2(in.uv.x * 24.0, vy * 44.0));
            float tipTaper = 1.0 - pow(vy, 1.9) * 0.55;
            float fringeLimit = (0.34 + 0.68 * shoots * (0.76 + 0.34 * needleNoise)) * tipTaper;
            alpha = smoothstep(fringeLimit + 0.055, fringeLimit - 0.055, cx);
            if (alpha < 0.20) { discard_fragment(); }

            float needleTex = fbm3(in.worldPos * 2.6);
            float fineNeedle = vnoise3(in.worldPos * 8.5);

            float3 baseNeedles = in.color.rgb;
            baseNeedles += float3(in.hueShift * 0.03, in.hueShift * 0.04, -in.hueShift * 0.025);
            // Brighter sunlit outer needle tips + slightly darker woody center stem
            float stemMask = (1.0 - smoothstep(0.0, 0.10, cx)) * (1.0 - vy * 0.75);
            baseNeedles = mix(baseNeedles, float3(0.20, 0.14, 0.09), stemMask * 0.55);
            baseNeedles *= (0.76 + 0.44 * needleTex + 0.18 * (fineNeedle - 0.5));
            baseNeedles *= (0.88 + 0.24 * shoots);

            float wrapNdl = clamp((dot(n, sunD) + 0.40) / 1.40, 0.0, 1.0) * sunVis;
            float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.8) * ao * 0.48 * foliageShadow;
            float3 sssCol = float3(0.32, 0.56, 0.16) * backLit;

            col = baseNeedles * (skyAmb * 0.58 + sunLight * wrapNdl * 0.94) * ao + sssCol;
        } else if (matID == 8) {
            // Broadleaf Oak / Maple / Birch: alpha-to-coverage 9-leaf twig sprays + dark interior shadow core!
            float leafShade = 1.0;
            float veinMask = 0.0;
            float isTwig = 0.0;

            if (flagW > 0.5) {
                alpha = evalLeafSpray(in.uv, leafShade, veinMask, isTwig);
                if (alpha < 0.20) { discard_fragment(); }
            }

            float leafClusterTex = fbm3(in.worldPos * 2.2);
            float fineLeaf = vnoise3(in.worldPos * 7.5);

            float3 leafCol = in.color.rgb;
            float warmShift = max(0.0, in.hueShift);
            float coolShift = max(0.0, -in.hueShift);
            leafCol = mix(leafCol, leafCol * float3(1.26, 1.10, 0.72), warmShift * 0.62);
            leafCol = mix(leafCol, leafCol * float3(0.80, 0.96, 1.10), coolShift * 0.52);

            // Individual leaf shading, subtle midrib vein, and woody twig
            leafCol *= leafShade * (0.80 + 0.36 * leafClusterTex + 0.14 * (fineLeaf - 0.5));
            leafCol += float3(0.05, 0.08, 0.02) * veinMask;
            if (isTwig > 0.5) {
                leafCol = float3(0.24, 0.17, 0.11);
            }

            float wrapNdl = clamp((dot(n, sunD) + 0.48) / 1.48, 0.0, 1.0) * sunVis;
            float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.4) * (0.35 + 0.65 * hNorm) * 0.54 * foliageShadow;
            float3 sss = float3(0.46, 0.66, 0.16) * backLit * ao;

            float3 halfVec = normalize(sunD + viewDir);
            float spec = pow(max(0.0, dot(n, halfVec)), 20.0) * 0.10 * ao * sunVis;

            col = leafCol * (skyAmb * 0.64 + sunLight * wrapNdl * 0.96) * max(ao, 0.36) + sss + sunLight * spec;
        } else if (matID == 10) {
            // Pinnate Woodland Ferns: crisp serrated botanical leaflets (pinnae) carved via UV!
            float cx = abs(in.uv.x - 0.5) * 2.0;
            float vy = clamp(in.uv.y, 0.0, 1.0);
            float env = sin(clamp(vy, 0.03, 0.98) * 3.14159) * (1.0 - vy * 0.25) + 0.10;
            float pinna = pow(abs(sin((vy - cx * 0.10) * 38.0)), 0.55);
            float fernWidth = max(0.08, env * (0.18 + 0.86 * pinna));
            alpha = smoothstep(fernWidth + 0.055, fernWidth - 0.055, cx);
            if (alpha < 0.20) { discard_fragment(); }

            float frondTex = fbm3(in.worldPos * 3.8);
            float midRib = 1.0 - smoothstep(0.0, 0.09, cx);
            float3 fernCol = in.color.rgb * (0.82 + 0.34 * frondTex);
            fernCol += float3(0.07, 0.11, 0.02) * midRib;
            fernCol += float3(in.hueShift * 0.03, in.hueShift * 0.04, 0.0);

            float wrapNdl = clamp((dot(n, sunD) + 0.45) / 1.45, 0.0, 1.0) * sunVis;
            float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.3) * hNorm * 0.50 * foliageShadow;
            col = fernCol * (skyAmb * 0.58 + sunLight * wrapNdl * 0.96) * ao + float3(0.40, 0.62, 0.16) * backLit;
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
                float petalVar = 0.90 + 0.18 * vnoise3(in.worldPos * 14.0);
                float3 sss = midCol * backLit * 0.72;
                col = petal * petalVar * (skyAmb * 0.64 + sunLight * wrapNdl * 0.94) + sss;
            } else {
                // Lupine palmate compound foliage & stems (slightly cool silvery-emerald alpine green)
                float3 leaf = in.color.rgb * (0.86 + 0.26 * vnoise3(in.worldPos * 8.0));
                float rootAO = 0.56 + 0.48 * smoothstep(0.0, 0.45, hNorm);
                col = leaf * (skyAmb * 0.54 + sunLight * wrapNdl * 0.96) * rootAO + float3(0.30, 0.52, 0.16) * backLit * 0.55;
            }
        } else if (matID == 13) {
            // Sweeping Mixed Alpine Wildflower Patches (Indian Paintbrush, Golden Arnica, Daisies, Gentians & Fireweed!)
            float wrapNdl = clamp((dot(n, sunD) + 0.50) / 1.50, 0.0, 1.0) * sunVis;
            float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.2) * 0.42 * foliageShadow;
            if (flagW > 1.5) {
                // Warm golden/amber pollen center disk
                float3 center = in.color.rgb * (0.92 + 0.16 * vnoise3(in.worldPos * 16.0));
                col = center * (skyAmb * 0.58 + sunLight * wrapNdl * 0.94);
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
                float tex = 0.90 + 0.18 * vnoise3(in.worldPos * 14.0);
                col = petal * tex * (skyAmb * 0.64 + sunLight * wrapNdl * 0.94) + petal * backLit * 0.55;
            } else {
                // Flower stalks & basal meadow leaves
                float3 stalk = in.color.rgb;
                float rootAO = 0.54 + 0.50 * smoothstep(0.0, 0.55, hNorm);
                col = stalk * (skyAmb * 0.52 + sunLight * wrapNdl * 0.96) * rootAO + float3(0.36, 0.58, 0.16) * backLit * 0.5;
            }
        } else {
            // 3D Swaying Meadow Grass Blades & Wildflower Petals (matID == 11)
            float wrapNdl = clamp((dot(n, sunD) + 0.50) / 1.50, 0.0, 1.0) * sunVis;
            if (flagW > 0.5) {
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
                col = petal * (skyAmb * 0.56 + sunLight * wrapNdl * 0.92);
            } else {
                float3 blade = in.color.rgb;
                blade = mix(blade, blade * float3(1.24, 1.06, 0.74), clamp(in.hueShift * 0.5 + 0.5, 0.0, 1.0) * 0.45);
                float rootAO = 0.46 + 0.58 * smoothstep(0.0, 0.70, hNorm);
                float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.2) * hNorm * 0.55 * rawShadow;
                float3 tipSun = float3(0.48, 0.66, 0.16) * backLit;
                col = blade * (skyAmb * 0.48 + sunLight * wrapNdl * 1.00) * rootAO + tipSun;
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

        col = isAlpine
            ? alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD)
            : naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
        return float4(col, alpha);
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
        float3 rotPos = float3(p.x * c - p.z * s, p.y, p.x * s + p.z * c);
        float3 worldPos = instPos + rotPos;

        int matID = int(round(in.extra.x));
        float t = u.cameraPos.w;
        if (matID == 10) {
            float tipFactor = clamp(in.extra.w, 0.0, 1.0);
            float gust = sin(t * 1.8 + worldPos.x * 0.20 + phase);
            worldPos.x += gust * 0.07 * scale * tipFactor;
            worldPos.y += cos(t * 2.3 + phase) * 0.03 * scale * tipFactor;
        } else if (matID == 7 || matID == 8) {
            float swayW = clamp(in.extra.y * in.extra.w, 0.0, 1.0);
            float breeze = sin(t * 1.15 + instPos.x * 0.09 + instPos.z * 0.07 + phase)
                         + 0.35 * sin(t * 2.6 + worldPos.y * 0.7 + phase);
            worldPos.x += breeze * 0.09 * scale * swayW;
            worldPos.z += breeze * 0.05 * scale * swayW;
        }

        ShadowNatureOut out;
        out.clipPos = u.lightViewProjection * float4(worldPos, 1.0);
        out.uv = in.uv;
        out.extra = in.extra;
        return out;
    }

    fragment void shadowNatureFragment(ShadowNatureOut in [[stage_in]]) {
        int matID = int(round(in.extra.x));
        if (matID == 7) {
            // Feathered conifer pine-needle bough shadow cutout
            float cx = abs(in.uv.x - 0.5) * 2.0;
            float vy = clamp(in.uv.y, 0.0, 1.0);
            float shootPhase = (vy - cx * 0.24) * 26.0;
            float shoots = 0.52 + 0.48 * pow(abs(sin(shootPhase)), 0.75);
            float needleNoise = vnoise2(float2(in.uv.x * 24.0, vy * 44.0));
            float tipTaper = 1.0 - pow(vy, 1.9) * 0.55;
            float fringeLimit = (0.34 + 0.68 * shoots * (0.76 + 0.34 * needleNoise)) * tipTaper;
            if (cx > fringeLimit) { discard_fragment(); }
        } else if (matID == 8 && in.extra.w > 0.5) {
            // 9-leaf broadleaf/birch twig spray shadow cutout
            float leafShade = 1.0, veinMask = 0.0, isTwig = 0.0;
            float a = evalLeafSpray(in.uv, leafShade, veinMask, isTwig);
            if (a < 0.32) { discard_fragment(); }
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
        float4 motionParams;     // x = baseYaw, y = orbitRadiusOrWalkAmp, z = phase, w = courseDistance
        float4 behaviorParams;   // x = densityThreshold (0..1), y = hueShift (-1..1), z = animSpeed, w = isPrehistoric (0/1)
    };

    struct WildlifeOut {
        float4 clipPos [[position]];
        float3 worldPos;
        float3 worldNormal;
        float4 color;
        float4 extra;
        float viewDist;
        float hueShift;
        float distFade;
    };

    // Shared real-time skeletal/kinematic deformation helper used identically by main & shadow passes!
    void animateWildlifeVertex(
        float3 localP,
        float3 localN,
        float2 animUV,
        float animMode,
        WildlifeInstance inst,
        float t,
        thread float3& outWorldPos,
        thread float3& outWorldNorm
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

        int mode = int(round(animMode));

        if (mode == 1) {
            // SOARING FLYER (Golden Eagle / Pterodactyl): thermal orbit + alternating wingbeats & glides!
            float orbitR = max(8.0, orbitOrWalk);
            float angSpeed = (speed * 7.5) / orbitR;
            float orbitAng = baseYaw + t * angSpeed + phase;
            worldCenter.x += cos(orbitAng) * orbitR;
            worldCenter.z += sin(orbitAng) * orbitR;
            worldCenter.y += sin(t * 0.55 + phase) * 1.4;
            // Tangent direction of CCW/CW orbit (faces -Z at yaw = 0)
            yaw = -orbitAng;
            bankRoll = 0.24 + 0.10 * sin(t * 0.65 + phase);
            pitch = cos(t * 0.55 + phase) * 0.06;

            // Alternate graceful wingbeats with outstretched soaring glides!
            float glideCycle = smoothstep(0.15, 0.65, sin(t * 0.42 + phase * 1.7));
            float flapFreq = (inst.behaviorParams.w > 0.5) ? 2.8 : 4.2;
            float flapWave = sin(t * flapFreq + phase) * (0.55 * glideCycle + 0.08);
            if (abs(chan) > 0.5 && abs(chan) < 1.5) {
                float wingSign = (chan > 0.0) ? -1.0 : 1.0; // left wing (-X) vs right wing (+X)
                float flapY = flapWave * w * w * (abs(p.x) * 0.65 + 0.35);
                p.y += flapY;
                // Natural inward arc during downstroke/upstroke
                p.x -= wingSign * abs(flapWave) * w * 0.12;
                n = normalize(n + float3(-wingSign * flapWave * 0.35 * w, 0.0, 0.0));
            } else if (chan > 1.5) {
                // Subtle neck stabilization while gliding
                p.y += sin(t * flapFreq + phase - 0.8) * 0.04 * w * glideCycle;
            }
        } else if (mode == 2) {
            // ROOSTED BIRD (Raven / Chough perched on stone bridge pier or cedar post): lively head-tilts!
            if (chan > 1.5) {
                float lookYaw = sin(t * 1.35 + phase) * 0.42 + sin(t * 2.9 + phase * 2.1) * 0.18;
                float lookPitch = sin(t * 0.95 + phase * 1.3) * 0.16;
                float3 pivot = float3(0.0, 0.36, -0.10);
                float3 d = p - pivot;
                float cy = cos(lookYaw * w), sy = sin(lookYaw * w);
                d = float3(d.x * cy - d.z * sy, d.y + lookPitch * w * 0.08, d.x * sy + d.z * cy);
                p = pivot + d;
            } else if (chan < -1.5) {
                p.y += sin(t * 2.2 + phase) * 0.015 * w;
            }
        } else if (mode == 3) {
            // WALKING BIRD (Alpine Grouse / Wild Turkey): pacing stride + classic rhythmic head-bob!
            float walkFreq = 3.6 * speed;
            float patrol = sin(t * 0.45 * speed + phase);
            float walkDir = cos(t * 0.45 * speed + phase);
            float moveOffset = patrol * orbitOrWalk;
            // Face travel direction smoothly
            yaw = baseYaw + (walkDir >= 0.0 ? 0.0 : 3.14159);
            float cy0 = cos(baseYaw), sy0 = sin(baseYaw);
            worldCenter.x += -sy0 * moveOffset;
            worldCenter.z += -cy0 * moveOffset;

            float stride = sin(t * walkFreq + phase);
            if (abs(chan) > 0.5 && abs(chan) < 1.5) {
                float legSign = (chan > 0.0) ? 1.0 : -1.0;
                p.z += stride * legSign * 0.11 * w;
                p.y += max(0.0, -stride * legSign) * 0.05 * w;
            } else if (chan > 1.5) {
                // Iconic rhythmic avian head-bob forward/back!
                p.z -= sin(t * walkFreq * 2.0 + phase) * 0.065 * w;
                p.y += cos(t * walkFreq * 2.0 + phase) * 0.025 * w;
            }
        } else if (mode == 4) {
            // GIANT SAUROPOD (Brachiosaurus): majestic slow sweeping S-neck browse + tail counterbalance!
            float sweep = sin(t * 0.55 * speed + phase);
            float nod   = sin(t * 0.85 * speed + phase * 1.4);
            if (chan > 1.5) {
                p.x += sweep * 1.45 * w * w;
                p.y += nod * 0.72 * w * w;
                p.z -= nod * 0.35 * w;
            } else if (chan < -1.5) {
                p.x -= sweep * 1.65 * w * w;
                p.y += sin(t * 0.72 * speed + phase + 1.0) * 0.35 * w;
            }
        } else {
            // QUADRUPED (Red Deer Stag, Alpine Ibex, Brown Bear, Triceratops): gentle walk or alert grazing!
            if (orbitOrWalk > 0.15) {
                float walkFreq = 2.5 * speed;
                float patrol = sin(t * 0.32 * speed + phase);
                float walkDir = cos(t * 0.32 * speed + phase);
                float moveOffset = patrol * orbitOrWalk * 1.8;
                yaw = baseYaw + (walkDir >= 0.0 ? 0.0 : 3.14159);
                float cy0 = cos(baseYaw), sy0 = sin(baseYaw);
                worldCenter.x += -sy0 * moveOffset;
                worldCenter.z += -cy0 * moveOffset;

                float stride = sin(t * walkFreq + phase);
                if (abs(chan) > 0.5 && abs(chan) < 1.5) {
                    float sgn = (chan > 0.0) ? 1.0 : -1.0;
                    p.z += stride * sgn * 0.24 * w;
                    p.y += max(0.0, -stride * sgn) * 0.07 * w;
                } else if (abs(chan) > 2.5) {
                    float sgn = (chan > 0.0) ? -1.0 : 1.0; // diagonal quadruped gait!
                    p.z += stride * sgn * 0.24 * w;
                    p.y += max(0.0, -stride * sgn) * 0.07 * w;
                } else if (chan > 1.5) {
                    p.y += cos(t * walkFreq * 2.0 + phase) * 0.04 * w;
                    p.x += sin(t * 0.7 + phase) * 0.08 * w;
                } else if (chan < -1.5) {
                    p.x += sin(t * walkFreq + phase) * 0.14 * w;
                }
            } else {
                // Grazing / alert standing: subtle breathing + neck scanning/grazing!
                p.y += sin(t * 1.4 + phase) * 0.015;
                if (chan > 1.5) {
                    float grazeWave = sin(t * 0.55 * speed + phase);
                    float scanX = sin(t * 0.85 * speed + phase * 1.7) * 0.16;
                    p.x += scanX * w * w;
                    p.y -= max(0.0, grazeWave) * 0.28 * w * w;
                    p.z -= max(0.0, grazeWave) * 0.14 * w;
                } else if (chan < -1.5) {
                    p.x += sin(t * 1.8 + phase) * 0.08 * w;
                }
            }
        }

        // Apply banking roll & pitch (primarily for soaring eagles & pterodactyls)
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
    }

    vertex WildlifeOut wildlifeVertex(
        VertexIn in [[stage_in]],
        constant RideUniforms& u [[buffer(1)]],
        const device WildlifeInstance* instances [[buffer(2)]],
        uint iid [[instance_id]]
    ) {
        WildlifeInstance inst = instances[iid];
        WildlifeOut out;

        // Instant zero-stutter GPU density & prehistoric toggle filtering!
        float density = u.wildlifeParams.x;
        bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
        if (inst.behaviorParams.x > density || (inst.behaviorParams.w > 0.5 && !allowPrehistoric)) {
            out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
            out.worldPos = float3(0);
            out.worldNormal = float3(0, 1, 0);
            out.color = float4(0);
            out.extra = float4(0);
            out.viewDist = 1e6;
            out.hueShift = 0;
            out.distFade = 0;
            return out;
        }

        float3 wPos;
        float3 wNorm;
        animateWildlifeVertex(in.position, in.normal, in.uv, in.extra.w, inst, u.cameraPos.w, wPos, wNorm);

        float aheadDist = inst.motionParams.w - u.rideParams.x;
        float distFade = 1.0 - smoothstep(460.0, 650.0, aheadDist);

        out.worldPos = wPos;
        out.worldNormal = wNorm;
        out.clipPos = u.viewProjection * float4(wPos, 1.0);
        out.color = in.color;
        out.extra = in.extra;
        out.viewDist = length(wPos - u.cameraPos.xyz);
        out.hueShift = inst.behaviorParams.y;
        out.distFade = distFade;
        return out;
    }

    fragment float4 wildlifeFragment(
        WildlifeOut in [[stage_in]],
        constant RideUniforms& u [[buffer(0)]],
        depth2d<float> shadowMap [[texture(0)]]
    ) {
        if (in.distFade <= 0.004) { discard_fragment(); }
        if (in.distFade < 0.995) {
            float ign = fract(52.9829189 * fract(dot(in.clipPos.xy, float2(0.06711056, 0.00583715))));
            if (in.distFade < ign * 0.86 + 0.06) { discard_fragment(); }
        }

        int style = int(round(u.forwardDir.w));
        bool isAlpine = (style == 4 || style == 1);
        float finish = in.extra.y;
        float ao = clamp(in.extra.z, 0.45, 1.08);
        float3 n = normalize(in.worldNormal);
        float3 sunD = normalize(u.sunDir.xyz);
        float3 viewDir = normalize(u.cameraPos.xyz - in.worldPos);
        float3 sunLight = isAlpine ? float3(1.00, 0.97, 0.90) : float3(1.00, 0.94, 0.80);
        float3 skyAmb = isAlpine
            ? mix(float3(0.24, 0.30, 0.36), float3(0.42, 0.60, 0.84), n.y * 0.5 + 0.5)
            : mix(float3(0.20, 0.26, 0.22), float3(0.42, 0.58, 0.76), n.y * 0.5 + 0.5);

        float shadow = sampleShadow(in.worldPos, n, sunD, u.lightViewProjection, shadowMap, 0.065);
        float riderShadow = mix(0.42, 1.0, shadow);

        // Organic per-individual coat/hide hue variation, biological countershading & procedural detail texture
        float3 baseCol = in.color.rgb;
        baseCol *= float3(1.0 + in.hueShift * 0.09, 1.0 + in.hueShift * 0.04, 1.0 - in.hueShift * 0.07);
        float bellyLift = smoothstep(0.15, -0.65, n.y) * 0.20;
        baseCol = mix(baseCol, baseCol * 1.24 + float3(0.06, 0.05, 0.03), bellyLift);
        float texCoarse = fbm3(in.worldPos * 2.2);
        float texFine   = vnoise3(in.worldPos * 12.0);
        float3 halfVec  = normalize(sunD + viewDir);
        float rim = pow(1.0 - max(0.0, dot(n, viewDir)), 3.0);

        float3 col;
        if (finish > 0.85) {
            // Antlers, Ibex horns, beaks, claws, hooves (smooth keratin specular)
            float ndl = max(0.0, dot(n, sunD)) * riderShadow;
            float spec = pow(max(0.0, dot(n, halfVec)), 30.0) * 0.34 * shadow;
            col = baseCol * (0.88 + 0.22 * texCoarse) * (skyAmb * 0.62 + sunLight * ndl * 0.88) * ao + sunLight * spec;
        } else if (finish > 0.55) {
            // Avian plumage (sleek feathered micro-variation + iridescent sheen)
            float wrapNdl = clamp((dot(n, sunD) + 0.36) / 1.36, 0.0, 1.0) * riderShadow;
            float spec = pow(max(0.0, dot(n, halfVec)), 22.0) * 0.18 * shadow;
            float3 featherCol = baseCol * (0.86 + 0.26 * texFine);
            col = featherCol * (skyAmb * 0.64 + sunLight * wrapNdl * 0.88) * ao + sunLight * spec + skyAmb * rim * 0.18;
        } else if (finish > 0.20) {
            // Dinosaur hide & Pterodactyl wing membrane (mottled pebbly scales + warm backlit wing translucency!)
            float scalePattern = 0.84 + 0.26 * texCoarse + 0.12 * (texFine - 0.5);
            float wrapNdl = clamp((dot(n, sunD) + 0.32) / 1.32, 0.0, 1.0) * riderShadow;
            float spec = pow(max(0.0, dot(n, halfVec)), 16.0) * 0.14 * shadow;
            float backLit = pow(max(0.0, dot(-viewDir, sunD)), 2.5) * 0.36 * shadow;
            float3 sssWing = (int(round(in.extra.w)) == 1) ? (float3(0.50, 0.26, 0.12) * backLit) : float3(0.0);
            col = baseCol * scalePattern * (skyAmb * 0.64 + sunLight * wrapNdl * 0.92) * ao + sunLight * spec + sssWing + skyAmb * rim * 0.14;
        } else {
            // Mammalian fur / coat (soft wrap shading + subtle sunlit velvet rim fuzz!)
            float coatTex = 0.85 + 0.24 * texCoarse + 0.10 * (texFine - 0.5);
            float wrapNdl = clamp((dot(n, sunD) + 0.40) / 1.40, 0.0, 1.0) * riderShadow;
            float3 furRim = mix(skyAmb, sunLight, 0.55) * rim * 0.26 * (0.45 + 0.55 * shadow);
            col = baseCol * coatTex * (skyAmb * 0.64 + sunLight * wrapNdl * 0.90) * ao + furRim;
        }

        if (style == 4) {
            col = alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
        } else if (style == 3) {
            col = naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
        } else {
            float fog = 1.0 - exp(-pow(in.viewDist * 0.0022, 1.50));
            col = mix(col, float3(0.76, 0.86, 0.95), clamp(fog, 0.0, 0.90));
        }
        return float4(col, 1.0);
    }

    vertex ShadowWorldOut shadowWildlifeVertex(
        VertexIn in [[stage_in]],
        constant RideUniforms& u [[buffer(1)]],
        const device WildlifeInstance* instances [[buffer(2)]],
        uint iid [[instance_id]]
    ) {
        WildlifeInstance inst = instances[iid];
        ShadowWorldOut out;
        float density = u.wildlifeParams.x;
        bool allowPrehistoric = (u.wildlifeParams.y > 0.5);
        if (inst.behaviorParams.x > density || (inst.behaviorParams.w > 0.5 && !allowPrehistoric)) {
            out.clipPos = float4(2.0, 2.0, 2.0, 1.0);
            return out;
        }

        float3 wPos;
        float3 wNorm;
        animateWildlifeVertex(in.position, in.normal, in.uv, in.extra.w, inst, u.cameraPos.w, wPos, wNorm);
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
        out.worldNormal = normalize(in.normal);
        out.clipPos = u.viewProjection * worldPos;
        out.color = in.color;
        out.uv = in.uv;
        out.extra = in.extra;
        out.viewDist = length(worldPos.xyz - u.cameraPos.xyz);
        return out;
    }

    fragment float4 sectionSignFragment(
        WorldOut in [[stage_in]],
        constant RideUniforms& u [[buffer(0)]],
        depth2d<float> shadowMap [[texture(0)]],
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
        float3 baseCol = isFace ? signTextures.sample(signSampler, in.uv, sliceIdx).rgb : in.color.rgb;

        float3 col;
        if (style == 0 || style == 2) {
            // Stylized dark worlds (Neon Horizon / Vector Grid): crisp luminous reflective roadside display
            float ndl = max(0.35, dot(n, sunD) * 0.5 + 0.5);
            if (isFace) {
                col = baseCol * (0.88 + 0.18 * ndl);
            } else {
                col = baseCol * 0.45 * ndl + u.zoneColor.rgb * 0.14;
            }
            float3 fogCol = (style == 0) ? float3(0.06, 0.03, 0.14) : (float3(0.01, 0.03, 0.05) + u.zoneColor.rgb * 0.08);
            float fog = 1.0 - exp(-pow(in.viewDist * 0.0028, 1.4));
            col = mix(col, fogCol, clamp(fog, 0.0, 0.94));
        } else {
            // Natural daylight worlds (Low-Poly Alpine, Forest Valley, Alpine High)
            bool isAlpine = (style == 4 || style == 1);
            float3 sunLight = isAlpine ? float3(1.00, 0.97, 0.90) : float3(1.00, 0.94, 0.80);
            float3 skyAmb = isAlpine
                ? mix(float3(0.30, 0.37, 0.44), float3(0.48, 0.66, 0.88), n.y * 0.5 + 0.5)
                : mix(float3(0.26, 0.32, 0.28), float3(0.46, 0.62, 0.78), n.y * 0.5 + 0.5);
            float shadow = sampleShadow(in.worldPos, n, sunD, u.lightViewProjection, shadowMap, 0.045);

            if (isFace) {
                // Retro-reflective highway enamel stays crisp and easily readable even in canopy shade!
                float wrapNdl = clamp((dot(n, sunD) + 0.55) / 1.55, 0.0, 1.0) * mix(0.55, 1.0, shadow);
                float retroGlow = pow(max(0.0, dot(n, viewDir)), 1.6) * 0.14;
                float spec = pow(max(0.0, dot(n, halfVec)), 36.0) * 0.12 * shadow;
                col = baseCol * (skyAmb * 0.68 + sunLight * wrapNdl * 0.68 + retroGlow) + sunLight * spec;
            } else {
                // Brushed galvanized steel post & anodized aluminum backing
                float ndl = max(0.0, dot(n, sunD)) * mix(0.38, 1.0, shadow);
                float spec = pow(max(0.0, dot(n, halfVec)), 28.0) * 0.34 * shadow;
                col = baseCol * (skyAmb * 0.56 + sunLight * ndl * 0.82) + sunLight * spec;
            }

            if (style == 4) {
                col = alpineAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
            } else if (style == 3) {
                col = naturalAtmosphericFog(col, in.viewDist, in.worldPos, u.cameraPos.xyz, sunD);
            } else {
                float fog = 1.0 - exp(-pow(in.viewDist * 0.0022, 1.50));
                col = mix(col, float3(0.76, 0.86, 0.95), clamp(fog, 0.0, 0.90));
            }
        }
        return float4(col, 1.0);
    }
    """
}
