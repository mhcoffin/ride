import Foundation
import simd
import RideWorld

/// Builds sculpted, closed, outward-normal procedural meshes for pelagic marine fauna in Kelp World:
/// Humpback/Blue Whale, Reef/Pelagic Shark, and Schooling Reef/Pelagic Baitfish.
/// Local coordinate convention: nose toward `-Z`, tail toward `+Z`, dorsal `+Y`, right `+X`.
package enum KelpPelagicFaunaMeshes {
    /// Appends a 16 m sculpted Humpback Whale (`z in [-8.0, +8.0]`, flipper span `±4.8 m`).
    /// `extra = (species=0, part: 0=body/1=flipper/2=fluke, spineT [0..1], countershade)`.
    package static func appendWhale(into out: inout [RideVertex]) {
        let length: Float = 16.0
        let halfL: Float = length * 0.5
        let rings = 20
        let sides = 14

        // 1. Hydrofoil torso with smooth elliptical cross-sections, rostrum snout, ventral throat pleats & dorsal hump
        var grid: [[RideVertex]] = []
        grid.reserveCapacity(rings + 1)

        for ir in 0...rings {
            let t = Float(ir) / Float(rings) // 0 = nose (-8.0), 1 = tail stock (+7.0)
            let z = -halfL + t * (length - 1.0)
            let halfW: Float
            let halfH: Float
            let centerY: Float
            if t < 0.22 {
                let u = t / 0.22
                let s = pow(max(0.001, sin(u * .pi * 0.5)), 0.72)
                halfW = 0.14 + 1.55 * s
                halfH = 0.12 + 1.48 * s
                centerY = -0.15 * (1.0 - u)
            } else {
                let u = (t - 0.22) / 0.78
                let taper = pow(max(0.0, 1.0 - u), 1.25)
                halfW = 0.22 + 1.47 * taper
                halfH = 0.24 + 1.36 * taper
                // Subtle dorsal hump near t ~ 0.65
                let hump = exp(-pow((t - 0.66) / 0.06, 2.0)) * 0.28
                centerY = hump * 0.45
            }

            var ring: [RideVertex] = []
            ring.reserveCapacity(sides + 1)
            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                let ca = cos(ang), sa = sin(ang)
                // Ventral throat pleats along front underside (`t in 0.08..0.46`, `sa < -0.2`)
                let pleatMask = (t > 0.08 && t < 0.46 && sa < -0.15) ? Float(1.0) : Float(0.0)
                let pleat = 1.0 + pleatMask * 0.035 * sin(ang * 14.0)
                let px = ca * halfW * pleat
                let py = centerY + sa * halfH * pleat
                let n = simd_normalize(SIMD3<Float>(ca / max(0.15, halfW), sa / max(0.15, halfH), (t < 0.18 ? -0.35 : 0.18)))

                // Deep slate-indigo dorsal back, pearlescent pale-blue ventral belly
                let dorsalT = max(0.0, min(1.0, (sa + 0.35) / 0.75))
                let backCol = SIMD3<Float>(0.10, 0.16, 0.24)
                let bellyCol = SIMD3<Float>(0.68, 0.76, 0.80)
                let col = bellyCol + (backCol - bellyCol) * dorsalT
                ring.append(RideVertex(
                    position: SIMD3<Float>(px, py, z),
                    normal: n,
                    color: SIMD4<Float>(col, 1.0),
                    uv: SIMD2<Float>(t, Float(s) / Float(sides)),
                    extra: SIMD4<Float>(0.0, 0.0, t, dorsalT)
                ))
            }
            grid.append(ring)
        }
        appendClosedGrid(grid, into: &out)

        // 2. Iconic scalloped Humpback pectoral flippers (left & right, reaching ±4.8 m)
        let flipperTopCol = SIMD4<Float>(0.12, 0.18, 0.26, 1.0)
        let flipperBotCol = SIMD4<Float>(0.76, 0.82, 0.86, 1.0)
        for side: Float in [-1.0, 1.0] {
            appendWingFoil(
                rootPos: SIMD3<Float>(side * 1.35, -0.38, -2.6),
                spanDir: SIMD3<Float>(side * 0.92, -0.22, 0.32),
                chordDir: SIMD3<Float>(0.0, 0.0, 1.0),
                spanLen: 3.65,
                rootChord: 1.55,
                tipChord: 0.42,
                rootThick: 0.22,
                tipThick: 0.06,
                segs: 6,
                topColor: flipperTopCol,
                botColor: flipperBotCol,
                speciesID: 0.0,
                partID: 1.0,
                spineT: 0.34,
                into: &out
            )
        }

        // 3. Broad horizontal tail fluke (`x in [-2.85...+2.85]` at `z in [+6.6...+8.1]`)
        for side: Float in [-1.0, 1.0] {
            appendWingFoil(
                rootPos: SIMD3<Float>(side * 0.14, 0.0, 6.75),
                spanDir: SIMD3<Float>(side * 0.94, 0.0, 0.34),
                chordDir: SIMD3<Float>(0.0, 0.0, 1.0),
                spanLen: 2.85,
                rootChord: 1.35,
                tipChord: 0.30,
                rootThick: 0.16,
                tipThick: 0.04,
                segs: 5,
                topColor: flipperTopCol,
                botColor: flipperBotCol,
                speciesID: 0.0,
                partID: 2.0,
                spineT: 0.96,
                into: &out
            )
        }
    }

    /// Appends a 3.6 m sculpted Reef / Pelagic Shark (`z in [-1.8, +1.8]`, pectoral span `±1.15 m`).
    /// `extra = (species=1, part: 0=body/1=fin, spineT [0..1], countershade)`.
    package static func appendShark(into out: inout [RideVertex]) {
        let length: Float = 3.6
        let halfL: Float = length * 0.5
        let rings = 16
        let sides = 12

        var grid: [[RideVertex]] = []
        grid.reserveCapacity(rings + 1)

        for ir in 0...rings {
            let t = Float(ir) / Float(rings) // 0 = snout (-1.8), 1 = caudal peduncle (+1.32)
            let z = -halfL + t * (length - 0.48)
            let halfW: Float
            let halfH: Float
            if t < 0.28 {
                let u = t / 0.28
                let s = pow(max(0.001, sin(u * .pi * 0.5)), 0.78)
                halfW = 0.04 + 0.34 * s
                halfH = 0.03 + 0.32 * s
            } else {
                let u = (t - 0.28) / 0.72
                let taper = pow(max(0.0, 1.0 - u), 1.35)
                halfW = 0.045 + 0.335 * taper
                halfH = 0.055 + 0.295 * taper
            }

            var ring: [RideVertex] = []
            ring.reserveCapacity(sides + 1)
            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                let ca = cos(ang), sa = sin(ang)
                let px = ca * halfW
                let py = sa * halfH
                let n = simd_normalize(SIMD3<Float>(ca / max(0.04, halfW), sa / max(0.04, halfH), (t < 0.22 ? -0.35 : 0.15)))
                let dorsalT = max(0.0, min(1.0, (sa + 0.22) / 0.45))
                let backCol = SIMD3<Float>(0.22, 0.28, 0.34)
                let bellyCol = SIMD3<Float>(0.84, 0.88, 0.90)
                let col = bellyCol + (backCol - bellyCol) * dorsalT
                ring.append(RideVertex(
                    position: SIMD3<Float>(px, py, z),
                    normal: n,
                    color: SIMD4<Float>(col, 1.0),
                    uv: SIMD2<Float>(t, Float(s) / Float(sides)),
                    extra: SIMD4<Float>(1.0, 0.0, t, dorsalT)
                ))
            }
            grid.append(ring)
        }
        appendClosedGrid(grid, into: &out)

        let finCol = SIMD4<Float>(0.18, 0.24, 0.30, 1.0)
        let finBotCol = SIMD4<Float>(0.72, 0.78, 0.82, 1.0)

        // Iconic swept triangular dorsal fin
        appendVerticalFin(
            rootPos: SIMD3<Float>(0, 0.28, -0.24),
            spanDir: SIMD3<Float>(0, 0.90, 0.44),
            chordDir: SIMD3<Float>(0, 0, 1),
            spanLen: 0.62,
            rootChord: 0.56,
            tipChord: 0.10,
            thick: 0.05,
            color: finCol,
            speciesID: 1.0,
            spineT: 0.44,
            into: &out
        )
        // Paired swept pectoral fins
        for side: Float in [-1.0, 1.0] {
            appendWingFoil(
                rootPos: SIMD3<Float>(side * 0.28, -0.14, -0.58),
                spanDir: SIMD3<Float>(side * 0.88, -0.24, 0.40),
                chordDir: SIMD3<Float>(0, 0, 1),
                spanLen: 0.92,
                rootChord: 0.46,
                tipChord: 0.10,
                rootThick: 0.055,
                tipThick: 0.018,
                segs: 4,
                topColor: finCol,
                botColor: finBotCol,
                speciesID: 1.0,
                partID: 1.0,
                spineT: 0.34,
                into: &out
            )
        }
        // Asymmetric heterocercal crescent tail fin (tall upper lobe + shorter lower lobe)
        appendVerticalFin(
            rootPos: SIMD3<Float>(0, 0.02, 1.26),
            spanDir: SIMD3<Float>(0, 0.72, 0.69),
            chordDir: SIMD3<Float>(0, 0, 1),
            spanLen: 0.82,
            rootChord: 0.28,
            tipChord: 0.06,
            thick: 0.036,
            color: finCol,
            speciesID: 1.0,
            spineT: 0.96,
            into: &out
        )
        appendVerticalFin(
            rootPos: SIMD3<Float>(0, -0.02, 1.26),
            spanDir: SIMD3<Float>(0, -0.68, 0.73),
            chordDir: SIMD3<Float>(0, 0, 1),
            spanLen: 0.48,
            rootChord: 0.22,
            tipChord: 0.05,
            thick: 0.030,
            color: finCol,
            speciesID: 1.0,
            spineT: 0.96,
            into: &out
        )
    }

    /// Appends a crisp, expressive schooling Reef / Kelp Fish (`length 0.56 m`, `z in [-0.28, +0.28]`)
    /// with deep reef-fish body silhouette, swept dorsal fin, and forked tail fin!
    /// `extra = (species=2, part: 0=body/1=fin, spineT [0..1], flankOrDorsal: 0..1)`.
    package static func appendSchoolingFish(into out: inout [RideVertex]) {
        let halfL: Float = 0.28
        let stations: [(t: Float, w: Float, h: Float)] = [
            (0.00, 0.006, 0.010),
            (0.20, 0.052, 0.105),
            (0.46, 0.058, 0.122),
            (0.74, 0.024, 0.052),
            (0.88, 0.012, 0.022)
        ]
        let sides = 6
        var grid: [[RideVertex]] = []
        for st in stations {
            let z = -halfL + st.t * (halfL * 1.84)
            var ring: [RideVertex] = []
            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                let ca = cos(ang), sa = sin(ang)
                let px = ca * st.w
                let py = sa * st.h
                let n = simd_normalize(SIMD3<Float>(ca / max(0.008, st.w), sa / max(0.010, st.h), st.t < 0.25 ? -0.35 : 0.20))
                let dorsalT = max(0.0, min(1.0, (sa + 0.30) / 0.85))
                let backCol = SIMD3<Float>(0.18, 0.58, 0.78)
                let flankCol = SIMD3<Float>(0.90, 0.95, 0.98)
                let col = flankCol + (backCol - flankCol) * dorsalT
                ring.append(RideVertex(
                    position: SIMD3<Float>(px, py, z),
                    normal: n,
                    color: SIMD4<Float>(col, 1.0),
                    uv: SIMD2<Float>(st.t, Float(s) / Float(sides)),
                    extra: SIMD4<Float>(2.0, 0.0, st.t, dorsalT)
                ))
            }
            grid.append(ring)
        }
        appendClosedGrid(grid, into: &out)

        // Swept dorsal crest + forked bright tail fin (part = 1.0 so shader can tint bright contrasting fins!)
        let finCol = SIMD4<Float>(0.96, 0.82, 0.26, 1.0)
        appendVerticalFin(
            rootPos: SIMD3<Float>(0, 0.095, -0.04),
            spanDir: SIMD3<Float>(0, 0.72, 0.69),
            chordDir: SIMD3<Float>(0, 0, 1),
            spanLen: 0.095,
            rootChord: 0.16,
            tipChord: 0.04,
            thick: 0.012,
            color: finCol,
            speciesID: 2.0,
            spineT: 0.48,
            into: &out
        )
        appendVerticalFin(
            rootPos: SIMD3<Float>(0, 0.0, 0.18),
            spanDir: SIMD3<Float>(0, 0.58, 0.81),
            chordDir: SIMD3<Float>(0, 0, 1),
            spanLen: 0.135,
            rootChord: 0.056,
            tipChord: 0.018,
            thick: 0.011,
            color: finCol,
            speciesID: 2.0,
            spineT: 0.96,
            into: &out
        )
        appendVerticalFin(
            rootPos: SIMD3<Float>(0, 0.0, 0.18),
            spanDir: SIMD3<Float>(0, -0.58, 0.81),
            chordDir: SIMD3<Float>(0, 0, 1),
            spanLen: 0.135,
            rootChord: 0.056,
            tipChord: 0.018,
            thick: 0.011,
            color: finCol,
            speciesID: 2.0,
            spineT: 0.96,
            into: &out
        )
    }

    // MARK: - Shared Closed-Surface Mesh Helpers (Strict Outward Normals!)

    package static func appendClosedGrid(_ grid: [[RideVertex]], into out: inout [RideVertex]) {
        guard grid.count >= 2 else { return }
        for ir in 0..<(grid.count - 1) {
            let r0 = grid[ir]
            let r1 = grid[ir + 1]
            let cols = min(r0.count, r1.count) - 1
            guard cols > 0 else { continue }
            for s in 0..<cols {
                out.append(contentsOf: [r0[s], r0[s + 1], r1[s + 1], r0[s], r1[s + 1], r1[s]])
            }
        }
        // Seal front & rear pole rings cleanly with axis-derived outward normals
        if let first = grid.first, first.count >= 4 {
            let cols = first.count - 1
            var avgPos = SIMD3<Float>.zero
            for s in 0..<cols { avgPos += first[s].position }
            avgPos /= Float(cols)
            var nextAvg = SIMD3<Float>.zero
            let second = grid[1]
            let sCols = min(cols, second.count - 1)
            for s in 0..<sCols { nextAvg += second[s].position }
            nextAvg /= Float(max(1, sCols))
            let axis = avgPos - nextAvg
            let capN = simd_length_squared(axis) > 1e-6 ? simd_normalize(axis) : SIMD3<Float>(0, 0, -1)
            let cap = RideVertex(position: avgPos, normal: capN, color: first[0].color, uv: first[0].uv, extra: first[0].extra)
            for s in 0..<cols {
                out.append(contentsOf: [cap, first[s + 1], first[s]])
            }
        }
        if let last = grid.last, last.count >= 4 {
            let cols = last.count - 1
            var avgPos = SIMD3<Float>.zero
            for s in 0..<cols { avgPos += last[s].position }
            avgPos /= Float(cols)
            var prevAvg = SIMD3<Float>.zero
            let prev = grid[grid.count - 2]
            let pCols = min(cols, prev.count - 1)
            for s in 0..<pCols { prevAvg += prev[s].position }
            prevAvg /= Float(max(1, pCols))
            let axis = avgPos - prevAvg
            let capN = simd_length_squared(axis) > 1e-6 ? simd_normalize(axis) : SIMD3<Float>(0, 0, 1)
            let cap = RideVertex(position: avgPos, normal: capN, color: last[0].color, uv: last[0].uv, extra: last[0].extra)
            for s in 0..<cols {
                out.append(contentsOf: [cap, last[s], last[s + 1]])
            }
        }
    }

    private static func appendWingFoil(
        rootPos: SIMD3<Float>,
        spanDir: SIMD3<Float>,
        chordDir: SIMD3<Float>,
        spanLen: Float,
        rootChord: Float,
        tipChord: Float,
        rootThick: Float,
        tipThick: Float,
        segs: Int,
        topColor: SIMD4<Float>,
        botColor: SIMD4<Float>,
        speciesID: Float,
        partID: Float,
        spineT: Float,
        into out: inout [RideVertex]
    ) {
        let sDir = simd_normalize(spanDir)
        let cDir = simd_normalize(chordDir)
        var upAxis = simd_cross(cDir, sDir)
        if upAxis.y < 0.0 { upAxis = -upAxis }
        upAxis = simd_length_squared(upAxis) > 1e-6 ? simd_normalize(upAxis) : SIMD3<Float>(0, 1, 0)

        var rings: [[RideVertex]] = []
        let profileSides = 6
        for i in 0...segs {
            let f = Float(i) / Float(segs)
            let center = rootPos + sDir * (f * spanLen)
            let chord = rootChord + (tipChord - rootChord) * pow(f, 0.85)
            let thick = rootThick + (tipThick - rootThick) * f
            var ring: [RideVertex] = []
            for s in 0...profileSides {
                let ang = Float(s % profileSides) / Float(profileSides) * (.pi * 2.0)
                let ca = cos(ang), sa = sin(ang)
                let p = center + cDir * (ca * chord * 0.5) + upAxis * (sa * thick * 0.5)
                let n = simd_normalize(cDir * (ca * 0.35) + upAxis * sa)
                let col = sa >= 0 ? topColor : botColor
                ring.append(RideVertex(
                    position: p,
                    normal: n,
                    color: col,
                    uv: SIMD2<Float>(spineT, f),
                    extra: SIMD4<Float>(speciesID, partID, spineT, sa >= 0 ? 1.0 : 0.0)
                ))
            }
            rings.append(ring)
        }
        appendClosedGrid(rings, into: &out)
    }

    private static func appendVerticalFin(
        rootPos: SIMD3<Float>,
        spanDir: SIMD3<Float>,
        chordDir: SIMD3<Float>,
        spanLen: Float,
        rootChord: Float,
        tipChord: Float,
        thick: Float,
        color: SIMD4<Float>,
        speciesID: Float,
        spineT: Float,
        into out: inout [RideVertex]
    ) {
        let sDir = simd_normalize(spanDir)
        let cDir = simd_normalize(chordDir)
        let sideAxis = SIMD3<Float>(1, 0, 0)
        let segs = 3
        let profileSides = 6
        var rings: [[RideVertex]] = []
        for i in 0...segs {
            let f = Float(i) / Float(segs)
            let center = rootPos + sDir * (f * spanLen)
            let chord = rootChord + (tipChord - rootChord) * f
            let th = thick * (1.0 - f * 0.70)
            var ring: [RideVertex] = []
            for s in 0...profileSides {
                let ang = Float(s % profileSides) / Float(profileSides) * (.pi * 2.0)
                let ca = cos(ang), sa = sin(ang)
                let p = center + cDir * (ca * chord * 0.5) + sideAxis * (sa * th * 0.5)
                let n = simd_normalize(cDir * (ca * 0.25) + sideAxis * sa)
                ring.append(RideVertex(
                    position: p,
                    normal: n,
                    color: color,
                    uv: SIMD2<Float>(spineT, f),
                    extra: SIMD4<Float>(speciesID, 1.0, spineT, 0.85)
                ))
            }
            rings.append(ring)
        }
        appendClosedGrid(rings, into: &out)
    }
}
