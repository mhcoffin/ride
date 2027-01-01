// Fixed 30-mile watershed destination. Horizontal world coordinates agree with
// RiverValleyWatershed's broad bend; only the near strip is meshed densely. No camera-scaled
// parallax, radial mountain ring, or repeated distance reset.
float riverValleyAxis(float u) {
    float approach = max(0.0, u);
    float bend = 0.5 * (approach - 1500.0 + 1500.0 * exp(-approach / 1500.0));
    // The sub-24 m channel meanders remain in the detailed terrain. They are
    // below the scale of this 700 m-wide headwater valley and distant ridges.
    return bend;
}

float riverValleyFloorHeight(float u, constant RiverValleyFloorProfile& profile) {
    float coordinate = (u - profile.originAndStep.x) / profile.originAndStep.y;
    uint index = uint(clamp(floor(coordinate), 0.0, 62.0));
    float a = profile.heights[index];
    float b = profile.heights[index + 1];
    return mix(a, b, coordinate - float(index));
}

float riverValleyRangeHeight(float2 xz, float distance, constant RiverValleyFloorProfile& profile) {
    const float rangeDistance = 48280.32;
    const float halfRangeWidth = 24140.16;
    float u = -xz.y;
    float progress = smoothstep(0.0, rangeDistance, u);
    float valleyDistance = abs(xz.x - riverValleyAxis(u));
    float valleyMask = smoothstep(180.0, 2500.0, valleyDistance);
    float foothills = (65.0 + 400.0 * progress) * valleyMask;
    float ridgeA = 1.0 - abs(vnoise2(xz * 0.00042 + float2(4.7, -2.1)) * 2.0 - 1.0);
    float ridgeB = 1.0 - abs(vnoise2(xz * 0.0011 + float2(-5.3, 8.2)) * 2.0 - 1.0);
    float rangeBand = exp(-pow((u - rangeDistance) / 10500.0, 2.0));
    // Range spans 48.3 km, centered on the upstream destination. The trail enters
    // its eastern headwater valley and continues through it on longer workouts.
    float across = 1.0 - smoothstep(halfRangeWidth - 1000.0, halfRangeWidth + 8000.0, abs(xz.x));
    // Join the meshed foothills before introducing the full alpine relief.
    // Otherwise a ray already inside a peak at its first far sample shades a
    // flat near-plane slab instead of finding a genuine ridge silhouette.
    float peakLOD = smoothstep(1400.0, 4500.0, distance);
    float peaks = rangeBand * across * (300.0 + 1900.0 * ridgeA * ridgeA * ridgeA + 250.0 * ridgeB * ridgeB) * peakLOD;
    float headwaterValley = smoothstep(350.0, 3000.0, valleyDistance);
    float baseline = riverValleyFloorHeight(u, profile);
    return baseline - 80.0 + foothills * (0.65 + 0.35 * ridgeB) + peaks * headwaterValley;
}

float riverValleyRayGap(float3 ray, float3 camera, float distance, constant RiverValleyFloorProfile& profile) {
    return camera.y + ray.y * distance - riverValleyRangeHeight(camera.xz + ray.xz * distance, distance, profile);
}

float2 riverValleyIntervalBounds(float3 ray, float3 camera, float a, float b, constant RiverValleyFloorProfile& profile) {
    float2 pa = camera.xz + ray.xz * a;
    float2 pb = camera.xz + ray.xz * b;
    float ua = -pa.y, ub = -pb.y;
    float du = abs(ub - ua);
    float valley = max(abs(pa.x - riverValleyAxis(ua)), abs(pb.x - riverValleyAxis(ub)));
    // Bound the smooth axis's deviation from its endpoint chord.
    valley += 4.0 + du * du * 0.00008;
    float progress = smoothstep(0.0, 48280.32, max(ua, ub));
    float foothills = (65.0 + 400.0 * progress) * smoothstep(180.0, 2500.0, valley);
    float closestU = clamp(48280.32, min(ua, ub), max(ua, ub));
    float band = exp(-pow((closestU - 48280.32) / 10500.0, 2.0));
    float closestX = pa.x * pb.x <= 0.0 ? 0.0 : min(abs(pa.x), abs(pb.x));
    float across = 1.0 - smoothstep(23140.16, 32140.16, closestX);
    float peak = band * across * smoothstep(350.0, 3000.0, valley) * smoothstep(1400.0, 4500.0, b);
    float floor = max(riverValleyFloorHeight(ua, profile), riverValleyFloorHeight(ub, profile));
    return float2(floor - 80.0 + foothills + 2450.0 * peak, peak);
}

