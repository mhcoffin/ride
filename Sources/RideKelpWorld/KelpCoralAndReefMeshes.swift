import Foundation
import simd
import RideWorld

/// Procedural 3D mesh generators for Kelp World's lush multi-stipe giant kelp cathedrals, bull kelp clusters,
/// authentic terraced table/elkhorn corals, dense staghorn thickets, grooved brain coral + hollow organ-pipe
/// tube sponge colonies, lacy gorgonian sea fans, encrusted reef bommies, swaying seagrass/algae meadows,
/// flowering sea anemone gardens, and hydrothermal vent tube worms.
///
/// Vertex attribute convention shared with `KelpFloraAndFauna.metal`:
/// - `extra.x`: flora kind (`1`=kelp, `2`=rigid coral/sponge/rock, `3`=seaFan, `4`=tubeWorm, `5`=seagrass, `6`=anemone)
/// - `extra.y`: sway flex (`<= 0.25` closed 3D volume on kelp; `> 0.25` open sheet blade on kelp; `0` rigid; `0..1` flex)
/// - `extra.z`: sub-material tag (kelp: `1`=pneumatocyst bulb; rigid kind 2: `0`=stony coral, `1`=brain coral meander,
///              `2`=porous tube sponge, `3`=encrusted reef rock; seaFan: `0`=branch rib, `1`=lacy web; tubeWorm: `1`=plume;
///              anemone: `0..1`=glowing tip mask)
/// - `extra.w`: baked vertex cavity/underside AO (`0.20..1.0`; `0.0` defaults to `1.0` in shader for backward compat)
package enum KelpCoralAndReefMeshes {
    // MARK: - 1. Lush Multi-Stipe Giant Kelp Cathedral Column

    package static func appendGiantKelpMesh(
        baseHeight: Float,
        stipeCount: Int,
        frondCount: Int,
        frondSpan: Float,
        into out: inout [RideVertex]
    ) {
        let holdfastCol = SIMD4<Float>(0.20, 0.24, 0.08, 1.0)
        let stipeBaseCol = SIMD4<Float>(0.24, 0.30, 0.09, 1.0)
        let stipeTopCol = SIMD4<Float>(0.44, 0.44, 0.12, 1.0)

        // 1a. Tangled root-like holdfast hummock gripping the seabed
        let hfSides = 8
        let hfRings = 3
        var prevHf: [RideVertex] = []
        for ir in 0...hfRings {
            let f = Float(ir) / Float(hfRings)
            let y = -0.25 + f * 1.45
            let baseR: Float = 0.88 * pow(1.0 - f * 0.62, 0.85)
            var ring: [RideVertex] = []
            for s in 0...hfSides {
                let ang = Float(s % hfSides) / Float(hfSides) * (.pi * 2.0)
                let rootLobe = 0.78 + 0.26 * (0.5 + 0.5 * sin(ang * 4.0 + f * 2.2))
                let r = baseR * rootLobe
                let nx = cos(ang), nz = sin(ang)
                let ao: Float = 0.48 + 0.42 * f
                ring.append(RideVertex(
                    position: SIMD3<Float>(nx * r, y, nz * r),
                    normal: simd_normalize(SIMD3<Float>(nx, 0.45 + f * 0.35, nz)),
                    color: holdfastCol,
                    uv: SIMD2<Float>(Float(s) / Float(hfSides), f * 0.06),
                    extra: SIMD4<Float>(1.0, 0.05, 0.0, ao)
                ))
            }
            if ir > 0 {
                for s in 0..<hfSides {
                    out.append(contentsOf: [prevHf[s], prevHf[s + 1], ring[s + 1], prevHf[s], ring[s + 1], ring[s]])
                }
            }
            prevHf = ring
        }

        // 1b. Intertwined sinuous flexible stipes rising together in a lush cathedral bundle
        let stipeSides = 4
        let stipeRings = 8
        var stipeOffsets: [(ax: Float, az: Float, spread: Float)] = []
        for st in 0..<max(1, stipeCount) {
            let az = Float(st) / Float(max(1, stipeCount)) * (.pi * 2.0) + 0.35
            let spread: Float = stipeCount == 1 ? 0.0 : (0.34 + Float(st % 2) * 0.16)
            stipeOffsets.append((cos(az), sin(az), spread))

            var prevRing: [RideVertex] = []
            for ir in 0...stipeRings {
                let f = Float(ir) / Float(stipeRings)
                let y = f * baseHeight
                // Sinuous organic braiding that flares gently into the sunlit canopy!
                let braidAng = az + f * .pi * 2.6
                let radialOut = spread * (0.50 + 0.50 * sin(f * .pi) + 1.85 * f * f * f)
                let cx = cos(braidAng) * radialOut + sin(f * .pi * 2.2 + az) * 0.38 * f
                let cz = sin(braidAng) * radialOut + cos(f * .pi * 1.9 - az) * 0.34 * f
                let r: Float = ir == 0 ? 0.18 : (0.095 * (1.0 - f * 0.58) + 0.032)
                let col = stipeBaseCol + (stipeTopCol - stipeBaseCol) * f
                let ao: Float = 0.58 + 0.42 * f
                var ring: [RideVertex] = []
                for s in 0...stipeSides {
                    let ang = Float(s % stipeSides) / Float(stipeSides) * (.pi * 2.0)
                    let nx = cos(ang), nz = sin(ang)
                    ring.append(RideVertex(
                        position: SIMD3<Float>(cx + nx * r, y, cz + nz * r),
                        normal: simd_normalize(SIMD3<Float>(nx, 0.12, nz)),
                        color: col,
                        uv: SIMD2<Float>(Float(s) / Float(stipeSides), f),
                        extra: SIMD4<Float>(1.0, 0.15, 0.0, ao)
                    ))
                }
                if ir > 0 {
                    for s in 0..<stipeSides {
                        out.append(contentsOf: [prevRing[s], prevRing[s + 1], ring[s + 1], prevRing[s], ring[s + 1], ring[s]])
                    }
                }
                prevRing = ring
            }
        }

        // 1c. Dense spiraling sinuous golden-olive kelp ribbons + spreading sunlit canopy + 3D gas bladders!
        let leafSegs = 5
        let lowerCol = SIMD4<Float>(0.24, 0.36, 0.10, 1.0)
        let midBaseCol = SIMD4<Float>(0.36, 0.48, 0.11, 1.0)
        let midTipCol = SIMD4<Float>(0.72, 0.58, 0.13, 1.0)
        let canopyTipCol = SIMD4<Float>(0.88, 0.72, 0.16, 1.0)
        let bulbCol = SIMD4<Float>(0.86, 0.68, 0.16, 1.0)

        for idx in 0..<frondCount {
            let tIdx = Float(idx) / Float(max(1, frondCount - 1))
            let hFrac = 0.08 + 0.91 * pow(tIdx, 0.86)
            let isCanopy = hFrac > 0.76
            let yRoot = hFrac * baseHeight

            let stIdx = idx % stipeOffsets.count
            let stInfo = stipeOffsets[stIdx]
            let stAz = atan2(stInfo.az, stInfo.ax)
            let braidAng = stAz + hFrac * .pi * 2.6
            let radialOut = stInfo.spread * (0.50 + 0.50 * sin(hFrac * .pi) + 1.85 * hFrac * hFrac * hFrac)
            let rootX = cos(braidAng) * radialOut + sin(hFrac * .pi * 2.2 + stAz) * 0.38 * hFrac
            let rootZ = sin(braidAng) * radialOut + cos(hFrac * .pi * 1.9 - stAz) * 0.34 * hFrac

            let az = Float(idx) * 2.3999632 + Float(stIdx) * 0.7
            let dirX = cos(az), dirZ = sin(az)
            let sideX = -dirZ, sideZ = dirX

            // Graceful long ribbon blades; upper canopy fans widely outward into a cathedral ceiling!
            let canopyBoost: Float = isCanopy ? (1.0 + (hFrac - 0.76) * 2.8) : 1.0
            let len = frondSpan * (0.82 + 0.44 * sin(hFrac * .pi * 0.92)) * canopyBoost
            let maxW: Float = (0.34 + 0.18 * sin(hFrac * .pi * 0.95)) * (isCanopy ? 1.24 : 1.0)

            // Compact 3D ovoid pneumatocyst gas-bladder bulb at base of every 3rd blade
            if idx % 3 == 0 {
                let bulbCenter = SIMD3<Float>(rootX + dirX * 0.18, yRoot + 0.08, rootZ + dirZ * 0.18)
                appendGasBladder(center: bulbCenter, dir: SIMD3<Float>(dirX, 0.35, dirZ), radius: 0.12, hFrac: hFrac, color: bulbCol, into: &out)
            }

            let baseTint = lowerCol + (midBaseCol - lowerCol) * min(1.0, hFrac * 1.35)
            let tipTint = midTipCol + (canopyTipCol - midTipCol) * max(0.0, (hFrac - 0.52) / 0.48)

            var prevL = RideVertex(position: .zero, normal: SIMD3<Float>(0, 1, 0), color: baseTint, uv: .zero, extra: .zero)
            var prevR = prevL
            for seg in 0...leafSegs {
                let u = Float(seg) / Float(leafSegs)
                let dist = 0.08 + u * len
                // Smooth sinuous S-curve ribbon droop (like real Macrocystis underwater drapes!)
                // transitioning to buoyant undulating floating canopy near the top!
                let droopWeight = max(0.0, 1.0 - max(0.0, (hFrac - 0.68) / 0.32))
                let canopyArch = sin(u * .pi * 0.85) * (0.28 + hFrac * 0.52)
                let hangDrop = pow(u, 1.55) * (1.75 * droopWeight + 0.14)
                let latSway = sin(u * .pi * 2.0 + Float(idx) * 1.1) * 0.34 * u
                let ripple = sin(u * .pi * 4.5 + Float(idx) * 0.9) * 0.12
                let twistTilt = sin(u * .pi * 2.2 + Float(idx)) * 0.42

                // Natural lanceolate kelp blade width profile: swells early, tapers gracefully to a slender tip!
                let w = maxW * pow(sin(max(0.06, pow(u, 0.72) * .pi * 0.95)), 0.80)
                let cx = rootX + dirX * dist + sideX * latSway
                let cz = rootZ + dirZ * dist + sideZ * latSway
                let cy = yRoot + canopyArch - hangDrop
                let col = baseTint + (tipTint - baseTint) * u
                let ao: Float = 0.56 + 0.44 * (0.4 * hFrac + 0.6 * u)
                let n = simd_normalize(SIMD3<Float>(dirX * 0.35 + sideX * twistTilt, 0.82, dirZ * 0.35 + sideZ * twistTilt))
                let pL = SIMD3<Float>(cx - sideX * w, cy + ripple + twistTilt * w * 0.65, cz - sideZ * w)
                let pR = SIMD3<Float>(cx + sideX * w, cy - ripple - twistTilt * w * 0.65, cz + sideZ * w)
                let ex = SIMD4<Float>(1.0, 0.38 + u * 0.62, u < 0.18 ? 0.55 : 0.0, ao)
                let vL = RideVertex(position: pL, normal: n, color: col, uv: SIMD2<Float>(0.0, hFrac), extra: ex)
                let vR = RideVertex(position: pR, normal: n, color: col, uv: SIMD2<Float>(1.0, hFrac), extra: ex)
                if seg > 0 {
                    out.append(contentsOf: [prevL, prevR, vR, prevL, vR, vL])
                }
                prevL = vL
                prevR = vR
            }
        }
    }

    // MARK: - 2. Lush Bull Kelp Cluster (Nereocystis)

    package static func appendBullKelpMesh(baseHeight: Float, into out: inout [RideVertex]) {
        let stipeCol = SIMD4<Float>(0.34, 0.32, 0.11, 1.0)
        let bulbCol = SIMD4<Float>(0.84, 0.64, 0.15, 1.0)
        let ribbonBaseCol = SIMD4<Float>(0.42, 0.44, 0.11, 1.0)
        let ribbonTipCol = SIMD4<Float>(0.78, 0.60, 0.14, 1.0)

        let stalks: [(ox: Float, oz: Float, hMul: Float, yaw: Float)] = [
            (-0.18, -0.10, 1.00, 0.2),
            (0.24, 0.16, 0.84, 2.3)
        ]

        for st in stalks {
            let h = baseHeight * st.hMul
            let sides = 5
            let rings = 6
            var prevRing: [RideVertex] = []
            var topCenter = SIMD3<Float>(st.ox, h, st.oz)
            for ir in 0...rings {
                let f = Float(ir) / Float(rings)
                let y = f * h
                let leanX = st.ox + sin(f * .pi * 0.9 + st.yaw) * 0.55 * f
                let leanZ = st.oz + cos(f * .pi * 0.8 + st.yaw) * 0.45 * f
                let r: Float = ir == 0 ? 0.34 : (ir == rings ? 0.22 : (0.08 + 0.14 * f * f))
                if ir == rings { topCenter = SIMD3<Float>(leanX, y, leanZ) }
                var ring: [RideVertex] = []
                for s in 0...sides {
                    let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                    let nx = cos(ang), nz = sin(ang)
                    ring.append(RideVertex(
                        position: SIMD3<Float>(leanX + nx * r, y, leanZ + nz * r),
                        normal: simd_normalize(SIMD3<Float>(nx, 0.15, nz)),
                        color: ir >= rings - 1 ? bulbCol : stipeCol,
                        uv: SIMD2<Float>(Float(s) / Float(sides), f),
                        extra: SIMD4<Float>(1.0, 0.18, ir >= rings - 1 ? 1.0 : 0.0, 0.65 + 0.35 * f)
                    ))
                }
                if ir > 0 {
                    for s in 0..<sides {
                        out.append(contentsOf: [prevRing[s], prevRing[s + 1], ring[s + 1], prevRing[s], ring[s + 1], ring[s]])
                    }
                }
                prevRing = ring
            }

            // Sculpted glossy spherical pneumatocyst bulb crowning the whip stipe
            appendGasBladder(center: topCenter + SIMD3<Float>(0, 0.24, 0), dir: SIMD3<Float>(0, 1, 0), radius: 0.38, hFrac: 0.98, color: bulbCol, into: &out)

            // 6 long streaming crown ribbons trailing gracefully from the gas bulb
            for b in 0..<6 {
                let az = Float(b) / 6.0 * (.pi * 2.0) + st.yaw
                let dirX = cos(az), dirZ = sin(az)
                let sideX = -dirZ, sideZ = dirX
                var prevL = RideVertex(position: .zero, normal: SIMD3<Float>(0, 1, 0), color: ribbonBaseCol, uv: .zero, extra: .zero)
                var prevR = prevL
                for seg in 0...4 {
                    let u = Float(seg) / 4.0
                    let dist = 0.22 + u * 4.0
                    let y = topCenter.y + 0.22 + sin(u * .pi * 0.72) * 0.52 - u * u * 1.10
                    let w = 0.38 * pow(sin(max(0.08, u * .pi * 0.92)), 0.75)
                    let ripple = sin(u * .pi * 4.0 + Float(b)) * 0.12
                    let col = ribbonBaseCol + (ribbonTipCol - ribbonBaseCol) * u
                    let ex = SIMD4<Float>(1.0, 0.42 + u * 0.58, 0.0, 0.72 + 0.28 * u)
                    let pL = SIMD3<Float>(topCenter.x + dirX * dist - sideX * w, y + ripple, topCenter.z + dirZ * dist - sideZ * w)
                    let pR = SIMD3<Float>(topCenter.x + dirX * dist + sideX * w, y - ripple, topCenter.z + dirZ * dist + sideZ * w)
                    let vL = RideVertex(position: pL, normal: SIMD3<Float>(0, 1, 0), color: col, uv: SIMD2<Float>(0, 1.0), extra: ex)
                    let vR = RideVertex(position: pR, normal: SIMD3<Float>(0, 1, 0), color: col, uv: SIMD2<Float>(1, 1.0), extra: ex)
                    if seg > 0 { out.append(contentsOf: [prevL, prevR, vR, prevL, vR, vL]) }
                    prevL = vL
                    prevR = vR
                }
            }
        }
    }

    // MARK: - 3. Authentic Terraced Table & Elkhorn Coral (Acropora hyacinthus / palmata)

    package static func appendTableCoralMesh(into out: inout [RideVertex]) {
        // 3a. Encrusted rocky reef pedestal base (never a thin brown stick!)
        appendCraggyRockBlob(
            center: SIMD3<Float>(0.0, 0.28, 0.0),
            radii: SIMD3<Float>(0.92, 0.56, 0.84),
            seed: 17,
            color: SIMD4<Float>(0.54, 0.34, 0.38, 1.0),
            subTag: 3.0,
            into: &out
        )
        // Thick gnarled carbonate trunk rising from below the reef base (`y = -0.22`)
        appendCylinder(
            base: SIMD3<Float>(0, -0.22, 0),
            top: SIMD3<Float>(0.12, 1.38, 0.06),
            rBase: 0.50,
            rTop: 0.28,
            sides: 7,
            color: SIMD4<Float>(0.58, 0.32, 0.26, 1.0),
            kind: 2.0,
            subTag: 0.0,
            aoBase: 0.42,
            aoTop: 0.65,
            into: &out
        )

        // 3b. Four organically scalloped, cupped, ruffled Acropora table plates with bright calcified growing rims!
        let plates: [(y: Float, rad: Float, ox: Float, oz: Float, tiltX: Float, tiltZ: Float, phase: Float, body: SIMD4<Float>, rim: SIMD4<Float>)] = [
            (0.68, 1.38, -0.52,  0.32,  0.08, -0.06, 0.4, SIMD4<Float>(0.76, 0.34, 0.20, 1.0), SIMD4<Float>(0.98, 0.72, 0.44, 1.0)),
            (1.12, 1.88,  0.14, -0.18, -0.05,  0.07, 1.8, SIMD4<Float>(0.84, 0.44, 0.22, 1.0), SIMD4<Float>(0.98, 0.82, 0.52, 1.0)),
            (1.56, 1.44,  0.54,  0.38,  0.06,  0.08, 3.1, SIMD4<Float>(0.88, 0.54, 0.24, 1.0), SIMD4<Float>(0.98, 0.88, 0.58, 1.0)),
            (1.92, 0.96, -0.16, -0.26, -0.07, -0.05, 4.7, SIMD4<Float>(0.90, 0.62, 0.28, 1.0), SIMD4<Float>(0.99, 0.92, 0.68, 1.0))
        ]

        let sides = 16
        for pl in plates {
            let underCol = SIMD4<Float>(pl.body.x * 0.46, pl.body.y * 0.38, pl.body.z * 0.48, 1.0)
            let midTopCol = SIMD4<Float>(
                pl.body.x * 0.55 + pl.rim.x * 0.45,
                pl.body.y * 0.55 + pl.rim.y * 0.45,
                pl.body.z * 0.55 + pl.rim.z * 0.45,
                1.0
            )
            // Center depression (cupped Acropora rosette center) + thick stepped underside hub
            let centerTop = RideVertex(
                position: SIMD3<Float>(pl.ox, pl.y + 0.04, pl.oz),
                normal: SIMD3<Float>(0, 1, 0),
                color: pl.body,
                uv: SIMD2<Float>(0.5, 0.5),
                extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.68)
            )
            let centerBot = RideVertex(
                position: SIMD3<Float>(pl.ox, pl.y - 0.24, pl.oz),
                normal: SIMD3<Float>(0, -1, 0),
                color: underCol,
                uv: SIMD2<Float>(0.5, 0.5),
                extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.34)
            )

            var midRingTop: [RideVertex] = []
            var outerRingTop: [RideVertex] = []
            var outerRingBot: [RideVertex] = []

            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                // Deep organic lobed & ruffled elkhorn/table coral silhouette!
                let lobe = 0.78 + 0.16 * sin(ang * 5.0 + pl.phase) + 0.10 * cos(ang * 9.0 - pl.phase * 1.3)
                let rOut = pl.rad * lobe
                let rMid = rOut * 0.56
                let ruffleY = 0.11 * sin(ang * 6.0 + pl.phase) + 0.05 * cos(ang * 11.0 - pl.phase)
                let cupLift: Float = 0.16 // gracefully upturned growing rim!
                let tiltOut = cos(ang) * pl.tiltX * rOut + sin(ang) * pl.tiltZ * rOut
                let tiltMid = tiltOut * 0.56

                let pMid = SIMD3<Float>(pl.ox + cos(ang) * rMid, pl.y + 0.08 + ruffleY * 0.45 + tiltMid, pl.oz + sin(ang) * rMid)
                let pOutTop = SIMD3<Float>(pl.ox + cos(ang) * rOut, pl.y + cupLift + ruffleY + tiltOut, pl.oz + sin(ang) * rOut)
                let pOutBot = SIMD3<Float>(pl.ox + cos(ang) * (rOut * 0.94), pl.y + cupLift * 0.42 + ruffleY * 0.7 + tiltOut - 0.11, pl.oz + sin(ang) * (rOut * 0.94))

                let nMid = simd_normalize(SIMD3<Float>(cos(ang) * 0.18, 0.97, sin(ang) * 0.18))
                let nTop = simd_normalize(SIMD3<Float>(cos(ang) * 0.46, 0.88, sin(ang) * 0.46))
                let nBot = simd_normalize(SIMD3<Float>(cos(ang) * 0.42, -0.88, sin(ang) * 0.42))
                let uvMid = SIMD2<Float>(0.5 + 0.28 * cos(ang), 0.5 + 0.28 * sin(ang))
                let uvOut = SIMD2<Float>(0.5 + 0.50 * cos(ang), 0.5 + 0.50 * sin(ang))

                midRingTop.append(RideVertex(position: pMid, normal: nMid, color: midTopCol, uv: uvMid, extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.86)))
                outerRingTop.append(RideVertex(position: pOutTop, normal: nTop, color: pl.rim, uv: uvOut, extra: SIMD4<Float>(2.0, 0.0, 0.0, 1.0)))
                outerRingBot.append(RideVertex(position: pOutBot, normal: nBot, color: underCol, uv: uvOut, extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.45)))
            }

            for s in 0..<sides {
                // Upper cupped plate (2 radial rings for rich shading & ruffled cup contour)
                out.append(contentsOf: [centerTop, midRingTop[s], midRingTop[s + 1]])
                out.append(contentsOf: [midRingTop[s], outerRingTop[s], outerRingTop[s + 1], midRingTop[s], outerRingTop[s + 1], midRingTop[s + 1]])
                // Thick scalloped coral rim lip + shadowed underside
                out.append(contentsOf: [outerRingTop[s], outerRingBot[s], outerRingBot[s + 1], outerRingTop[s], outerRingBot[s + 1], outerRingTop[s + 1]])
                out.append(contentsOf: [centerBot, outerRingBot[s + 1], outerRingBot[s]])
            }
        }
    }

    // MARK: - 4. Lush Branching Staghorn Coral Thicket (Acropora cervicornis)

    package static func appendStaghornCoralMesh(into out: inout [RideVertex]) {
        // Warm encrusted limestone reef mound base anchoring the lush spreading Acropora antler thicket!
        appendCraggyRockBlob(
            center: SIMD3<Float>(0.0, 0.18, 0.0),
            radii: SIMD3<Float>(1.32, 0.42, 1.24),
            seed: 41,
            color: SIMD4<Float>(0.62, 0.48, 0.44, 1.0),
            subTag: 3.0,
            into: &out
        )

        let baseCol = SIMD4<Float>(0.84, 0.62, 0.36, 1.0)
        let midCol = SIMD4<Float>(0.94, 0.78, 0.48, 1.0)
        let tipCol = SIMD4<Float>(1.00, 0.96, 0.84, 1.0)

        // 10 thick, wide-spreading curving Acropora antlers branching outward into an authentic staghorn canopy!
        let primaryCount = 10
        for i in 0..<primaryCount {
            let az = Float(i) / Float(primaryCount) * (.pi * 2.0) + Float(i % 3) * 0.18
            let ringR: Float = i < 3 ? 0.22 : (0.56 + Float(i % 2) * 0.24)
            let start = SIMD3<Float>(cos(az) * ringR, 0.14, sin(az) * ringR)
            // Wide outward coral spread (not straight vertical spikes!)
            let tiltOut: Float = i < 3 ? 0.38 : (0.82 + Float(i % 3) * 0.20)
            let d0 = simd_normalize(SIMD3<Float>(cos(az) * tiltOut, 0.76, sin(az) * tiltOut))
            let len1: Float = (i < 3 ? 1.72 : 1.50) + Float((i * 7) % 4) * 0.16
            let mid1 = start + d0 * (len1 * 0.54)
            // Graceful upward phototropic curve toward overhead sunlight!
            let d1 = simd_normalize(d0 + SIMD3<Float>(cos(az + 0.25) * 0.24, 0.42, sin(az + 0.25) * 0.24))
            let end1 = mid1 + d1 * (len1 * 0.50)
            let r0: Float = 0.20 + Float(i % 2) * 0.04

            appendTaperedBranch(from: start, to: mid1, rBase: r0, rTop: r0 * 0.76, colBase: baseCol, colTop: midCol, aoBase: 0.64, aoTop: 0.86, capTip: false, into: &out)
            appendTaperedBranch(from: mid1, to: end1, rBase: r0 * 0.76, rTop: r0 * 0.42, colBase: midCol, colTop: tipCol, aoBase: 0.86, aoTop: 1.0, capTip: true, into: &out)

            // Secondary & tertiary forked tines forming a broad interlocking Acropora thicket
            let sideAxis = SIMD3<Float>(-sin(az), 0.0, cos(az))
            for forkSign: Float in [-1.0, 1.0] {
                let forkOrigin = (forkSign > 0) ? mid1 : (start + (mid1 - start) * 0.62)
                let forkDir = simd_normalize(d1 + sideAxis * (forkSign * 0.68) + SIMD3<Float>(cos(az) * 0.36, 0.28, sin(az) * 0.36))
                let forkLen = len1 * (forkSign > 0 ? 0.60 : 0.50)
                let forkMid = forkOrigin + forkDir * (forkLen * 0.54)
                let forkTip = forkMid + simd_normalize(forkDir + SIMD3<Float>(0, 0.52, 0)) * (forkLen * 0.50)
                appendTaperedBranch(from: forkOrigin, to: forkMid, rBase: r0 * 0.66, rTop: r0 * 0.46, colBase: midCol, colTop: tipCol, aoBase: 0.76, aoTop: 0.96, capTip: false, into: &out)
                appendTaperedBranch(from: forkMid, to: forkTip, rBase: r0 * 0.46, rTop: r0 * 0.28, colBase: midCol, colTop: tipCol, aoBase: 0.92, aoTop: 1.0, capTip: true, into: &out)
            }
        }
    }

    // MARK: - 5. Grooved Brain Coral Domes + Hollow Organ-Pipe Tube Sponge Colony

    package static func appendBrainCoralAndSpongeMesh(into out: inout [RideVertex]) {
        // 5a. Primary & companion Brain Coral boulder domes (`subTag = 1.0` -> shader labyrinthine meander ridges & AO!)
        appendBrainDome(
            center: SIMD3<Float>(-0.36, 0.0, -0.05),
            radiusXZ: 1.12,
            radiusY: 0.94,
            latSteps: 7,
            lonSteps: 14,
            color: SIMD4<Float>(0.84, 0.72, 0.24, 1.0),
            phase: 0.0,
            into: &out
        )
        appendBrainDome(
            center: SIMD3<Float>(-1.05, -0.04, 0.62),
            radiusXZ: 0.62,
            radiusY: 0.52,
            latSteps: 5,
            lonSteps: 10,
            color: SIMD4<Float>(0.78, 0.64, 0.26, 1.0),
            phase: 2.1,
            into: &out
        )

        // 5b. Cluster of 5 HOLLOW, open-rimmed, fluted organ-pipe / stove-pipe tube sponges (NO flat closed cylinder!)
        let spongeOuter = SIMD4<Float>(0.76, 0.30, 0.52, 1.0)
        let spongeRim = SIMD4<Float>(0.94, 0.54, 0.70, 1.0)
        let spongeInner = SIMD4<Float>(0.20, 0.08, 0.18, 1.0)

        let tubes: [(bx: Float, bz: Float, leanX: Float, leanZ: Float, h: Float, rBase: Float, rTop: Float)] = [
            (0.92,  0.18,  0.16,  0.04, 2.05, 0.26, 0.30),
            (0.62,  0.54, -0.10,  0.22, 1.68, 0.22, 0.26),
            (1.24,  0.48,  0.28,  0.14, 1.48, 0.21, 0.24),
            (0.84, -0.24,  0.14, -0.24, 1.32, 0.19, 0.23),
            (1.18, -0.08,  0.26, -0.12, 1.02, 0.17, 0.20)
        ]
        for (idx, tb) in tubes.enumerated() {
            appendHollowTubeSponge(
                base: SIMD3<Float>(tb.bx, -0.14, tb.bz),
                top: SIMD3<Float>(tb.bx + tb.leanX, tb.h, tb.bz + tb.leanZ),
                rBase: tb.rBase,
                rTop: tb.rTop,
                phase: Float(idx) * 1.4,
                outerCol: spongeOuter,
                rimCol: spongeRim,
                innerCol: spongeInner,
                into: &out
            )
        }
    }

    private static func appendBrainDome(
        center: SIMD3<Float>,
        radiusXZ: Float,
        radiusY: Float,
        latSteps: Int,
        lonSteps: Int,
        color: SIMD4<Float>,
        phase: Float,
        into out: inout [RideVertex]
    ) {
        let lowCol = SIMD4<Float>(color.x * 0.62, color.y * 0.56, color.z * 0.50, 1.0)
        for la in 0..<latSteps {
            let th0 = Float(la) / Float(latSteps) * (.pi * 0.54)
            let th1 = Float(la + 1) / Float(latSteps) * (.pi * 0.54)
            for lo in 0..<lonSteps {
                let ph0 = Float(lo) / Float(lonSteps) * (.pi * 2.0)
                let ph1 = Float(lo + 1) / Float(lonSteps) * (.pi * 2.0)
                func pt(_ th: Float, _ ph: Float) -> RideVertex {
                    let organic = 0.93 + 0.05 * sin(ph * 3.0 + phase) * sin(th)
                                + 0.04 * sin(ph * 7.0 + sin(th * 8.0 + phase) * 1.6)
                    let nx = sin(th) * cos(ph)
                    let ny = cos(th)
                    let nz = sin(th) * sin(ph)
                    let p = SIMD3<Float>(
                        center.x + nx * radiusXZ * organic,
                        max(center.y - 0.14, center.y + ny * radiusY * organic),
                        center.z + nz * radiusXZ * organic
                    )
                    let upFrac = max(0.0, min(1.0, ny))
                    let col = lowCol + (color - lowCol) * pow(upFrac, 0.55)
                    let ao: Float = 0.52 + 0.48 * upFrac
                    return RideVertex(
                        position: p,
                        normal: simd_normalize(SIMD3<Float>(nx, ny * (radiusXZ / max(0.1, radiusY)), nz)),
                        color: col,
                        uv: SIMD2<Float>(ph / 6.2831853, th / 1.5707963),
                        extra: SIMD4<Float>(2.0, 0.0, 1.0, ao)
                    )
                }
                let v00 = pt(th0, ph0), v10 = pt(th0, ph1), v01 = pt(th1, ph0), v11 = pt(th1, ph1)
                out.append(contentsOf: [v00, v10, v11, v00, v11, v01])
            }
        }
    }

    private static func appendHollowTubeSponge(
        base: SIMD3<Float>,
        top: SIMD3<Float>,
        rBase: Float,
        rTop: Float,
        phase: Float,
        outerCol: SIMD4<Float>,
        rimCol: SIMD4<Float>,
        innerCol: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let sides = 8
        let rings = 3
        let axis = top - base
        let len = max(0.15, simd_length(axis))
        let tang = axis / len
        let refUp = abs(tang.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let uAxis = simd_normalize(simd_cross(refUp, tang))
        let vAxis = simd_cross(tang, uAxis)

        var outerRings: [[RideVertex]] = []
        for ir in 0...rings {
            let f = Float(ir) / Float(rings)
            let center = base + axis * f
            let baseRad = rBase + (rTop - rBase) * f
            // Subtle organic barrel swell mid-tube + flared ruffled osculum rim
            let swell = 1.0 + 0.14 * sin(f * .pi) + (ir == rings ? 0.08 : 0.0)
            let col = outerCol + (rimCol - outerCol) * (f * f)
            let ao: Float = 0.48 + 0.52 * f
            var ring: [RideVertex] = []
            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                let flute = 0.90 + 0.12 * (0.5 + 0.5 * sin(ang * 4.0 + phase + f * 2.5))
                let dir = uAxis * cos(ang) + vAxis * sin(ang)
                let rimWave = (ir == rings) ? (sin(ang * 3.0 + phase) * 0.06) : 0.0
                let p = center + dir * (baseRad * swell * flute) + tang * rimWave
                ring.append(RideVertex(
                    position: p,
                    normal: simd_normalize(dir + tang * (ir == rings ? 0.35 : 0.0)),
                    color: col,
                    uv: SIMD2<Float>(Float(s) / Float(sides), f),
                    extra: SIMD4<Float>(2.0, 0.0, 2.0, ao)
                ))
            }
            outerRings.append(ring)
        }
        for ir in 0..<rings {
            for s in 0..<sides {
                out.append(contentsOf: [
                    outerRings[ir][s], outerRings[ir][s + 1], outerRings[ir + 1][s + 1],
                    outerRings[ir][s], outerRings[ir + 1][s + 1], outerRings[ir + 1][s]
                ])
            }
        }

        // Open hollow osculum rim bevel + recessed shadowed inner throat!
        let topOuter = outerRings[rings]
        var innerRimRing: [RideVertex] = []
        var throatRing: [RideVertex] = []
        let innerR = rTop * 0.62
        let throatCenter = top - tang * (len * 0.48)
        for s in 0...sides {
            let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
            let dir = uAxis * cos(ang) + vAxis * sin(ang)
            let rimWave = sin(ang * 3.0 + phase) * 0.05
            let pRimIn = top + dir * innerR + tang * (rimWave - 0.04)
            let pThroat = throatCenter + dir * (innerR * 0.48)
            innerRimRing.append(RideVertex(
                position: pRimIn,
                normal: simd_normalize(-dir * 0.65 + tang * 0.75),
                color: rimCol * 0.78,
                uv: SIMD2<Float>(Float(s) / Float(sides), 0.95),
                extra: SIMD4<Float>(2.0, 0.0, 2.0, 0.62)
            ))
            throatRing.append(RideVertex(
                position: pThroat,
                normal: simd_normalize(-dir),
                color: innerCol,
                uv: SIMD2<Float>(Float(s) / Float(sides), 0.3),
                extra: SIMD4<Float>(2.0, 0.0, 2.0, 0.20)
            ))
        }
        let throatCap = RideVertex(
            position: throatCenter,
            normal: tang,
            color: innerCol,
            uv: SIMD2<Float>(0.5, 0.2),
            extra: SIMD4<Float>(2.0, 0.0, 2.0, 0.16)
        )
        for s in 0..<sides {
            // Rim lip connecting outer top to inner lip
            out.append(contentsOf: [
                topOuter[s], topOuter[s + 1], innerRimRing[s + 1],
                topOuter[s], innerRimRing[s + 1], innerRimRing[s]
            ])
            // Deep hollow inner wall
            out.append(contentsOf: [
                innerRimRing[s], innerRimRing[s + 1], throatRing[s + 1],
                innerRimRing[s], throatRing[s + 1], throatRing[s]
            ])
            out.append(contentsOf: [throatCap, throatRing[s + 1], throatRing[s]])
        }
    }

    // MARK: - 6. Delicate Lacy Gorgonian Sea Fan (Gorgonia ventalina)

    package static func appendSeaFanMesh(into out: inout [RideVertex]) {
        let stemCol = SIMD4<Float>(0.58, 0.10, 0.28, 1.0)
        let webCol = SIMD4<Float>(0.92, 0.22, 0.44, 1.0)
        let rimCol = SIMD4<Float>(0.98, 0.48, 0.56, 1.0)

        // Anchored calcareous holdfast stalk buried down to y = -0.28 so sea fans never float above sloped reefs!
        appendCylinder(
            base: SIMD3<Float>(0, -0.28, 0),
            top: SIMD3<Float>(0, 0.32, 0),
            rBase: 0.18,
            rTop: 0.09,
            sides: 6,
            color: stemCol,
            kind: 3.0,
            subTag: 0.0,
            aoBase: 0.55,
            aoTop: 0.85,
            uvYBase: 0.0,
            uvYTop: 0.06,
            into: &out
        )

        // Two slightly angled intersecting sweeping sea-fan lobes so it reads richly from all diving angles!
        let planes: [(rotY: Float, scale: Float, offsetZ: Float)] = [
            (0.0, 1.00, 0.0),
            (0.58, 0.76, 0.18)
        ]

        for pl in planes {
            let cy = cos(pl.rotY), sy = sin(pl.rotY)
            func xform(_ p: SIMD3<Float>) -> SIMD3<Float> {
                SIMD3<Float>(p.x * cy + p.z * sy, p.y, -p.x * sy + p.z * cy + pl.offsetZ) * pl.scale
            }
            let nPlane = simd_normalize(SIMD3<Float>(sy, 0.15, cy))

            // 6a. Sweeping curved lacy fan web (`extra.z = 1.0` -> shader perforated gorgonian filigree cutout!)
            let radialRings = 5
            let arcSegs = 10
            var grid: [[RideVertex]] = []
            for ir in 0...radialRings {
                let u = Float(ir) / Float(radialRings)
                var ring: [RideVertex] = []
                for ia in 0...arcSegs {
                    let v = Float(ia) / Float(arcSegs)
                    let ang = (v - 0.5) * 2.15
                    // Asymmetric sweeping organic sea-fan contour with undulating scalloped margin!
                    let lobeR = 2.45 * (0.72 + 0.28 * cos(ang * 1.15) + 0.14 * sin(ang * 5.0 + pl.rotY * 3.0))
                    let dist = 0.06 + u * lobeR
                    let px = sin(ang) * dist
                    let py = max(0.0, 0.12 + cos(ang) * dist * 0.96)
                    let pz = sin(v * .pi * 2.5 + u * 2.2) * 0.22 * u
                    let col = stemCol + (webCol - stemCol) * min(1.0, u * 1.4) + (rimCol - webCol) * max(0.0, (u - 0.72) / 0.28)
                    ring.append(RideVertex(
                        position: xform(SIMD3<Float>(px, py, pz)),
                        normal: nPlane,
                        color: col,
                        uv: SIMD2<Float>(v, u),
                        extra: SIMD4<Float>(3.0, u, 1.0, 0.72 + 0.28 * u)
                    ))
                }
                grid.append(ring)
            }
            for ir in 0..<radialRings {
                for ia in 0..<arcSegs {
                    out.append(contentsOf: [
                        grid[ir][ia], grid[ir][ia + 1], grid[ir + 1][ia + 1],
                        grid[ir][ia], grid[ir + 1][ia + 1], grid[ir + 1][ia]
                    ])
                }
            }

            // 6b. Solid branching central & primary gorgonian ribs (`extra.z = 0.0`, never discarded!)
            let ribAngles: [Float] = [-0.72, -0.34, 0.0, 0.36, 0.74]
            for (rIdx, rAng) in ribAngles.enumerated() {
                let ribLen: Float = 1.95 * (1.0 - abs(rAng) * 0.32)
                var prevL = RideVertex(position: .zero, normal: nPlane, color: stemCol, uv: .zero, extra: .zero)
                var prevR = prevL
                for seg in 0...3 {
                    let u = Float(seg) / 3.0
                    let dist = 0.02 + u * ribLen
                    let curve = rAng + sin(u * .pi + Float(rIdx)) * 0.08
                    let cx = sin(curve) * dist
                    let cyPos = max(0.0, 0.10 + cos(curve) * dist * 0.96)
                    let cz = sin((rAng / 2.15 + 0.5) * .pi * 2.5 + u * 2.2) * 0.22 * u
                    let w: Float = (0.075 - u * 0.052) * (rIdx == 2 ? 1.25 : 0.95)
                    let tx = cos(curve), ty = -sin(curve)
                    let pL = xform(SIMD3<Float>(cx - tx * w, cyPos - ty * w, cz))
                    let pR = xform(SIMD3<Float>(cx + tx * w, cyPos + ty * w, cz))
                    let vL = RideVertex(position: pL, normal: nPlane, color: stemCol, uv: SIMD2<Float>(0, u), extra: SIMD4<Float>(3.0, u, 0.0, 0.85))
                    let vR = RideVertex(position: pR, normal: nPlane, color: stemCol, uv: SIMD2<Float>(1, u), extra: SIMD4<Float>(3.0, u, 0.0, 0.85))
                    if seg > 0 { out.append(contentsOf: [prevL, prevR, vR, prevL, vR, vL]) }
                    prevL = vL
                    prevR = vR
                }
            }
        }
    }

    // MARK: - 7. Craggy Encrusted Reef Bommie / Boulder Outcrop

    package static func appendReefBommieMesh(into out: inout [RideVertex]) {
        // Three interlocking sunlit craggy reef limestone boulders encrusted with pink/magenta coralline algae & cup corals!
        appendCraggyRockBlob(
            center: SIMD3<Float>(0.0, 0.64, 0.0),
            radii: SIMD3<Float>(1.85, 1.18, 1.66),
            seed: 101,
            color: SIMD4<Float>(0.68, 0.58, 0.54, 1.0),
            subTag: 3.0,
            into: &out
        )
        appendCraggyRockBlob(
            center: SIMD3<Float>(1.18, 0.42, 0.66),
            radii: SIMD3<Float>(1.12, 0.78, 1.02),
            seed: 211,
            color: SIMD4<Float>(0.76, 0.44, 0.56, 1.0),
            subTag: 3.0,
            into: &out
        )
        appendCraggyRockBlob(
            center: SIMD3<Float>(-1.05, 0.36, -0.62),
            radii: SIMD3<Float>(1.04, 0.66, 1.08),
            seed: 307,
            color: SIMD4<Float>(0.62, 0.58, 0.44, 1.0),
            subTag: 3.0,
            into: &out
        )
        // Crown with two vibrant small cup-coral rosettes nestled into the rock top!
        for (ox, oy, oz, col) in [
            (0.28 as Float, 1.48 as Float, -0.18 as Float, SIMD4<Float>(0.96, 0.54, 0.24, 1.0)),
            (-0.42 as Float, 1.24 as Float, 0.34 as Float, SIMD4<Float>(0.92, 0.30, 0.52, 1.0))
        ] {
            let sides = 8
            let cTop = RideVertex(position: SIMD3<Float>(ox, oy + 0.06, oz), normal: SIMD3<Float>(0, 1, 0), color: col * 0.72, uv: SIMD2<Float>(0.5, 0.5), extra: SIMD4<Float>(2.0, 0.0, 0.0, 0.72))
            for s in 0..<sides {
                let a0 = Float(s) / Float(sides) * (.pi * 2.0)
                let a1 = Float(s + 1) / Float(sides) * (.pi * 2.0)
                let r0: Float = 0.42 * (0.82 + 0.18 * sin(a0 * 4.0))
                let r1: Float = 0.42 * (0.82 + 0.18 * sin(a1 * 4.0))
                let p0 = SIMD3<Float>(ox + cos(a0) * r0, oy + 0.18, oz + sin(a0) * r0)
                let p1 = SIMD3<Float>(ox + cos(a1) * r1, oy + 0.18, oz + sin(a1) * r1)
                let v0 = RideVertex(position: p0, normal: simd_normalize(SIMD3<Float>(cos(a0) * 0.4, 0.9, sin(a0) * 0.4)), color: col, uv: SIMD2<Float>(0.5 + 0.5 * cos(a0), 0.5 + 0.5 * sin(a0)), extra: SIMD4<Float>(2.0, 0.0, 0.0, 1.0))
                let v1 = RideVertex(position: p1, normal: simd_normalize(SIMD3<Float>(cos(a1) * 0.4, 0.9, sin(a1) * 0.4)), color: col, uv: SIMD2<Float>(0.5 + 0.5 * cos(a1), 0.5 + 0.5 * sin(a1)), extra: SIMD4<Float>(2.0, 0.0, 0.0, 1.0))
                out.append(contentsOf: [cTop, v0, v1])
            }
        }
    }

    // MARK: - 8. Lush Seagrass & Kelp-Understory Algae Meadow

    package static func appendSeagrassMeadowMesh(into out: inout [RideVertex]) {
        // 18 arching swaying blades arranged in 3 organic seabed tufts (emerald seagrass + golden-bronze algae!)
        let bladeCount = 18
        let segs = 3
        let rootColA = SIMD4<Float>(0.12, 0.34, 0.14, 1.0)
        let tipColA = SIMD4<Float>(0.34, 0.68, 0.24, 1.0)
        let rootColB = SIMD4<Float>(0.28, 0.30, 0.10, 1.0)
        let tipColB = SIMD4<Float>(0.68, 0.52, 0.14, 1.0)

        for i in 0..<bladeCount {
            let tuft = i % 3
            let tAng = Float(tuft) / 3.0 * (.pi * 2.0) + 0.4
            let tuftX = cos(tAng) * 0.72
            let tuftZ = sin(tAng) * 0.72

            let az = Float(i) * 2.3999632 + 0.3
            let spreadR: Float = 0.12 + Float((i * 5) % 7) * 0.11
            let bx = tuftX + cos(az) * spreadR
            let bz = tuftZ + sin(az) * spreadR

            let leanDirX = cos(az + 0.25)
            let leanDirZ = sin(az + 0.25)
            let sideX = -leanDirZ, sideZ = leanDirX

            let height: Float = 1.15 + Float((i * 3) % 5) * 0.26
            let archDist: Float = 0.55 + Float((i * 7) % 4) * 0.18
            let isGoldenAlgae = (i % 4 == 0)
            let cRoot = isGoldenAlgae ? rootColB : rootColA
            let cTip = isGoldenAlgae ? tipColB : tipColA

            var prevL = RideVertex(position: .zero, normal: SIMD3<Float>(0, 1, 0), color: cRoot, uv: .zero, extra: .zero)
            var prevR = prevL
            for seg in 0...segs {
                let u = Float(seg) / Float(segs)
                let dist = u * u * archDist
                let y = -0.28 + sin(u * .pi * 0.62) * (height + 0.18)
                let w: Float = (isGoldenAlgae ? 0.22 : 0.15) * (1.0 - u * 0.82)
                let cx = bx + leanDirX * dist
                let cz = bz + leanDirZ * dist
                let col = cRoot + (cTip - cRoot) * u
                let n = simd_normalize(SIMD3<Float>(leanDirX * 0.35, 0.92, leanDirZ * 0.35))
                let ex = SIMD4<Float>(5.0, u, isGoldenAlgae ? 1.0 : 0.0, 0.50 + 0.50 * u)
                let vL = RideVertex(position: SIMD3<Float>(cx - sideX * w, y, cz - sideZ * w), normal: n, color: col, uv: SIMD2<Float>(0.0, u), extra: ex)
                let vR = RideVertex(position: SIMD3<Float>(cx + sideX * w, y, cz + sideZ * w), normal: n, color: col, uv: SIMD2<Float>(1.0, u), extra: ex)
                if seg > 0 { out.append(contentsOf: [prevL, prevR, vR, prevL, vR, vL]) }
                prevL = vL
                prevR = vR
            }
        }
    }

    // MARK: - 9. Vibrant Sea Anemone & Soft Coral Garden

    package static func appendAnemoneClusterMesh(into out: inout [RideVertex]) {
        // Low encrusted reef rock cushion anchoring 3 flowering sea anemones
        appendCraggyRockBlob(
            center: SIMD3<Float>(0.0, 0.14, 0.0),
            radii: SIMD3<Float>(1.05, 0.32, 0.96),
            seed: 521,
            color: SIMD4<Float>(0.42, 0.30, 0.36, 1.0),
            subTag: 3.0,
            into: &out
        )

        let heads: [(cx: Float, cy: Float, cz: Float, scale: Float, stalk: SIMD4<Float>, tip: SIMD4<Float>)] = [
            (-0.18, 0.36,  0.08, 1.05, SIMD4<Float>(0.90, 0.36, 0.42, 1.0), SIMD4<Float>(0.98, 0.80, 0.92, 1.0)),
            ( 0.58, 0.28, -0.24, 0.82, SIMD4<Float>(0.96, 0.42, 0.16, 1.0), SIMD4<Float>(1.00, 0.86, 0.44, 1.0)),
            (-0.64, 0.26, -0.34, 0.74, SIMD4<Float>(0.36, 0.76, 0.72, 1.0), SIMD4<Float>(0.88, 0.98, 0.96, 1.0))
        ]

        for (hIdx, hd) in heads.enumerated() {
            // Anchored fleshy pedal column base (`uvYBase = 0.0, uvYTop = 0.0` so top stays pinned to tentacle roots!)
            appendCylinder(
                base: SIMD3<Float>(hd.cx, -0.22, hd.cz),
                top: SIMD3<Float>(hd.cx, hd.cy + 0.18 * hd.scale, hd.cz),
                rBase: 0.24 * hd.scale,
                rTop: 0.30 * hd.scale,
                sides: 7,
                color: hd.stalk * 0.75,
                kind: 6.0,
                subTag: 0.0,
                aoBase: 0.50,
                aoTop: 0.78,
                uvYBase: 0.0,
                uvYTop: 0.0,
                into: &out
            )

            // 12 radial rounded curving tentacles in inner & outer flower whorls!
            let tentCount = 12
            for t in 0..<tentCount {
                let isInner = (t % 3 == 0)
                let az = Float(t) / Float(tentCount) * (.pi * 2.0) + Float(hIdx) * 0.7
                let spread: Float = (isInner ? 0.26 : 0.64) * hd.scale
                let height: Float = (isInner ? 0.88 : 0.66) * hd.scale
                let baseR: Float = (isInner ? 0.10 : 0.19) * hd.scale
                let p0 = SIMD3<Float>(hd.cx + cos(az) * baseR, hd.cy + 0.12 * hd.scale, hd.cz + sin(az) * baseR)
                let p1 = SIMD3<Float>(hd.cx + cos(az) * (baseR + spread * 0.55), hd.cy + (0.12 + height * 0.62) * hd.scale, hd.cz + sin(az) * (baseR + spread * 0.55))
                let p2 = SIMD3<Float>(hd.cx + cos(az) * (baseR + spread), hd.cy + (0.12 + height) * hd.scale, hd.cz + sin(az) * (baseR + spread))

                appendAnemoneTentacle(p0: p0, p1: p1, p2: p2, r0: 0.075 * hd.scale, r1: 0.052 * hd.scale, r2: 0.036 * hd.scale, stalkCol: hd.stalk, tipCol: hd.tip, into: &out)
            }
        }
    }

    // MARK: - 10. Hydrothermal Vent Tube Worms (Riftia)

    package static func appendTubeWormsMesh(into out: inout [RideVertex]) {
        // Ivory chitin stalks + vibrant scarlet plumes (`uv.y` strictly continuous at `0.76`!)
        let stalkCol = SIMD4<Float>(0.84, 0.82, 0.74, 1.0)
        let plumeCol = SIMD4<Float>(0.96, 0.16, 0.14, 1.0)
        let count = 11
        for i in 0..<count {
            let ang = Float(i) / Float(count) * (.pi * 2.0) + 0.2
            let rad: Float = i == 0 ? 0.0 : (0.28 + Float(i % 3) * 0.18)
            let h: Float = 1.15 + Float((i * 5) % 4) * 0.30
            let bx = cos(ang) * rad
            let bz = sin(ang) * rad
            let tx = bx * 1.48
            let tz = bz * 1.48
            let stalkTop = SIMD3<Float>(tx, h * 0.76, tz)
            let plumeTop = SIMD3<Float>(tx * 1.08, h, tz * 1.08)
            appendCylinder(base: SIMD3<Float>(bx, -0.18, bz), top: stalkTop, rBase: 0.078, rTop: 0.066, sides: 5, color: stalkCol, kind: 4.0, subTag: 0.0, aoBase: 0.50, aoTop: 0.86, uvYBase: 0.0, uvYTop: 0.76, into: &out)
            appendCylinder(base: stalkTop, top: plumeTop, rBase: 0.090, rTop: 0.025, sides: 5, color: plumeCol, kind: 4.0, subTag: 1.0, aoBase: 0.88, aoTop: 1.0, uvYBase: 0.76, uvYTop: 1.0, into: &out)
        }
    }

    // MARK: - Shared Sculpting Primitives

    private static func appendGasBladder(
        center: SIMD3<Float>,
        dir: SIMD3<Float>,
        radius: Float,
        hFrac: Float,
        color: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let tang = simd_normalize(dir)
        let refUp = abs(tang.y) < 0.90 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let uAxis = simd_normalize(simd_cross(refUp, tang))
        let vAxis = simd_cross(tang, uAxis)
        let sides = 5
        let pBot = center - tang * (radius * 1.25)
        let pTop = center + tang * (radius * 1.25)
        let vBot = RideVertex(position: pBot, normal: -tang, color: color * 0.82, uv: SIMD2<Float>(0.5, hFrac), extra: SIMD4<Float>(1.0, 0.16, 1.0, 0.85))
        let vTop = RideVertex(position: pTop, normal: tang, color: color, uv: SIMD2<Float>(0.5, hFrac), extra: SIMD4<Float>(1.0, 0.16, 1.0, 1.0))
        var eq: [RideVertex] = []
        for s in 0...sides {
            let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
            let d = uAxis * cos(ang) + vAxis * sin(ang)
            eq.append(RideVertex(position: center + d * radius, normal: d, color: color, uv: SIMD2<Float>(Float(s) / Float(sides), hFrac), extra: SIMD4<Float>(1.0, 0.16, 1.0, 0.95)))
        }
        for s in 0..<sides {
            out.append(contentsOf: [vBot, eq[s + 1], eq[s], vTop, eq[s], eq[s + 1]])
        }
    }

    private static func appendCraggyRockBlob(
        center: SIMD3<Float>,
        radii: SIMD3<Float>,
        seed: Int,
        color: SIMD4<Float>,
        subTag: Float,
        into out: inout [RideVertex]
    ) {
        let latSteps = 5
        let lonSteps = 9
        let ph = Float(seed) * 0.73
        let darkBase = SIMD4<Float>(color.x * 0.56, color.y * 0.52, color.z * 0.58, 1.0)
        for la in 0..<latSteps {
            let th0 = Float(la) / Float(latSteps) * (.pi * 0.58)
            let th1 = Float(la + 1) / Float(latSteps) * (.pi * 0.58)
            for lo in 0..<lonSteps {
                let ph0 = Float(lo) / Float(lonSteps) * (.pi * 2.0)
                let ph1 = Float(lo + 1) / Float(lonSteps) * (.pi * 2.0)
                func pt(_ th: Float, _ az: Float) -> RideVertex {
                    // Faceted limestone ledges & craggy undercuts
                    let crag = 0.80
                        + 0.14 * sin(az * 3.0 + ph) * sin(th * 1.4)
                        + 0.10 * cos(az * 5.0 - ph * 1.7 + th * 3.0)
                        + 0.06 * sin(th * 6.0 + ph)
                    let nx = sin(th) * cos(az)
                    let ny = cos(th)
                    let nz = sin(th) * sin(az)
                    let p = SIMD3<Float>(
                        center.x + nx * radii.x * crag,
                        max(-0.22, center.y + ny * radii.y * crag),
                        center.z + nz * radii.z * crag
                    )
                    let upFrac = max(0.0, min(1.0, ny * 0.85 + 0.15))
                    let col = darkBase + (color - darkBase) * upFrac
                    let ao: Float = 0.44 + 0.56 * upFrac
                    return RideVertex(
                        position: p,
                        normal: simd_normalize(SIMD3<Float>(nx / max(0.1, radii.x), ny / max(0.1, radii.y), nz / max(0.1, radii.z))),
                        color: col,
                        uv: SIMD2<Float>(az / 6.2831853, th / 1.8),
                        extra: SIMD4<Float>(2.0, 0.0, subTag, ao)
                    )
                }
                let v00 = pt(th0, ph0), v10 = pt(th0, ph1), v01 = pt(th1, ph0), v11 = pt(th1, ph1)
                out.append(contentsOf: [v00, v10, v11, v00, v11, v01])
            }
        }
        // Buried grounding skirt ring extending cleanly from the lower rock rim down to local `y = -0.28`
        // so rock mounds & reef bommies sit solidly embedded in the seabed on every slope!
        let rimTh: Float = .pi * 0.58
        var rimVerts: [RideVertex] = []
        var skirtVerts: [RideVertex] = []
        for lo in 0...lonSteps {
            let az = Float(lo % lonSteps) / Float(lonSteps) * (.pi * 2.0)
            let crag = 0.80
                + 0.14 * sin(az * 3.0 + ph) * sin(rimTh * 1.4)
                + 0.10 * cos(az * 5.0 - ph * 1.7 + rimTh * 3.0)
                + 0.06 * sin(rimTh * 6.0 + ph)
            let nx = sin(rimTh) * cos(az)
            let ny = cos(rimTh)
            let nz = sin(rimTh) * sin(az)
            let rx = center.x + nx * radii.x * crag
            let ry = max(-0.22, center.y + ny * radii.y * crag)
            let rz = center.z + nz * radii.z * crag
            let nRim = simd_normalize(SIMD3<Float>(nx / max(0.1, radii.x), ny / max(0.1, radii.y), nz / max(0.1, radii.z)))
            let nSkirt = simd_normalize(SIMD3<Float>(cos(az), -0.15, sin(az)))
            let upFrac = max(0.0, min(1.0, ny * 0.85 + 0.15))
            let rimCol = darkBase + (color - darkBase) * upFrac
            rimVerts.append(RideVertex(
                position: SIMD3<Float>(rx, ry, rz),
                normal: nRim,
                color: rimCol,
                uv: SIMD2<Float>(az / 6.2831853, rimTh / 1.8),
                extra: SIMD4<Float>(2.0, 0.0, subTag, 0.44 + 0.56 * upFrac)
            ))
            skirtVerts.append(RideVertex(
                position: SIMD3<Float>(rx, -0.28, rz),
                normal: nSkirt,
                color: darkBase,
                uv: SIMD2<Float>(az / 6.2831853, 1.0),
                extra: SIMD4<Float>(2.0, 0.0, subTag, 0.36)
            ))
        }
        for lo in 0..<lonSteps {
            out.append(contentsOf: [
                rimVerts[lo], rimVerts[lo + 1], skirtVerts[lo + 1],
                rimVerts[lo], skirtVerts[lo + 1], skirtVerts[lo]
            ])
        }
    }

    private static func appendTaperedBranch(
        from base: SIMD3<Float>,
        to top: SIMD3<Float>,
        rBase: Float,
        rTop: Float,
        colBase: SIMD4<Float>,
        colTop: SIMD4<Float>,
        aoBase: Float,
        aoTop: Float,
        capTip: Bool,
        into out: inout [RideVertex]
    ) {
        let sides = 5
        let axis = top - base
        let len = max(0.04, simd_length(axis))
        let tang = axis / len
        let refUp = abs(tang.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let uAxis = simd_normalize(simd_cross(refUp, tang))
        let vAxis = simd_cross(tang, uAxis)
        var bRing: [RideVertex] = []
        var tRing: [RideVertex] = []
        for s in 0...sides {
            let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
            let dir = uAxis * cos(ang) + vAxis * sin(ang)
            bRing.append(RideVertex(position: base + dir * rBase, normal: dir, color: colBase, uv: SIMD2<Float>(Float(s) / Float(sides), 0.0), extra: SIMD4<Float>(2.0, 0.0, 0.0, aoBase)))
            tRing.append(RideVertex(position: top + dir * rTop, normal: dir, color: colTop, uv: SIMD2<Float>(Float(s) / Float(sides), 1.0), extra: SIMD4<Float>(2.0, 0.0, 0.0, aoTop)))
        }
        for s in 0..<sides {
            out.append(contentsOf: [bRing[s], bRing[s + 1], tRing[s + 1], bRing[s], tRing[s + 1], tRing[s]])
        }
        if capTip {
            // Rounded pale growing coral polyp tip!
            let tipApex = RideVertex(position: top + tang * (rTop * 1.35), normal: tang, color: colTop, uv: SIMD2<Float>(0.5, 1.0), extra: SIMD4<Float>(2.0, 0.0, 0.0, 1.0))
            for s in 0..<sides {
                out.append(contentsOf: [tRing[s], tRing[s + 1], tipApex])
            }
        }
    }

    private static func appendAnemoneTentacle(
        p0: SIMD3<Float>,
        p1: SIMD3<Float>,
        p2: SIMD3<Float>,
        r0: Float,
        r1: Float,
        r2: Float,
        stalkCol: SIMD4<Float>,
        tipCol: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let sides = 4
        let pts = [p0, p1, p2]
        let rads = [r0, r1, r2]
        let cols = [stalkCol, stalkCol * 0.5 + tipCol * 0.5, tipCol]
        let us: [Float] = [0.0, 0.55, 1.0]
        var rings: [[RideVertex]] = []
        for idx in 0..<3 {
            let tang: SIMD3<Float>
            if idx == 0 {
                tang = simd_normalize(pts[1] - pts[0])
            } else if idx == 2 {
                tang = simd_normalize(pts[2] - pts[1])
            } else {
                tang = simd_normalize(pts[2] - pts[0])
            }
            let refUp = abs(tang.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
            let uAxis = simd_normalize(simd_cross(refUp, tang))
            let vAxis = simd_cross(tang, uAxis)
            var ring: [RideVertex] = []
            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                let dir = uAxis * cos(ang) + vAxis * sin(ang)
                let u = us[idx]
                ring.append(RideVertex(
                    position: pts[idx] + dir * rads[idx],
                    normal: dir,
                    color: cols[idx],
                    uv: SIMD2<Float>(Float(s) / Float(sides), u),
                    extra: SIMD4<Float>(6.0, u, u * u, 0.65 + 0.35 * u)
                ))
            }
            rings.append(ring)
        }
        for idx in 0..<2 {
            for s in 0..<sides {
                out.append(contentsOf: [
                    rings[idx][s], rings[idx][s + 1], rings[idx + 1][s + 1],
                    rings[idx][s], rings[idx + 1][s + 1], rings[idx + 1][s]
                ])
            }
        }
        let tipDir = simd_normalize(p2 - p1)
        let tipBulb = RideVertex(position: p2 + tipDir * (r2 * 1.4), normal: tipDir, color: tipCol, uv: SIMD2<Float>(0.5, 1.0), extra: SIMD4<Float>(6.0, 1.0, 1.0, 1.0))
        for s in 0..<sides {
            out.append(contentsOf: [rings[2][s], rings[2][s + 1], tipBulb])
        }
    }

    private static func appendCylinder(
        base: SIMD3<Float>,
        top: SIMD3<Float>,
        rBase: Float,
        rTop: Float,
        sides: Int,
        color: SIMD4<Float>,
        kind: Float,
        subTag: Float = 0.0,
        aoBase: Float = 0.70,
        aoTop: Float = 1.0,
        uvYBase: Float = 0.0,
        uvYTop: Float = 1.0,
        into out: inout [RideVertex]
    ) {
        let axis = top - base
        let len = max(0.05, simd_length(axis))
        let tang = axis / len
        let refUp = abs(tang.y) < 0.92 ? SIMD3<Float>(0, 1, 0) : SIMD3<Float>(1, 0, 0)
        let uAxis = simd_normalize(simd_cross(refUp, tang))
        let vAxis = simd_cross(tang, uAxis)
        var bRing: [RideVertex] = []
        var tRing: [RideVertex] = []
        for s in 0...sides {
            let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
            let dir = uAxis * cos(ang) + vAxis * sin(ang)
            bRing.append(RideVertex(position: base + dir * rBase, normal: dir, color: color, uv: SIMD2<Float>(Float(s) / Float(sides), uvYBase), extra: SIMD4<Float>(kind, uvYBase, subTag, aoBase)))
            tRing.append(RideVertex(position: top + dir * rTop, normal: dir, color: color, uv: SIMD2<Float>(Float(s) / Float(sides), uvYTop), extra: SIMD4<Float>(kind, uvYTop, subTag, aoTop)))
        }
        for s in 0..<sides {
            out.append(contentsOf: [bRing[s], bRing[s + 1], tRing[s + 1], bRing[s], tRing[s + 1], tRing[s]])
        }
    }
}
