import Foundation
import simd

/// Procedural builder for baroque Sky Island landmarks (citadels, ribbed sanctuary domes, ruined cliff towers,
/// broken aqueduct arches, stepped temple colonnades, natural karst rock pinnacles), hanging vine/root curtains,
/// and secondary multi-tiered waterfalls.
///
/// Material encoding (consumed by `World.metal` when `style == 3`):
/// - Weathered baroque masonry: `matID = 2` (`RideMaterialID.gate`), `extra.y = mossiness [0..1]`,
///   `extra.z = surfaceRole (0 = ashlar wall, 0.5 = carved trim/arch, 1.0 = weathered roof/dome)`, `extra.w = 0.0` (`< 0.5`).
/// - Natural stratified karst crag pinnacle: `matID = 2`, `extra.y = paletteIdx / 5.0`, `extra.z = -1.0`, `extra.w = 0.0`.
/// - Hanging roots & trailing vines: `matID = 3` (`RideMaterialID.propTree`), `extra.y = vineKind (0 = root, 1 = vine)`,
///   `extra.z = hangFrac [0..1]`, `extra.w = 1.0` (`>= 0.5`).
enum SkyIslandBaroqueBuilder {

    // MARK: - Public Entry Points

    /// Appends all planned architectural structures and sculptural karst crags for `island` into `out`.
    /// Every vertex stays strictly inside its `SkyIslandStructureBound` cylinder (and therefore inside `localSolidTopY`
    /// and `hullRadius`), with foundations embedded to `bound.foundationLocalY` below the lowest downhill perimeter ground!
    static func appendStructures(
        for island: SkyIsland,
        isFarLOD: Bool,
        into out: inout [RideVertex]
    ) {
        guard !island.structures.isEmpty else { return }
        let stonePalette = masonryPalette(for: island.palette)
        let center = island.worldPosition

        for bound in island.structures {
            let baseY = min(bound.baseLocalY, bound.foundationLocalY)
            var rng = BaroqueRNG(seed: UInt64(bound.seed) ^ 0xA5A5_1337)

            var ctx = StructureEmitContext(
                islandCenter: center,
                bound: bound,
                foundationLocalY: baseY,
                palette: island.palette,
                stone: stonePalette,
                isFarLOD: isFarLOD,
                out: []
            )
            ctx.out.reserveCapacity(isFarLOD ? 180 : 900)

            switch bound.kind {
            case .citadelKeep:
                emitCitadelKeep(ctx: &ctx, rng: &rng)
            case .spireCluster:
                emitSpireCluster(ctx: &ctx, rng: &rng)
            case .ribbedDome:
                emitRibbedDome(ctx: &ctx, rng: &rng)
            case .cliffTower:
                emitCliffTower(ctx: &ctx, rng: &rng)
            case .ruinedArch:
                emitRuinedArch(ctx: &ctx, rng: &rng)
            case .terracedPlinth:
                emitTerracedPlinth(ctx: &ctx, rng: &rng)
            case .karstPinnacle:
                emitKarstPinnacle(ctx: &ctx, rng: &rng)
            case .brokenObelisk:
                emitBrokenObelisk(ctx: &ctx, rng: &rng)
            }

            out.append(contentsOf: ctx.out)
        }
    }