float riverValleyIntervalUncertainty(float span, float peak) {
    return span * (0.25 + 1.5 * peak) + span * span * 0.001 * peak;
}

float2 riverValleyFindBracket(float4 interval, float3 ray, float3 camera, constant RiverValleyFloorProfile& profile, float peak) {
    // The two ridged noises contribute <= 12.5 * peak m/m. Axis (< 0.525),
    // masks, LOD, foothills and ray height contribute < 5.6 m/m together.
    // Both endpoints clearing half this slope bound times the span length
    // proves there is no zero anywhere inside it.
    float gapSlope = 5.6 + 12.5 * peak + profile.originAndStep.z;
    float previous = interval.x;
    float previousGap = interval.z;
    float coarseEnd = min(interval.y, 1050.0 + (floor((previous - 1050.0) / 50.0) + 1.0) * 50.0);
    float coarseGap = coarseEnd == interval.y ? interval.w : riverValleyRayGap(ray, camera, coarseEnd, profile);
    // One loop avoids per-thread stacks and nested divergent marches. It visits
    // the aligned 12.5 m reference only in spans that might contain a zero.
    for (int sample = 0; sample < 90; ++sample) {
        bool clear = min(previousGap, coarseGap) > gapSlope * (coarseEnd - previous) * 0.5;
        float fineNext = 1050.0 + (floor((previous - 1050.0) / 12.5) + 1.0) * 12.5;
        float distance = clear ? coarseEnd : min(fineNext, coarseEnd);
        float gap = distance == coarseEnd ? coarseGap : riverValleyRayGap(ray, camera, distance, profile);
        if (gap < 0.0) { return float2(previous, distance); }
        if (distance >= interval.y) { break; }
        previous = distance;
        previousGap = gap;
        if (distance >= coarseEnd) {
            coarseEnd = min(interval.y, coarseEnd + 50.0);
            coarseGap = coarseEnd == interval.y ? interval.w : riverValleyRayGap(ray, camera, coarseEnd, profile);
        }
    }
    return float2(0.0);
}

