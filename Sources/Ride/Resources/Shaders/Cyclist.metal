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