    /// Appends hanging root curtains, dangling cliff-edge vines, and shaggy overhanging moss skirts (Near LOD only).
    /// Every vertex is strictly clamped inside `localUndersideFloorY` and `hullRadius` for zero flight clipping!
    static func appendHangingRootsAndVines(
        for island: SkyIsland,
        into out: inout [RideVertex]
    ) {
        guard !island.isOuterVista, island.archetype.hasHangingVines else { return }
        var rng = BaroqueRNG(seed: island.seed ^ 0x71DE_F01A)
        let center = island.worldPosition
        let R = island.topRadius
        let D = island.depth
        let tier = island.sizeTier

        // 1. Dangling vine & gnarled hanging root ribbons cascading beneath the cliff rim & keels (Image 2 & Image 3!)
        let strandCount: Int = switch (island.archetype, tier) {
        case (.ruinSanctuary, .mega): 46
        case (.ruinSanctuary, .medium): 26
        case (.ruinSanctuary, .small): 12
        case (.shaggyGrove, .mega): 40
        case (.shaggyGrove, .medium): 24
        case (.shaggyGrove, .small): 14
        case (.terracedCascades, .mega): 32
        case (.terracedCascades, .medium): 18
        case (.baroqueCitadel, .mega): 28
        case (.baroqueCitadel, .medium): 16
        default: 10
        }

        let vineTint: SIMD3<Float> = switch island.palette {
        case .baroqueOchre: SIMD3<Float>(0.24, 0.36, 0.11)
        case .wildShaggyMeadow: SIMD3<Float>(0.18, 0.40, 0.10)
        case .overgrownEmerald: SIMD3<Float>(0.10, 0.31, 0.12)
        case .mistyKarst: SIMD3<Float>(0.16, 0.34, 0.16)
        case .obsidianBasalt: SIMD3<Float>(0.14, 0.36, 0.14)
        case .alpineSlate: SIMD3<Float>(0.12, 0.30, 0.12)
        }
        let rootTint = SIMD3<Float>(0.24, 0.19, 0.13)

        for i in 0..<strandCount {
            let ang = (Float(i) / Float(strandCount)) * .pi * 2.0 + rng.nextRange(-0.08, 0.08)
            // Avoid hanging vines straight through the primary waterfall spillway
            if island.hasWaterfall {
                let dAng = atan2(sin(ang - island.waterfallAngle), cos(ang - island.waterfallAngle))
                if abs(dAng) < 0.16 { continue }
            }
            let rimN = max(0.70, SkyIsland.radialNoise(angle: ang, ringFrac: 0.0, seed: island.seed))
            // Place alternating outer rim tendrils (0.94..1.00) and deeper underside root curtains (0.58..0.88)
            let isOuterVine = (i % 3 != 0)
            let radFrac: Float = isOuterVine ? rng.nextRange(0.92, 0.99) : rng.nextRange(0.56, 0.86)
            let rad = R * rimN * radFrac
            let lx = cos(ang) * rad
            let lz = sin(ang) * rad

            let bellyY = island.undersideSurfaceY(localX: lx, localZ: lz)
            let floorY = island.localUndersideFloorY(localX: lx, localZ: lz)
            let startLocalY: Float
            if isOuterVine {
                let topY = island.topSurfaceDetails(localX: lx, localZ: lz).y
                startLocalY = min(topY - 0.6, max(bellyY + 1.5, -1.5))
            } else {
                startLocalY = bellyY + 1.6
            }

            let maxAvailDrop = max(0.0, (startLocalY - floorY) - 1.2)
            let desiredLen: Float = (tier == .mega)
                ? rng.nextRange(18.0, min(58.0, D * 0.28))
                : ((tier == .medium) ? rng.nextRange(12.0, min(36.0, D * 0.30)) : rng.nextRange(5.0, min(16.0, D * 0.34)))
            let strandLen = min(maxAvailDrop, desiredLen)
            guard strandLen >= 3.5 else { continue }

            let isVine = isOuterVine || rng.nextUnit() < 0.55
            let baseW: Float = (tier == .mega) ? rng.nextRange(2.8, 5.4) : ((tier == .medium) ? rng.nextRange(1.6, 3.2) : rng.nextRange(0.95, 1.75))
            let segs = 4
            let tang = SIMD3<Float>(-sin(ang), 0.0, cos(ang))
            let outDir = SIMD3<Float>(cos(ang), 0.0, sin(ang))
            let swayPhase = rng.nextRange(0, .pi * 2.0)
            let swayAmp = baseW * rng.nextRange(0.45, 1.15)
            let colRGB = isVine ? vineTint : rootTint
            let kindVal: Float = isVine ? 1.0 : 0.0

            // Build crossed double-ribbon strip so each hanging tendril reads cleanly from all 360° camera angles!
            let ribDirs: [SIMD3<Float>] = [tang, simd_normalize(tang * 0.5 + outDir * 0.866)]
            for ribAxis in ribDirs {
                var prevL = SIMD3<Float>.zero
                var prevR = SIMD3<Float>.zero
                var prevH: Float = 0.0
                var hasPrev = false

                for k in 0...segs {
                    let h = Float(k) / Float(segs)
                    let curLocalY = startLocalY - strandLen * h
                    let taper = max(0.14, 1.0 - h * 0.84)
                    let hw = baseW * 0.5 * taper
                    let drift = sin(h * .pi * 1.6 + swayPhase) * swayAmp * h
                    let curLX = lx + ribAxis.x * drift * 0.35
                    let curLZ = lz + ribAxis.z * drift * 0.35

                    // Strict small-island hull clamp & medium/mega floor clamp on both ribbon edges!
                    var pL = SIMD3<Float>(curLX - ribAxis.x * hw, curLocalY, curLZ - ribAxis.z * hw)
                    var pR = SIMD3<Float>(curLX + ribAxis.x * hw, curLocalY, curLZ + ribAxis.z * hw)
                    if tier == .small {
                        let maxR = max(1.0, island.hullRadius(atLocalY: curLocalY) - 0.55)
                        let rL = hypot(pL.x, pL.z)
                        if rL > maxR { pL.x *= maxR / rL; pL.z *= maxR / rL }
                        let rR = hypot(pR.x, pR.z)
                        if rR > maxR { pR.x *= maxR / rR; pR.z *= maxR / rR }
                    } else {
                        let fL = island.localUndersideFloorY(localX: pL.x, localZ: pL.z) + 0.6
                        let fR = island.localUndersideFloorY(localX: pR.x, localZ: pR.z) + 0.6
                        pL.y = max(pL.y, fL)
                        pR.y = max(pR.y, fR)
                    }

                    let wL = center + pL
                    let wR = center + pR
                    if hasPrev {
                        let n = simd_normalize(simd_cross(ribAxis, SIMD3<Float>(0, -1, 0)))
                        let c0 = SIMD4<Float>(colRGB.x, colRGB.y, colRGB.z, 0.85 - prevH * 0.25)
                        let c1 = SIMD4<Float>(colRGB.x * 0.88, colRGB.y * 0.92, colRGB.z * 0.88, 0.85 - h * 0.25)
                        let e0 = SIMD4<Float>(RideMaterialID.propTree.rawValue, kindVal, prevH, 1.0)
                        let e1 = SIMD4<Float>(RideMaterialID.propTree.rawValue, kindVal, h, 1.0)
                        // Front & back faces so hanging tendrils are visible from any approach direction
                        out.append(RideVertex(position: prevL, normal: n, color: c0, uv: SIMD2(0, prevH), extra: e0))
                        out.append(RideVertex(position: wL, normal: n, color: c1, uv: SIMD2(0, h), extra: e1))
                        out.append(RideVertex(position: prevR, normal: n, color: c0, uv: SIMD2(1, prevH), extra: e0))

                        out.append(RideVertex(position: prevR, normal: n, color: c0, uv: SIMD2(1, prevH), extra: e0))
                        out.append(RideVertex(position: wL, normal: n, color: c1, uv: SIMD2(0, h), extra: e1))
                        out.append(RideVertex(position: wR, normal: n, color: c1, uv: SIMD2(1, h), extra: e1))

                        out.append(RideVertex(position: prevL, normal: -n, color: c0, uv: SIMD2(0, prevH), extra: e0))
                        out.append(RideVertex(position: prevR, normal: -n, color: c0, uv: SIMD2(1, prevH), extra: e0))
                        out.append(RideVertex(position: wL, normal: -n, color: c1, uv: SIMD2(0, h), extra: e1))

                        out.append(RideVertex(position: prevR, normal: -n, color: c0, uv: SIMD2(1, prevH), extra: e0))
                        out.append(RideVertex(position: wR, normal: -n, color: c1, uv: SIMD2(1, h), extra: e1))
                        out.append(RideVertex(position: wL, normal: -n, color: c1, uv: SIMD2(0, h), extra: e1))
                    }
                    prevL = wL
                    prevR = wR
                    prevH = h
                    hasPrev = true
                }
            }
        }
    }