float riverValleyRangeIntersection(float3 ray, float3 camera, constant RiverValleyFloorProfile& profile) {
    // Nearby flanks and climbing floors can rise above a cone aimed at the
    // range center. Let the conservative world-height bounds reject sky rays.
    if (ray.y < -0.28) { return 0.0; }
    // For every world point, H <= floor + 2835 m (465 m foothills +
    // 2450 m peaks - 80 m baseline). Once an upward ray exceeds that ceiling
    // faster than the floor's maximum gradient, no later ridge can meet it.
    float relativeRise = ray.y - profile.originAndStep.z * abs(ray.z);
    float ceilingDistance = relativeRise > 0.00001
        ? (riverValleyFloorHeight(-camera.z, profile) + 2850.0 - camera.y) / relativeRise
        : 1e9;
    float t = 1050.0;
    float gap = 0.0;
    bool gapKnown = false;
    for (int step = 0; step < 80; ++step) {
        if (t >= ceilingDistance) { return 0.0; }
        float next = min(t + min(1100.0, t * 0.10), ceilingDistance);
        float2 bounds = riverValleyIntervalBounds(ray, camera, t, next, profile);
        float rayMinimum = camera.y + min(ray.y * t, ray.y * next);
        if (rayMinimum > bounds.x + 1.0) {
            // The complete interval is above even the highest possible ridge.
            // Skip it without noise queries or a subdivision stack.
            t = next;
            gapKnown = false;
            continue;
        }
        if (!gapKnown) { gap = riverValleyRayGap(ray, camera, t, profile); }
        if (gap < 0.0) { return t; }
        float nextGap = riverValleyRayGap(ray, camera, next, profile);
        if (min(gap, nextGap) <= riverValleyIntervalUncertainty(next - t, bounds.y)) {
            float2 bracket = riverValleyFindBracket(float4(t, next, gap, nextGap), ray, camera, profile, bounds.y);
            if (bracket.y > 0.0) {
                // The 12.5 m bracket needs only three bisections to retain
                // the previous 50 m / five-bisection depth precision (1.56 m).
                for (int refine = 0; refine < 3; ++refine) {
                    float mid = (bracket.x + bracket.y) * 0.5;
                    if (riverValleyRayGap(ray, camera, mid, profile) < 0.0) { bracket.y = mid; } else { bracket.x = mid; }
                }
                return (bracket.x + bracket.y) * 0.5;
            }
        }
        t = next;
        gap = nextGap;
        gapKnown = true;
    }
    return 0.0;
}

// Value and exact spatial derivatives of the same cubic value noise used by
// the heightfield. Hit shading needs two noise evaluations rather than eight.
float3 riverValleyNoiseGradient(float2 p) {
    float2 i = floor(p), f = fract(p);
    float2 w = f * f * (3.0 - 2.0 * f);
    float2 dw = 6.0 * f * (1.0 - f);
    float a = hash12(i), b = hash12(i + float2(1, 0));
    float c = hash12(i + float2(0, 1)), d = hash12(i + float2(1, 1));
    return float3(mix(mix(a, b, w.x), mix(c, d, w.x), w.y),
        mix(b - a, d - c, w.y) * dw.x, mix(c - a, d - b, w.x) * dw.y);
}

float riverValleySmoothDerivative(float a, float b, float value) {
    float t = clamp((value - a) / (b - a), 0.0, 1.0);
    return 6.0 * t * (1.0 - t) / (b - a);
}

float3 riverValleyRangeNormal(float2 p, float distance, constant RiverValleyFloorProfile& profile) {
    float u = -p.y;
    uint index = uint(clamp(floor((u - profile.originAndStep.x) / profile.originAndStep.y), 0.0, 62.0));
    float floorSlope = (profile.heights[index + 1] - profile.heights[index]) / profile.originAndStep.y;
    float2 gradient = float2(0, -floorSlope);
    float axisSlope = u > 0.0 ? 0.5 * (1.0 - exp(-u / 1500.0)) : 0.0;
    float delta = p.x - riverValleyAxis(u);
    float valley = abs(delta);
    float2 valleyGradient = sign(delta) * float2(1, axisSlope);
    float3 noiseA = riverValleyNoiseGradient(p * 0.00042 + float2(4.7, -2.1));
    float3 noiseB = riverValleyNoiseGradient(p * 0.0011 + float2(-5.3, 8.2));
    float a = 1.0 - abs(noiseA.x * 2.0 - 1.0);
    float b = 1.0 - abs(noiseB.x * 2.0 - 1.0);
    float2 da = -2.0 * sign(noiseA.x * 2.0 - 1.0) * noiseA.yz * 0.00042;
    float2 db = -2.0 * sign(noiseB.x * 2.0 - 1.0) * noiseB.yz * 0.0011;
    float footBase = 65.0 + 400.0 * smoothstep(0.0, 48280.32, u);
    float footMask = smoothstep(180.0, 2500.0, valley);
    float2 footGradient = float2(0, -400.0 * riverValleySmoothDerivative(0.0, 48280.32, u)) * footMask;
    footGradient += footBase * riverValleySmoothDerivative(180.0, 2500.0, valley) * valleyGradient;
    gradient += footGradient * (0.65 + 0.35 * b) + footBase * footMask * 0.35 * db;
    float band = exp(-pow((u - 48280.32) / 10500.0, 2.0));
    float across = 1.0 - smoothstep(23140.16, 32140.16, abs(p.x));
    float head = smoothstep(350.0, 3000.0, valley);
    float body = 300.0 + 1900.0 * a * a * a + 250.0 * b * b;
    float2 peakGradient = band * across * head * (5700.0 * a * a * da + 500.0 * b * db);
    peakGradient += float2(0, 2.0 * (u - 48280.32) / (10500.0 * 10500.0)) * band * across * head * body;
    peakGradient += float2(-sign(p.x) * riverValleySmoothDerivative(23140.16, 32140.16, abs(p.x)), 0) * band * head * body;
    peakGradient += riverValleySmoothDerivative(350.0, 3000.0, valley) * valleyGradient * band * across * body;
    gradient += peakGradient * smoothstep(1400.0, 4500.0, distance);
    return normalize(float3(-gradient.x, 1.0, -gradient.y));
}

