// All domains use canonical positions. The same dipping beds cross the turf lip,
// exposed skirt and natural pinnacles, including on a translated torus image.
struct IslandRelief {
    float3 tilt;
    float tone;
    float exposure;
    float fine;
    float joint;
    float grit;
    float vein;
};

// Linear interpolation on the four vertices of the containing tetrahedron.
// The value is continuous. The analytic slope is constant within each facet,
// giving angular relief without a per-fragment nearest-cell search.
float4 islandFacet(float3 p) {
    float3 cell = floor(p), f = fract(p);
    // Break ties in X, Y, Z order. Three inclusive comparisons would
    // select the entire cell diagonal three times when x == y == z.
    float3 order = float3(step(f.y, f.x), step(f.z, f.y), 1.0 - step(f.z, f.x));
    float3 first = order * (1.0 - order.zxy);
    float3 second = max(order, 1.0 - order.zxy);
    float a = hash13(cell), b = hash13(cell + first);
    float c = hash13(cell + second), d = hash13(cell + 1.0);
    float3 slope = first * (b - a) + (second - first) * (c - b) + (1.0 - second) * (d - c);
    return float4(slope, a + dot(f, slope) - 0.5);
}

// Keep the large rock faces visible through midrange fly-bys. The pixel filter
// still suppresses unresolved facets on glancing surfaces and smaller displays.
constant float islandReliefEndMeters = 650.0;

IslandRelief islandRelief(float3 p, float d, float pixel, int palette) {
    IslandRelief r = {float3(0), 1, 0, 0, 0, 0.5, 0};
    float weight = (1.0 - smoothstep(300.0, islandReliefEndMeters, d)) * (1.0 - smoothstep(0.45, 1.8, pixel));
    if (weight <= 0.0) return r;

    // Stretch basalt vertically, compress the sedimentary beds of the terraces.
    float dip = palette == 2 ? 0.32 : (palette == 5 ? 0.105 : 0.21);
    float3 axis = float3(0.19, 1, -0.13);
    float warp = vnoise3(p * 0.10) - 0.5;
    float chips = islandFacet(p * 0.89 + warp).w * (1.0 - smoothstep(0.26, 0.85, pixel));
    float bed = dot(p, axis) + 3.8 * warp + 0.58 * chips;
    float3 strike = float3(0.82, 0.0, 0.57);
    float3 across = float3(-0.57, 0.0, 0.82);
    float3 q = float3(dot(strike, p) * 0.175, bed * dip, dot(across, p) * 0.235);
    float4 slab = islandFacet(q + float3(0.6, -0.3, 0.45) * warp + 0.085 * chips);
    float3 slope = strike * slab.x + axis * slab.y + across * slab.z;
    float crack = slab.w + chips * 0.12;
    float bevel = clamp(crack / (0.038 + 0.09 * pixel), -1.0, 1.0);
    float seam = 1.0 - smoothstep(0.0, 0.054 + pixel * 0.09, abs(crack));
    float flute = vnoise2(p.xz * 0.31 + warp * 0.62 + chips * 0.13);
    float runnel = 1.0 - smoothstep(0.0, 0.096, abs(flute - 0.44));
    float phase = bed * (dip * 5.3) + 4.6 * slab.w;
    float bench = smoothstep(0.52, 0.99, sin(phase)) * smoothstep(-0.25, 0.24, warp);
    float cleft = seam * (0.39 - 0.34 * warp) + 0.18 * runnel + bench * 0.17;
    r.joint = weight * cleft;
    r.tilt = weight * (axis * (0.31 * bench - 0.07) - slope * bevel * (0.46 + seam * 0.46));
    r.tone += weight * (0.04 + abs(slab.w) * 0.68 + chips * 0.52 - cleft);
    r.exposure = weight * smoothstep(0.08, 0.36, abs(slab.w) + 0.38 * chips + warp - cleft);

    r.fine = (1.0 - smoothstep(36.0, 82.0, d)) * (1.0 - smoothstep(0.045, 0.19, pixel));
    if (r.fine > 0.0) {
        float grit = islandFacet(p * 6.5).w * (1.0 - smoothstep(0.045, 0.12, pixel)) + 0.5;
        float fissure = 0.5 + islandFacet(p * float3(1.2, 0.74, 1.34)).w + 0.11 * (grit - 0.5);
        float width = 0.032 + pixel * 0.54;
        float edge = 1.0 - smoothstep(0.0, width, abs(fissure - 0.54));
        edge *= 0.032 / width;
        r.grit = grit;
        r.tone += r.fine * ((grit - 0.5) * 0.46 - edge * smoothstep(-0.22, 0.13, chips) * 0.58);
        r.vein = 0.55 * r.fine * edge * smoothstep(0.06, 0.29, -chips);
    }
    return r;
}

void applyIslandRelief(IslandRelief r, float amount, float wet, float scree,
                       float3 moss, float3 quartz, thread float3& color, thread float3& n) {
    float3 tangent = r.tilt - n * dot(n, r.tilt);
    n = normalize(n + tangent * amount);
    float shelter = smoothstep(-0.38, 0.6, n.y) * (0.62 * r.joint + 0.72 * wet);
    float lichen = r.fine * smoothstep(0.47, 0.86, shelter + 0.52 * r.grit);
    color = mix(color, srgbToLinear(moss), lichen * amount * 0.35);
    color = mix(color, srgbToLinear(quartz), r.vein * amount * 0.38);
    float gravel = r.fine * scree * smoothstep(0.48, 0.75, r.grit);
    color = mix(color, srgbToLinear(quartz * 0.74), gravel * 0.58);
    color *= mix(1.0, max(0.23, r.tone), amount) * (1.0 - wet * r.fine * 0.34);
}