    /// Appends translucent cascading waterfall curtains (`effectKind == 0`) for an island's secondary waterfalls,
    /// raycasting against the island's emitted terrain/cliff triangles so zero rows clip behind overhanging fluted ribs!
    static func appendSecondaryWaterfalls(
        for island: SkyIsland,
        islandTriangles: ArraySlice<RideVertex>,
        into out: inout [RideVertex]
    ) {
        guard !island.secondaryWaterfalls.isEmpty else { return }
        let center = island.worldPosition

        for (wIdx, wf) in island.secondaryWaterfalls.enumerated() {
            let dir = SIMD3<Float>(cos(wf.angle), 0.0, sin(wf.angle))
            let tang = SIMD3<Float>(-sin(wf.angle), 0.0, cos(wf.angle))
            let startC = center + SIMD3<Float>(wf.lipXZ.x, wf.lipLocalY, wf.lipXZ.y)
            let halfW = max(2.2, wf.width * 0.5)
            let drop = max(28.0, wf.drop)
            let outReach = max(9.5, min(26.0, island.topRadius * 0.055))
            let phase = Float((island.seed >> 11) & 0xFF) * 0.13 + Float(wIdx) * 1.9

            // Prefilter emitted terrain/cliff triangles near this waterfall sector for fast outward cliff clearance!
            struct LocalTri {
                let a, b, c: SIMD3<Float>
                let minY, maxY: Float
                let minTan, maxTan: Float
            }
            let tanLimit = halfW * 2.1 + 26.0
            let minYLimit = startC.y - drop - 14.0
            var localTris: [LocalTri] = []
            localTris.reserveCapacity(192)
            var ti = islandTriangles.startIndex
            let tEnd = islandTriangles.endIndex
            while ti + 2 < tEnd {
                let a = islandTriangles[ti].position
                let b = islandTriangles[ti + 1].position
                let c = islandTriangles[ti + 2].position
                ti += 3
                let maxY = max(a.y, max(b.y, c.y))
                if maxY < minYLimit { continue }
                let dMax = max(simd_dot(a - startC, dir), max(simd_dot(b - startC, dir), simd_dot(c - startC, dir)))
                if dMax < -36.0 { continue }
                let tA = simd_dot(a - startC, tang)
                let tB = simd_dot(b - startC, tang)
                let tC = simd_dot(c - startC, tang)
                let minTan = min(tA, min(tB, tC))
                let maxTan = max(tA, max(tB, tC))
                if maxTan < -tanLimit || minTan > tanLimit { continue }
                localTris.append(LocalTri(a: a, b: b, c: c, minY: min(a.y, min(b.y, c.y)), maxY: maxY, minTan: minTan, maxTan: maxTan))
            }

            func maxRockReach(at pt: SIMD3<Float>) -> Float? {
                let rayOrig = pt - dir * 160.0
                let py = pt.y
                let pTan = simd_dot(pt - startC, tang)
                var bestS: Float? = nil
                for tri in localTris {
                    if py < tri.minY - 0.05 || py > tri.maxY + 0.05 { continue }
                    if pTan < tri.minTan - 0.05 || pTan > tri.maxTan + 0.05 { continue }
                    let e1 = tri.b - tri.a
                    let e2 = tri.c - tri.a
                    let h = simd_cross(dir, e2)
                    let det = simd_dot(e1, h)
                    if abs(det) < 1e-7 { continue }
                    let invDet = 1.0 / det
                    let s = rayOrig - tri.a
                    let u = invDet * simd_dot(s, h)
                    if u < -1e-4 || u > 1.0 + 1e-4 { continue }
                    let q = simd_cross(s, e1)
                    let v = invDet * simd_dot(dir, q)
                    if v < -1e-4 || (u + v) > 1.0 + 1e-4 { continue }
                    let tRay = invDet * simd_dot(e2, q)
                    if tRay >= 0.0 {
                        let hitPt = rayOrig + dir * tRay
                        let hitS = simd_dot(hitPt - startC, dir)
                        bestS = bestS.map { max($0, hitS) } ?? hitS
                    }
                }
                return bestS
            }

            let vs: [Float] = [0.0, 0.03, 0.08, 0.15, 0.25, 0.38, 0.52, 0.67, 0.83, 1.0]
            var leftPts: [SIMD3<Float>] = []
            var centerPts: [SIMD3<Float>] = []
            var rightPts: [SIMD3<Float>] = []
            leftPts.reserveCapacity(vs.count)
            centerPts.reserveCapacity(vs.count)
            rightPts.reserveCapacity(vs.count)

            var minReachSoFar: Float = 0.0
            for (rowIdx, t) in vs.enumerated() {
                let horiz = pow(t, 0.42) * outReach + 2.2 * sin(t * .pi)
                let yDrop = -pow(t, 1.32) * drop
                let flare = 1.0 + t * 0.62
                let w = halfW * flare
                var mid = startC + dir * max(horiz, minReachSoFar) + SIMD3<Float>(0, yDrop, 0)
                let bow = dir * (w * 0.38)
                var cPt = mid + bow
                var lPt = mid - tang * w
                var rPt = mid + tang * w

                // Ensure every row (including row 0 lip & overhanging fluted cliff brows!) clears solid rock!
                let clearancePad: Float = (rowIdx == 0) ? 0.8 : 1.6
                var rowPush: Float = 0.0
                for probe in [lPt, cPt, rPt, 0.5 * (lPt + cPt), 0.5 * (cPt + rPt)] {
                    if let rockS = maxRockReach(at: probe) {
                        let curS = simd_dot(probe - startC, dir)
                        let needed = (rockS + clearancePad) - curS
                        if needed > rowPush { rowPush = needed }
                    }
                }
                if rowPush > 0.0 {
                    mid += dir * rowPush
                    cPt += dir * rowPush
                    lPt += dir * rowPush
                    rPt += dir * rowPush
                }
                minReachSoFar = max(minReachSoFar, simd_dot(mid - startC, dir))
                centerPts.append(cPt)
                leftPts.append(lPt)
                rightPts.append(rPt)
            }

            // Second pass: ensure triangle interiors between consecutive rows (especially over curved overhanging cliff brows!)
            // also stay strictly clear of emitted rock triangles (pushing both bounding rows forward if any interior grazes rock).
            for i in 0..<(vs.count - 1) {
                let rowPad: Float = (i == 0) ? 1.0 : 1.4
                let quads: [(SIMD3<Float>, SIMD3<Float>, SIMD3<Float>, SIMD3<Float>)] = [
                    (leftPts[i], centerPts[i], leftPts[i + 1], centerPts[i + 1]),
                    (centerPts[i], rightPts[i], centerPts[i + 1], rightPts[i + 1])
                ]
                var extraPush: Float = 0.0
                for (a, b, c, d) in quads {
                    let interiorProbes: [SIMD3<Float>] = [
                        (a + b + c) / 3.0,
                        (b + c + d) / 3.0,
                        a * (2.0 / 3.0) + b * (1.0 / 6.0) + c * (1.0 / 6.0),
                        c * (2.0 / 3.0) + a * (1.0 / 6.0) + b * (1.0 / 6.0),
                        b * (2.0 / 3.0) + c * (1.0 / 6.0) + d * (1.0 / 6.0),
                        d * (2.0 / 3.0) + b * (1.0 / 6.0) + c * (1.0 / 6.0),
                        0.5 * (a + c),
                        0.5 * (b + d)
                    ]
                    for probe in interiorProbes {
                        if let rockS = maxRockReach(at: probe) {
                            let curS = simd_dot(probe - startC, dir)
                            let needed = (rockS + rowPad) - curS
                            if needed > extraPush { extraPush = needed }
                        }
                    }
                }
                if extraPush > 0.0 {
                    let delta = dir * extraPush
                    leftPts[i] += delta; centerPts[i] += delta; rightPts[i] += delta
                    leftPts[i + 1] += delta; centerPts[i + 1] += delta; rightPts[i + 1] += delta
                }
            }

            let whiteCol = SIMD4<Float>(0.90, 0.97, 1.0, 1.0)
            let nL = simd_normalize(dir * 0.85 - tang * 0.52 + SIMD3<Float>(0, 0.12, 0))
            let nR = simd_normalize(dir * 0.85 + tang * 0.52 + SIMD3<Float>(0, 0.12, 0))
            for i in 0..<(vs.count - 1) {
                let v0 = vs[i], v1 = vs[i + 1]
                let ex0 = SIMD4<Float>(0.0, v0, phase, drop)
                let ex1 = SIMD4<Float>(0.0, v1, phase, drop)
                let strips: [(a: SIMD3<Float>, b: SIMD3<Float>, c: SIMD3<Float>, d: SIMD3<Float>, uA: Float, uB: Float, n: SIMD3<Float>)] = [
                    (leftPts[i], centerPts[i], leftPts[i + 1], centerPts[i + 1], 0.0, 0.5, nL),
                    (centerPts[i], rightPts[i], centerPts[i + 1], rightPts[i + 1], 0.5, 1.0, nR)
                ]
                for st in strips {
                    // Front & back faces so secondary waterfalls shine from every viewing azimuth!
                    out.append(RideVertex(position: st.a, normal: st.n, color: whiteCol, uv: SIMD2(st.uA, v0), extra: ex0))
                    out.append(RideVertex(position: st.c, normal: st.n, color: whiteCol, uv: SIMD2(st.uA, v1), extra: ex1))
                    out.append(RideVertex(position: st.b, normal: st.n, color: whiteCol, uv: SIMD2(st.uB, v0), extra: ex0))

                    out.append(RideVertex(position: st.b, normal: st.n, color: whiteCol, uv: SIMD2(st.uB, v0), extra: ex0))
                    out.append(RideVertex(position: st.c, normal: st.n, color: whiteCol, uv: SIMD2(st.uA, v1), extra: ex1))
                    out.append(RideVertex(position: st.d, normal: st.n, color: whiteCol, uv: SIMD2(st.uB, v1), extra: ex1))

                    out.append(RideVertex(position: st.a, normal: -st.n, color: whiteCol, uv: SIMD2(st.uA, v0), extra: ex0))
                    out.append(RideVertex(position: st.b, normal: -st.n, color: whiteCol, uv: SIMD2(st.uB, v0), extra: ex0))
                    out.append(RideVertex(position: st.c, normal: -st.n, color: whiteCol, uv: SIMD2(st.uA, v1), extra: ex1))

                    out.append(RideVertex(position: st.b, normal: -st.n, color: whiteCol, uv: SIMD2(st.uB, v0), extra: ex0))
                    out.append(RideVertex(position: st.d, normal: -st.n, color: whiteCol, uv: SIMD2(st.uB, v1), extra: ex1))
                    out.append(RideVertex(position: st.c, normal: -st.n, color: whiteCol, uv: SIMD2(st.uA, v1), extra: ex1))
                }
            }
        }
    }