float3 shadeRiverValleyRange(float3 sky, float3 ray, float3 camera, float3 sun, float t, constant RiverValleyFloorProfile& profile) {
    float2 p = camera.xz + ray.xz * t;
    float worldHeight = riverValleyRangeHeight(p, t, profile);
    float height = worldHeight - riverValleyFloorHeight(-p.y, profile);
    float3 normal = riverValleyRangeNormal(p, t, profile);
    // Hit-only sub-ridge detail: backlit faces need rocky variation even when
    // direct sunlight is zero. No extra noise work is paid during ray traversal.
    float2 cragP = p * 0.006 + float2(height * 0.0007, 1.4);
    float3 cragA = riverValleyNoiseGradient(cragP);
    float3 cragB = riverValleyNoiseGradient(cragP * 2.17);
    float2 cragGradient = cragA.yz * 0.65 + cragB.yz * (0.35 * 2.17);
    float detail = 1.0 - smoothstep(6000.0, 16000.0, t);
    normal = normalize(normal + float3(-cragGradient.x, 0, -cragGradient.y) * (0.85 * 0.12 * detail));
    float rock = vnoise2(p * 0.012) * 0.65 + vnoise2(p * 0.027) * 0.35;
    float3 albedo = mix(float3(0.065, 0.13, 0.065), float3(0.24, 0.26, 0.29), smoothstep(400.0, 1200.0, height));
    albedo *= 0.80 + rock * 0.30;
    float snow = smoothstep(1900.0, 2600.0, height + (rock - 0.5) * 350.0) * smoothstep(0.5, 0.82, normal.y);
    albedo = mix(albedo, float3(0.86, 0.91, 0.98), snow);
    float hemisphere = 0.62 + 0.28 * normal.y + 0.20 * rock;
    float3 lit = albedo * (float3(0.30, 0.42, 0.62) * hemisphere + float3(2.65, 2.38, 1.90) * max(0.0, dot(normal, sun)));
    // Use the same near-valley mist as Fog.metal, then add gentle long-range
    // aerial haze. A dark green cutout must not sit behind a milky mesh edge.
    float sunAmount = max(0.0, dot(ray, sun));
    float3 mist = mix(float3(0.410, 0.575, 0.755), float3(0.920, 0.740, 0.490), pow(sunAmount, 3.0) * 0.58);
    float heightFade = exp(-max(0.0, worldHeight - camera.y + 8.0) * 0.013);
    float density = 0.00065 * (0.72 + 0.40 * heightFade);
    float nearMist = 1.0 - exp(-pow(1000.0 * density, 1.38));
    float aerial = clamp(1.0 - exp(-max(0.0, t - 1000.0) * 0.000018), 0.0, 0.80);
    return mix(mix(lit, mist, nearMist), sky, aerial);
}
