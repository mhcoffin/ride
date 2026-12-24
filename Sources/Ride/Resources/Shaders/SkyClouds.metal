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