    // MARK: - Masonry Palette & Context

    private struct MasonryPalette {
        let wall: SIMD3<Float>
        let trim: SIMD3<Float>
        let roof: SIMD3<Float>
    }

    private static func masonryPalette(for palette: SkyIslandPalette) -> MasonryPalette {
        switch palette {
        case .baroqueOchre:
            // Warm weathered golden-travertine citadel stone & dark aged slate/bronze spires (Image 1!)
            return MasonryPalette(
                wall: SIMD3<Float>(0.68, 0.59, 0.46),
                trim: SIMD3<Float>(0.54, 0.46, 0.36),
                roof: SIMD3<Float>(0.24, 0.27, 0.30)
            )
        case .overgrownEmerald:
            // Pale weathered limestone ruin stone & aged verdigris-copper/mossy stone domes (Image 3!)
            return MasonryPalette(
                wall: SIMD3<Float>(0.62, 0.63, 0.58),
                trim: SIMD3<Float>(0.48, 0.50, 0.46),
                roof: SIMD3<Float>(0.36, 0.44, 0.40)
            )
        case .mistyKarst:
            return MasonryPalette(
                wall: SIMD3<Float>(0.72, 0.71, 0.67),
                trim: SIMD3<Float>(0.56, 0.56, 0.53),
                roof: SIMD3<Float>(0.32, 0.38, 0.44)
            )
        case .obsidianBasalt:
            return MasonryPalette(
                wall: SIMD3<Float>(0.36, 0.37, 0.42),
                trim: SIMD3<Float>(0.52, 0.44, 0.34),
                roof: SIMD3<Float>(0.22, 0.26, 0.34)
            )
        case .wildShaggyMeadow, .alpineSlate:
            return MasonryPalette(
                wall: SIMD3<Float>(0.58, 0.57, 0.54),
                trim: SIMD3<Float>(0.45, 0.44, 0.42),
                roof: SIMD3<Float>(0.28, 0.31, 0.35)
            )
        }
    }

    private struct StructureEmitContext {
        let islandCenter: SIMD3<Float>
        let bound: SkyIslandStructureBound
        let foundationLocalY: Float
        let palette: SkyIslandPalette
        let stone: MasonryPalette
        let isFarLOD: Bool
        var out: [RideVertex]

        @inline(__always)
        func toWorld(_ localOffset: SIMD3<Float>) -> SIMD3<Float> {
            // Rotate localOffset.xz by bound.yaw around bound.centerXZ and clamp strictly inside bound cylinder!
            let c = cos(bound.yaw), s = sin(bound.yaw)
            var rx = localOffset.x * c - localOffset.z * s
            var rz = localOffset.x * s + localOffset.z * c
            let maxR = max(0.5, bound.radius - 0.12)
            let d = hypot(rx, rz)
            if d > maxR {
                let sc = maxR / d
                rx *= sc
                rz *= sc
            }
            let clampedY = min(bound.topLocalY - 0.05, max(foundationLocalY, localOffset.y))
            return islandCenter + SIMD3<Float>(bound.centerXZ.x + rx, clampedY, bound.centerXZ.y + rz)
        }

        mutating func addTri(
            _ a: SIMD3<Float>,
            _ b: SIMD3<Float>,
            _ c: SIMD3<Float>,
            color: SIMD3<Float>,
            aoA: Float = 1.0,
            aoB: Float = 1.0,
            aoC: Float = 1.0,
            mossA: Float = 0.2,
            mossB: Float = 0.2,
            mossC: Float = 0.2,
            role: Float = 0.0,
            uvA: SIMD2<Float> = SIMD2(0, 0),
            uvB: SIMD2<Float> = SIMD2(1, 0),
            uvC: SIMD2<Float> = SIMD2(0.5, 1)
        ) {
            let wa = toWorld(a)
            let wb = toWorld(b)
            let wc = toWorld(c)
            let cr = simd_cross(wb - wa, wc - wa)
            let lenSq = simd_length_squared(cr)
            guard lenSq > 1e-8 else { return }
            let n = cr / sqrt(lenSq)
            let mat = RideMaterialID.gate.rawValue
            out.append(RideVertex(position: wa, normal: n, color: SIMD4(color.x, color.y, color.z, aoA), uv: uvA, extra: SIMD4(mat, mossA, role, 0.0)))
            out.append(RideVertex(position: wb, normal: n, color: SIMD4(color.x, color.y, color.z, aoB), uv: uvB, extra: SIMD4(mat, mossB, role, 0.0)))
            out.append(RideVertex(position: wc, normal: n, color: SIMD4(color.x, color.y, color.z, aoC), uv: uvC, extra: SIMD4(mat, mossC, role, 0.0)))
        }

        /// Emits a quad given in outward-CCW `(botLeft, topLeft, topRight, botRight)` order, keeping `aoBot`/`mossBot`
        /// on the bottom edge `(p00, p01)` and `aoTop`/`mossTop` on the top edge `(p10, p11)`, with `uv.x` running
        /// horizontally across the facet and `uv.y` running vertically from base to top!
        mutating func addQuad(
            _ p00: SIMD3<Float>,
            _ p10: SIMD3<Float>,
            _ p11: SIMD3<Float>,
            _ p01: SIMD3<Float>,
            color: SIMD3<Float>,
            aoBot: Float = 0.80,
            aoTop: Float = 1.0,
            mossBot: Float = 0.42,
            mossTop: Float = 0.12,
            role: Float = 0.0
        ) {
            addTri(p00, p10, p11, color: color, aoA: aoBot, aoB: aoTop, aoC: aoTop, mossA: mossBot, mossB: mossTop, mossC: mossTop, role: role, uvA: SIMD2(0, 0), uvB: SIMD2(0, 1), uvC: SIMD2(1, 1))
            addTri(p00, p11, p01, color: color, aoA: aoBot, aoB: aoTop, aoC: aoBot, mossA: mossBot, mossB: mossTop, mossC: mossBot, role: role, uvA: SIMD2(0, 0), uvB: SIMD2(1, 1), uvC: SIMD2(1, 0))
        }

        /// Emits a tapered polygonal stone prism/shaft with optional cap and uneven ruined top rim.
        mutating func addPrism(
            cx: Float,
            cz: Float,
            yBot: Float,
            yTop: Float,
            rBot: Float,
            rTop: Float,
            sides: Int,
            angleOffset: Float = 0.0,
            color: SIMD3<Float>,
            role: Float = 0.0,
            mossBot: Float = 0.55,
            mossTop: Float = 0.15,
            capTop: Bool = true,
            ruinJaggedAmp: Float = 0.0,
            ruinSeed: UInt32 = 0
        ) {
            guard sides >= 3, yTop > yBot + 0.1, rBot > 0.1 else { return }
            var topYs = [Float](repeating: yTop, count: sides)
            if ruinJaggedAmp > 0.01 {
                for k in 0..<sides {
                    let h = Float(((ruinSeed &+ UInt32(k * 73)) &* 2654435761) >> 24) / 255.0
                    topYs[k] = max(yBot + 1.0, yTop - ruinJaggedAmp * h)
                }
            }
            let topCenterY = topYs.reduce(0, +) / Float(sides)
            for k in 0..<sides {
                let kNext = (k + 1) % sides
                let a0 = angleOffset + (Float(k) / Float(sides)) * .pi * 2.0
                let a1 = angleOffset + (Float(kNext) / Float(sides)) * .pi * 2.0
                let b0 = SIMD3<Float>(cx + cos(a0) * rBot, yBot, cz + sin(a0) * rBot)
                let b1 = SIMD3<Float>(cx + cos(a1) * rBot, yBot, cz + sin(a1) * rBot)
                let t0 = SIMD3<Float>(cx + cos(a0) * rTop, topYs[k], cz + sin(a0) * rTop)
                let t1 = SIMD3<Float>(cx + cos(a1) * rTop, topYs[kNext], cz + sin(a1) * rTop)
                // Outward CCW winding when viewed from outside: (b0, t0, t1) & (b0, t1, b1)
                addQuad(b0, t0, t1, b1, color: color, aoBot: 0.72, aoTop: 1.0, mossBot: mossBot, mossTop: mossTop, role: role)
                if capTop {
                    let tc = SIMD3<Float>(cx, topCenterY, cz)
                    addTri(t0, tc, t1, color: color * 0.94, aoA: 0.94, aoB: 0.98, aoC: 0.94, mossA: mossTop + 0.15, mossB: mossTop + 0.25, mossC: mossTop + 0.15, role: role)
                }
            }
        }

        /// Emits a steep pointed polygonal spire / conical roof!
        mutating func addSpire(
            cx: Float,
            cz: Float,
            yBase: Float,
            yTip: Float,
            radius: Float,
            sides: Int,
            angleOffset: Float = 0.0,
            color: SIMD3<Float>,
            role: Float = 1.0,
            mossBase: Float = 0.18,
            mossTip: Float = 0.02
        ) {
            guard sides >= 3, yTip > yBase + 0.2, radius > 0.1 else { return }
            let tip = SIMD3<Float>(cx, yTip, cz)
            for k in 0..<sides {
                let kNext = (k + 1) % sides
                let a0 = angleOffset + (Float(k) / Float(sides)) * .pi * 2.0
                let a1 = angleOffset + (Float(kNext) / Float(sides)) * .pi * 2.0
                let b0 = SIMD3<Float>(cx + cos(a0) * radius, yBase, cz + sin(a0) * radius)
                let b1 = SIMD3<Float>(cx + cos(a1) * radius, yBase, cz + sin(a1) * radius)
                addTri(b0, tip, b1, color: color, aoA: 0.84, aoB: 1.0, aoC: 0.84, mossA: mossBase, mossB: mossTip, mossC: mossBase, role: role, uvA: SIMD2(0, 0), uvB: SIMD2(0.5, 1), uvC: SIMD2(1, 0))
            }
        }

        /// Emits a multi-ring curved pointed baroque / temple ribbed dome (Image 3 iconic silhouette!).
        mutating func addPointedDome(
            cx: Float,
            cz: Float,
            yBase: Float,
            domeHeight: Float,
            baseRadius: Float,
            sides: Int,
            rings: Int,
            color: SIMD3<Float>,
            role: Float = 1.0
        ) {
            guard sides >= 5, rings >= 2, domeHeight > 0.5 else { return }
            func ringRadius(_ t: Float) -> Float {
                // Subtle baroque ogive/onion swell at t ~ 0.22 tapering crisply to a pointed apex at t = 1!
                let swell = 1.0 + 0.09 * sin(t * .pi)
                return baseRadius * pow(max(0.0, 1.0 - t * t), 0.72) * swell
            }
            for ri in 0..<rings {
                let t0 = Float(ri) / Float(rings)
                let t1 = Float(ri + 1) / Float(rings)
                let y0 = yBase + domeHeight * t0
                let y1 = yBase + domeHeight * t1
                let r0 = ringRadius(t0)
                let r1 = (ri == rings - 1) ? 0.0 : ringRadius(t1)
                let m0 = 0.26 * (1.0 - t0)
                let m1 = 0.26 * (1.0 - t1)
                for k in 0..<sides {
                    let kNext = (k + 1) % sides
                    let a0 = (Float(k) / Float(sides)) * .pi * 2.0
                    let a1 = (Float(kNext) / Float(sides)) * .pi * 2.0
                    let p00 = SIMD3<Float>(cx + cos(a0) * r0, y0, cz + sin(a0) * r0)
                    let p10 = SIMD3<Float>(cx + cos(a1) * r0, y0, cz + sin(a1) * r0)
                    if ri == rings - 1 {
                        let apex = SIMD3<Float>(cx, y1, cz)
                        addTri(p00, apex, p10, color: color, aoA: 0.90, aoB: 1.0, aoC: 0.90, mossA: m0, mossB: 0.04, mossC: m0, role: role, uvA: SIMD2(0, 0), uvB: SIMD2(0.5, 1), uvC: SIMD2(1, 0))
                    } else {
                        let p01 = SIMD3<Float>(cx + cos(a0) * r1, y1, cz + sin(a0) * r1)
                        let p11 = SIMD3<Float>(cx + cos(a1) * r1, y1, cz + sin(a1) * r1)
                        addQuad(p00, p01, p11, p10, color: color, aoBot: 0.82 + 0.14 * t0, aoTop: 0.82 + 0.14 * t1, mossBot: m0, mossTop: m1, role: role)
                    }
                }
            }
        }

        /// Emits an oriented rectangular stone wall / buttress / nave block.
        mutating func addBox(
            cx: Float,
            cz: Float,
            yBot: Float,
            yTop: Float,
            halfX: Float,
            halfZ: Float,
            yaw: Float,
            color: SIMD3<Float>,
            role: Float = 0.0,
            mossBot: Float = 0.50,
            mossTop: Float = 0.14
        ) {
            let cs = cos(yaw), sn = sin(yaw)
            func corner(_ dx: Float, _ dz: Float, _ y: Float) -> SIMD3<Float> {
                SIMD3<Float>(cx + dx * cs - dz * sn, y, cz + dx * sn + dz * cs)
            }
            let b0 = corner(-halfX, -halfZ, yBot)
            let b1 = corner( halfX, -halfZ, yBot)
            let b2 = corner( halfX,  halfZ, yBot)
            let b3 = corner(-halfX,  halfZ, yBot)
            let t0 = corner(-halfX, -halfZ, yTop)
            let t1 = corner( halfX, -halfZ, yTop)
            let t2 = corner( halfX,  halfZ, yTop)
            let t3 = corner(-halfX,  halfZ, yTop)

            addQuad(b0, t0, t1, b1, color: color, mossBot: mossBot, mossTop: mossTop, role: role)
            addQuad(b1, t1, t2, b2, color: color, mossBot: mossBot, mossTop: mossTop, role: role)
            addQuad(b2, t2, t3, b3, color: color, mossBot: mossBot, mossTop: mossTop, role: role)
            addQuad(b3, t3, t0, b0, color: color, mossBot: mossBot, mossTop: mossTop, role: role)
            // Top cap
            addQuad(t0, t3, t2, t1, color: color * 0.94, aoBot: 0.95, aoTop: 0.95, mossBot: mossTop + 0.15, mossTop: mossTop + 0.15, role: role)
        }
    }

    // MARK: - 1. Baroque Citadel Keep (Image 1 Multi-Spire Skyline!)

    private static func emitCitadelKeep(ctx: inout StructureEmitContext, rng: inout BaroqueRNG) {
        let R = ctx.bound.radius
        let H = ctx.bound.height
        let baseY = ctx.bound.baseLocalY
        let fY = ctx.foundationLocalY
        let wallCol = ctx.stone.wall
        let trimCol = ctx.stone.trim
        let roofCol = ctx.stone.roof

        // Lower battered bastion terrace platform emerging organically from the cliff crown
        let bastionTopY = baseY + H * 0.24
        ctx.addPrism(cx: 0, cz: 0, yBot: fY, yTop: bastionTopY, rBot: R * 0.94, rTop: R * 0.84, sides: ctx.isFarLOD ? 6 : 8, angleOffset: 0.2, color: wallCol, role: 0.0, mossBot: 0.72, mossTop: 0.22)

        // Upper recessed citadel courtyard & main cathedral nave block
        let keepTopY = baseY + H * 0.56
        ctx.addBox(cx: 0, cz: 0, yBot: bastionTopY - 2.0, yTop: keepTopY, halfX: R * 0.44, halfZ: R * 0.24, yaw: 0.0, color: wallCol, role: 0.0, mossBot: 0.35, mossTop: 0.10)
        // Cross transept wing for intricate baroque silhouette
        ctx.addBox(cx: -R * 0.06, cz: 0, yBot: bastionTopY - 2.0, yTop: keepTopY - H * 0.05, halfX: R * 0.20, halfZ: R * 0.42, yaw: 0.0, color: wallCol * 0.97, role: 0.0, mossBot: 0.35, mossTop: 0.12)

        // Tall soaring central gothic cathedral spire!
        let mainShaftTop = baseY + H * 0.72
        let mainSpireR = R * 0.18
        ctx.addPrism(cx: 0, cz: 0, yBot: keepTopY - 3.0, yTop: mainShaftTop, rBot: mainSpireR * 1.12, rTop: mainSpireR * 0.92, sides: ctx.isFarLOD ? 6 : 8, color: trimCol, role: 0.5, mossBot: 0.18, mossTop: 0.06, capTop: false)
        ctx.addSpire(cx: 0, cz: 0, yBase: mainShaftTop - 0.5, yTip: baseY + H * 0.99, radius: mainSpireR * 1.02, sides: ctx.isFarLOD ? 6 : 8, color: roofCol, role: 1.0)

        // Dense asymmetric cluster of 8 flanking gothic/baroque spires & turrets; Far LOD preserves the exact same
        // deterministic positions & heights for the 4 primary even-indexed silhouette spires (zero LOD layout pop!).
        for i in 0..<8 {
            let ang = (Float(i) / 8.0) * .pi * 2.0 + rng.nextRange(-0.22, 0.22)
            let distFrac: Float = (i % 2 == 0) ? rng.nextRange(0.42, 0.64) : rng.nextRange(0.24, 0.44)
            let tr = R * rng.nextRange(0.085, 0.145)
            let shaftH = H * rng.nextRange(0.46, 0.66)
            let roofH = H * rng.nextRange(0.18, 0.28)
            if ctx.isFarLOD && (i % 2 != 0) { continue }
            let tx = cos(ang) * R * distFrac
            let tz = sin(ang) * R * distFrac
            let tBase = min(baseY - 2.0, bastionTopY - 6.0)
            let tTop = min(baseY + H * 0.76, baseY + shaftH)
            let tipY = min(baseY + H * 0.96, tTop + roofH)
            let sides = ctx.isFarLOD ? 5 : 6
            ctx.addPrism(cx: tx, cz: tz, yBot: tBase, yTop: tTop, rBot: tr * 1.14, rTop: tr * 0.94, sides: sides, angleOffset: ang, color: (i % 2 == 0) ? wallCol : trimCol, role: 0.0, mossBot: 0.48, mossTop: 0.10, capTop: false)
            ctx.addSpire(cx: tx, cz: tz, yBase: tTop - 0.3, yTip: tipY, radius: tr * 1.06, sides: sides, angleOffset: ang, color: roofCol, role: 1.0)
        }

        // Near LOD architectural ornament: projecting bastion buttress pilasters & stepped parapet battlements
        if !ctx.isFarLOD {
            for k in 0..<8 {
                let a = 0.2 + (Float(k) / 8.0) * .pi * 2.0
                let bx = cos(a) * R * 0.78
                let bz = sin(a) * R * 0.78
                ctx.addBox(cx: bx, cz: bz, yBot: fY, yTop: bastionTopY + H * 0.07, halfX: R * 0.075, halfZ: R * 0.055, yaw: a, color: trimCol, role: 0.5, mossBot: 0.68, mossTop: 0.16)
            }
        }
    }

    // MARK: - 2. Clustered Baroque Spires (Secondary Fortress Crown)

    private static func emitSpireCluster(ctx: inout StructureEmitContext, rng: inout BaroqueRNG) {
        let R = ctx.bound.radius
        let H = ctx.bound.height
        let baseY = ctx.bound.baseLocalY
        let fY = ctx.foundationLocalY
        let wallCol = ctx.stone.wall
        let trimCol = ctx.stone.trim
        let roofCol = ctx.stone.roof

        // Stepped stone bastion base
        let plinthTop = baseY + H * 0.22
        ctx.addPrism(cx: 0, cz: 0, yBot: fY, yTop: plinthTop, rBot: R * 0.90, rTop: R * 0.78, sides: 6, color: wallCol, role: 0.0, mossBot: 0.68, mossTop: 0.24)

        // Emit deterministic 6-spire cluster; Far LOD emits the exact same hero + 2 flanking silhouette spires!
        for i in 0..<6 {
            let isHero = (i == 0)
            let ang = Float(i) * 1.25 + rng.nextRange(-0.2, 0.2)
            let dist = isHero ? 0.0 : R * rng.nextRange(0.32, 0.60)
            let rad = isHero ? (R * 0.24) : (R * rng.nextRange(0.11, 0.18))
            let shaftTop = baseY + H * (isHero ? 0.68 : rng.nextRange(0.42, 0.62))
            let spireTip = min(baseY + H * 0.99, shaftTop + H * (isHero ? 0.30 : rng.nextRange(0.18, 0.28)))
            if ctx.isFarLOD && i >= 3 { continue }
            let cx = cos(ang) * dist
            let cz = sin(ang) * dist
            let sides = ctx.isFarLOD ? 5 : 6
            ctx.addPrism(cx: cx, cz: cz, yBot: fY + 2.0, yTop: shaftTop, rBot: rad * 1.15, rTop: rad * 0.92, sides: sides, angleOffset: ang, color: isHero ? wallCol : trimCol, role: 0.0, mossBot: 0.52, mossTop: 0.10, capTop: false)
            ctx.addSpire(cx: cx, cz: cz, yBase: shaftTop - 0.3, yTip: spireTip, radius: rad * 1.08, sides: sides, angleOffset: ang, color: roofCol, role: 1.0)
        }
    }

    // MARK: - 3. Weathered Ribbed Sanctuary Dome (Image 3 Iconic Cliff-Edge Landmark!)

    private static func emitRibbedDome(ctx: inout StructureEmitContext, rng: inout BaroqueRNG) {
        let R = ctx.bound.radius
        let H = ctx.bound.height
        let baseY = ctx.bound.baseLocalY
        let fY = ctx.foundationLocalY
        let wallCol = ctx.stone.wall
        let trimCol = ctx.stone.trim
        let roofCol = ctx.stone.roof

        // Stepped weathered plinth foundation hugging the cliff slope
        let plinthTop = baseY + H * 0.18
        let drumSides = ctx.isFarLOD ? 7 : 10
        ctx.addPrism(cx: 0, cz: 0, yBot: fY, yTop: plinthTop, rBot: R * 0.90, rTop: R * 0.78, sides: drumSides, color: trimCol, role: 0.0, mossBot: 0.76, mossTop: 0.36)

        // Main sanctuary drum tower
        let drumTop = baseY + H * 0.50
        let drumR = R * 0.60
        ctx.addPrism(cx: 0, cz: 0, yBot: plinthTop - 2.0, yTop: drumTop, rBot: drumR * 1.06, rTop: drumR * 0.98, sides: drumSides, color: wallCol, role: 0.0, mossBot: 0.45, mossTop: 0.18, capTop: false)

        // Ribbed cornice collar + curved pointed sanctuary dome + slender spire finial!
        if !ctx.isFarLOD {
            ctx.addPrism(cx: 0, cz: 0, yBot: drumTop - H * 0.04, yTop: drumTop + H * 0.02, rBot: drumR * 1.08, rTop: drumR * 1.05, sides: drumSides, color: trimCol, role: 0.5, mossBot: 0.20, mossTop: 0.18)
        }
        let domeH = H * 0.38
        ctx.addPointedDome(cx: 0, cz: 0, yBase: drumTop, domeHeight: domeH, baseRadius: drumR * 0.98, sides: drumSides, rings: ctx.isFarLOD ? 3 : 5, color: roofCol, role: 1.0)
        ctx.addSpire(cx: 0, cz: 0, yBase: drumTop + domeH - 0.5, yTip: baseY + H * 0.99, radius: drumR * 0.14, sides: 5, color: trimCol, role: 0.5)

        // Near LOD: vertical buttress pilasters around the drum + asymmetric crumbling ruin wall stubs!
        if !ctx.isFarLOD {
            for k in 0..<5 {
                let a = (Float(k) / 5.0) * .pi * 2.0 + 0.3
                let bx = cos(a) * drumR * 0.96
                let bz = sin(a) * drumR * 0.96
                ctx.addBox(cx: bx, cz: bz, yBot: fY + 2.0, yTop: drumTop - H * 0.04, halfX: drumR * 0.14, halfZ: drumR * 0.11, yaw: a, color: trimCol, role: 0.5, mossBot: 0.65, mossTop: 0.24)
            }
            // Flanking broken stone ruin wing wall
            let wingAng = rng.nextRange(0, .pi * 2.0)
            ctx.addBox(cx: cos(wingAng) * R * 0.54, cz: sin(wingAng) * R * 0.54, yBot: fY + 2.0, yTop: baseY + H * 0.34, halfX: R * 0.30, halfZ: R * 0.11, yaw: wingAng, color: wallCol * 0.94, role: 0.0, mossBot: 0.72, mossTop: 0.38)
        }
    }

    // MARK: - 4. Crumbling Cliff-Edge Watchtower (Image 3 Ruined Tower!)

    private static func emitCliffTower(ctx: inout StructureEmitContext, rng: inout BaroqueRNG) {
        let R = ctx.bound.radius
        let H = ctx.bound.height
        let baseY = ctx.bound.baseLocalY
        let fY = ctx.foundationLocalY
        let wallCol = ctx.stone.wall
        let trimCol = ctx.stone.trim

        // Broad ruined stone base ledge
        let baseTop = baseY + H * 0.18
        ctx.addPrism(cx: 0, cz: 0, yBot: fY, yTop: baseTop, rBot: R * 0.88, rTop: R * 0.72, sides: 4, angleOffset: 0.4, color: trimCol, role: 0.0, mossBot: 0.78, mossTop: 0.38)

        // Tall battered ruined square watchtower with jagged broken top!
        let towerTop = baseY + H * 0.94
        ctx.addPrism(
            cx: 0, cz: 0,
            yBot: baseTop - 3.0, yTop: towerTop,
            rBot: R * 0.56, rTop: R * 0.44,
            sides: 4, angleOffset: 0.4,
            color: wallCol, role: 0.0,
            mossBot: 0.58, mossTop: 0.26,
            capTop: true,
            ruinJaggedAmp: H * 0.24,
            ruinSeed: ctx.bound.seed
        )

        // Broken stone turret pinnacle / jagged corner tooth rising to full height (preserved on Far LOD for silhouette parity!)
        let cornerA: Float = 0.4
        ctx.addBox(cx: cos(cornerA) * R * 0.32, cz: sin(cornerA) * R * 0.32, yBot: baseTop, yTop: baseY + H * 0.98, halfX: R * 0.13, halfZ: R * 0.13, yaw: cornerA, color: trimCol, role: 0.5, mossBot: 0.40, mossTop: 0.22)

        if !ctx.isFarLOD {
            // Crumbling lower curtain wall extending into the hillside
            let wAng = rng.nextRange(0.5, 2.5)
            ctx.addBox(cx: cos(wAng) * R * 0.52, cz: sin(wAng) * R * 0.52, yBot: fY + 2.0, yTop: baseY + H * 0.42, halfX: R * 0.34, halfZ: R * 0.12, yaw: wAng, color: wallCol * 0.95, role: 0.0, mossBot: 0.74, mossTop: 0.36)
        }
    }

    // MARK: - 5. Monumental Ruined Aqueduct / Broken Archway!

    private static func emitRuinedArch(ctx: inout StructureEmitContext, rng: inout BaroqueRNG) {
        let R = ctx.bound.radius
        let H = ctx.bound.height
        let baseY = ctx.bound.baseLocalY
        let fY = ctx.foundationLocalY
        let wallCol = ctx.stone.wall
        let trimCol = ctx.stone.trim

        let spanHalf = R * 0.52
        let pierHalfX = R * 0.16
        let pierHalfZ = R * 0.20
        let springY = baseY + H * 0.52
        let crownY = baseY + H * 0.92

        // Twin massive battered piers
        ctx.addBox(cx: -spanHalf, cz: 0, yBot: fY, yTop: springY + H * 0.18, halfX: pierHalfX, halfZ: pierHalfZ, yaw: 0, color: wallCol, role: 0.0, mossBot: 0.74, mossTop: 0.24)
        ctx.addBox(cx:  spanHalf, cz: 0, yBot: fY, yTop: springY + H * 0.12, halfX: pierHalfX, halfZ: pierHalfZ, yaw: 0, color: wallCol, role: 0.0, mossBot: 0.74, mossTop: 0.28)

        // Multi-segment curved stone arch span bridging the two piers (odd segment count on both LODs keeps the keystone dead-center!)
        let archSegs = ctx.isFarLOD ? 5 : 7
        let innerR = spanHalf - pierHalfX * 0.7
        let archThick = H * 0.16
        for i in 0..<archSegs {
            let t0 = Float(i) / Float(archSegs)
            let t1 = Float(i + 1) / Float(archSegs)
            let a0 = .pi * (1.0 - t0)
            let a1 = .pi * (1.0 - t1)
            let x0 = cos(a0) * innerR
            let y0 = springY + sin(a0) * (crownY - springY - archThick * 0.5)
            let x1 = cos(a1) * innerR
            let y1 = springY + sin(a1) * (crownY - springY - archThick * 0.5)
            let mx = 0.5 * (x0 + x1)
            let my = 0.5 * (y0 + y1)
            let segHalfLen = hypot(x1 - x0, y1 - y0) * 0.58
            let topY = min(baseY + H * 0.98, my + archThick)
            let botY = max(fY, my - archThick * 0.45)
            ctx.addBox(cx: mx, cz: 0, yBot: botY, yTop: topY, halfX: max(pierHalfX * 0.7, segHalfLen), halfZ: pierHalfZ * 0.86, yaw: 0, color: (i % 2 == 0) ? trimCol : wallCol, role: 0.5, mossBot: 0.28, mossTop: 0.34)
        }

        // Ruined broken turret pier capping the left abutment (emitted on both Near & Far LOD for silhouette parity!)
        ctx.addPrism(cx: -spanHalf, cz: 0, yBot: springY, yTop: baseY + H * 0.99, rBot: pierHalfX * 1.05, rTop: pierHalfX * 0.82, sides: 4, angleOffset: 0.25, color: trimCol, role: 0.5, mossBot: 0.30, mossTop: 0.16, ruinJaggedAmp: H * 0.14, ruinSeed: ctx.bound.seed ^ 99)
        _ = rng.nextUnit()
    }

    // MARK: - 6. Stepped Temple Ruin Plinth & Broken Colonnade!

    private static func emitTerracedPlinth(ctx: inout StructureEmitContext, rng: inout BaroqueRNG) {
        let R = ctx.bound.radius
        let H = ctx.bound.height
        let baseY = ctx.bound.baseLocalY
        let fY = ctx.foundationLocalY
        let wallCol = ctx.stone.wall
        let trimCol = ctx.stone.trim

        // Two concentric stepped weathered temple terraces
        let step1Y = baseY + H * 0.18
        let step2Y = baseY + H * 0.32
        ctx.addPrism(cx: 0, cz: 0, yBot: fY, yTop: step1Y, rBot: R * 0.94, rTop: R * 0.88, sides: 8, color: trimCol, role: 0.0, mossBot: 0.78, mossTop: 0.40)
        ctx.addPrism(cx: 0, cz: 0, yBot: step1Y - 1.5, yTop: step2Y, rBot: R * 0.72, rTop: R * 0.68, sides: 8, color: wallCol, role: 0.0, mossBot: 0.52, mossTop: 0.32)

        // Ring of 7 weathered ruined stone colonnade pillars; Far LOD preserves exact positions & heights of the tall pillars!
        let ringR = R * 0.52
        var colPos: [(x: Float, z: Float, topY: Float)] = []
        for k in 0..<7 {
            let a = (Float(k) / 7.0) * .pi * 2.0
            let cx = cos(a) * ringR
            let cz = sin(a) * ringR
            let isTall = (k % 3 != 1)
            let colH = H * (isTall ? rng.nextRange(0.48, 0.56) : rng.nextRange(0.22, 0.38))
            let topY = min(baseY + H * 0.92, step2Y + colH)
            let colR = R * 0.085
            if !ctx.isFarLOD || isTall {
                ctx.addPrism(cx: cx, cz: cz, yBot: step2Y - 1.5, yTop: topY, rBot: colR * 1.12, rTop: colR * 0.92, sides: ctx.isFarLOD ? 4 : 6, color: wallCol, role: 0.5, mossBot: 0.45, mossTop: 0.18)
            }
            colPos.append((cx, cz, topY))
        }

        // Surviving stone architrave lintel spanning two neighboring tall columns (kept on Far LOD for height parity!)
        if colPos.count >= 2 {
            for k in 0..<colPos.count {
                let next = (k + 1) % colPos.count
                if colPos[k].topY > step2Y + H * 0.44 && colPos[next].topY > step2Y + H * 0.44 {
                    let mx = 0.5 * (colPos[k].x + colPos[next].x)
                    let mz = 0.5 * (colPos[k].z + colPos[next].z)
                    let span = hypot(colPos[next].x - colPos[k].x, colPos[next].z - colPos[k].z)
                    let yaw = atan2(colPos[next].z - colPos[k].z, colPos[next].x - colPos[k].x)
                    let lintelBot = min(colPos[k].topY, colPos[next].topY) - 0.5
                    let lintelTop = min(baseY + H * 0.98, lintelBot + H * 0.12)
                    ctx.addBox(cx: mx, cz: mz, yBot: lintelBot, yTop: lintelTop, halfX: span * 0.56, halfZ: R * 0.09, yaw: yaw, color: trimCol, role: 0.5, mossBot: 0.20, mossTop: 0.35)
                }
            }
        }
    }

    // MARK: - 7. Natural Sculptural Karst Rock Pinnacles (Non-Architectural Baroque Drama!)

    private static func emitKarstPinnacle(ctx: inout StructureEmitContext, rng: inout BaroqueRNG) {
        let R = ctx.bound.radius
        let H = ctx.bound.height
        let baseY = ctx.bound.baseLocalY
        let fY = ctx.foundationLocalY
        // Encode palette index cleanly in `moss` channel (`extra.y`) with `role = -1.0` (`extra.z`)
        // so `World.metal` shades this needle with the island's natural stratified cliff rock!
        let palEncoded = Float(ctx.palette.rawValue) / 5.0
        let rockTint = SIMD3<Float>(0.5, 0.5, 0.5)

        for i in 0..<3 {
            let isMain = (i == 0)
            let ang = Float(i) * 2.25 + rng.nextRange(-0.3, 0.3)
            let dist = isMain ? 0.0 : R * rng.nextRange(0.30, 0.52)
            let rBot = isMain ? (R * 0.62) : (R * rng.nextRange(0.28, 0.42))
            let nH = isMain ? (H * 0.99) : (H * rng.nextRange(0.56, 0.80))
            if ctx.isFarLOD && !isMain { continue }
            let cx = cos(ang) * dist
            let cz = sin(ang) * dist
            let midY = baseY + nH * 0.56
            let tipY = min(baseY + H * 0.99, baseY + nH)
            let sides = ctx.isFarLOD ? 5 : 7
            // Stepped stratified lower crag trunk + jagged tapering karst peak (keep palEncoded constant on tip!)
            ctx.addPrism(cx: cx, cz: cz, yBot: fY, yTop: midY, rBot: rBot, rTop: rBot * 0.66, sides: sides, angleOffset: ang, color: rockTint, role: -1.0, mossBot: palEncoded, mossTop: palEncoded, capTop: false)
            ctx.addSpire(cx: cx + rBot * 0.08, cz: cz - rBot * 0.06, yBase: midY - 0.5, yTip: tipY, radius: rBot * 0.68, sides: sides, angleOffset: ang + 0.18, color: rockTint, role: -1.0, mossBase: palEncoded, mossTip: palEncoded)
        }
    }

    // MARK: - 8. Small Islet Ruined Obelisk / Watch-Shrine

    private static func emitBrokenObelisk(ctx: inout StructureEmitContext, rng: inout BaroqueRNG) {
        let R = ctx.bound.radius
        let H = ctx.bound.height
        let baseY = ctx.bound.baseLocalY
        let fY = ctx.foundationLocalY
        let wallCol = ctx.stone.wall
        let trimCol = ctx.stone.trim
        let roofCol = ctx.stone.roof

        let plinthTop = baseY + H * 0.20
        ctx.addPrism(cx: 0, cz: 0, yBot: fY, yTop: plinthTop, rBot: R * 0.86, rTop: R * 0.68, sides: 6, color: trimCol, role: 0.0, mossBot: 0.78, mossTop: 0.42)

        let shaftTop = baseY + H * 0.72
        ctx.addPrism(cx: 0, cz: 0, yBot: plinthTop - 1.5, yTop: shaftTop, rBot: R * 0.48, rTop: R * 0.34, sides: 4, angleOffset: 0.35, color: wallCol, role: 0.0, mossBot: 0.55, mossTop: 0.20, capTop: false)
        ctx.addSpire(cx: 0, cz: 0, yBase: shaftTop - 0.2, yTip: baseY + H * 0.98, radius: R * 0.38, sides: 4, angleOffset: 0.35, color: roofCol, role: 1.0)

        if !ctx.isFarLOD {
            let a = rng.nextRange(0, .pi * 2.0)
            ctx.addBox(cx: cos(a) * R * 0.52, cz: sin(a) * R * 0.52, yBot: fY + 1.0, yTop: baseY + H * 0.42, halfX: R * 0.22, halfZ: R * 0.14, yaw: a, color: trimCol, role: 0.5, mossBot: 0.75, mossTop: 0.38)
        }
    }

    // MARK: - Deterministic Fast SplitMix64 RNG

    private struct BaroqueRNG {
        private var state: UInt64
        init(seed: UInt64) { state = seed == 0 ? 0x9E37_79B9_7F4A_7C15 : seed }
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func nextUnit() -> Float {
            Float(next() >> 40) / Float(1 << 24)
        }
        mutating func nextRange(_ lo: Float, _ hi: Float) -> Float {
            lo + (hi - lo) * nextUnit()
        }
    }
}
