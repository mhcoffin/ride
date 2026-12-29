import Foundation
import simd
import RideWorld

/// Builds sculpted, closed, outward-normal procedural meshes for cephalopods in Kelp World:
/// 8-armed Reef/Trench Octopus and Bioluminescent Jet-Pulsing Squid.
package enum KelpCephalopodMeshes {
    /// Appends a sculpted 8-armed Reef / Giant Pacific Octopus (`~2.0 m` arm span, resting flush at `y ≈ 0.0`).
    /// `extra = (species=3, armIndex [0..7], armFrac [0..1], isArm: 0=mantle / 1=arm)`.
    package static func appendOctopus(into out: inout [RideVertex]) {
        let mantleCol = SIMD4<Float>(0.76, 0.28, 0.16, 1.0)
        let spotCol = SIMD4<Float>(0.90, 0.44, 0.22, 1.0)
        let suckerCol = SIMD4<Float>(0.92, 0.78, 0.66, 1.0)

        // 1. Bulbous tilted octopus mantle + expressive head crown (`y in [0.16..0.92]`)
        let rings = 10
        let sides = 12
        var grid: [[RideVertex]] = []
        for ir in 0...rings {
            let f = Float(ir) / Float(rings)
            let theta = f * .pi
            let rProfile = sin(theta) * (0.36 + 0.12 * sin(f * .pi * 1.4))
            let y = 0.18 + (1.0 - cos(theta)) * 0.36
            let tiltZ = f * 0.22 // slight organic rearward bulbous lean
            var ring: [RideVertex] = []
            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                let ca = cos(ang), sa = sin(ang)
                let px = ca * rProfile
                let pz = sa * rProfile + tiltZ
                let n = simd_normalize(SIMD3<Float>(ca * sin(theta), -cos(theta), sa * sin(theta)))
                let col = (f > 0.35 && f < 0.78) ? spotCol : mantleCol
                ring.append(RideVertex(
                    position: SIMD3<Float>(px, y, pz),
                    normal: n,
                    color: col,
                    uv: SIMD2<Float>(f, Float(s) / Float(sides)),
                    extra: SIMD4<Float>(3.0, 0.0, f, 0.0)
                ))
            }
            grid.append(ring)
        }
        KelpPelagicFaunaMeshes.appendClosedGrid(grid, into: &out)

        // 2. Eight curved, tapering muscular arms radiating radially outward (`armIdx = 0..7`)
        let armSegs = 8
        let armSides = 6
        for armIdx in 0..<8 {
            let baseAz = Float(armIdx) / 8.0 * (.pi * 2.0) + 0.2
            let dirX = cos(baseAz)
            let dirZ = sin(baseAz)
            let perpX = -dirZ
            let perpZ = dirX
            let curlDir: Float = (armIdx % 2 == 0) ? 1.0 : -1.0

            var armGrid: [[RideVertex]] = []
            for seg in 0...armSegs {
                let u = Float(seg) / Float(armSegs) // 0 = mantle collar, 1 = curled tip
                let reach = 0.20 + u * 0.92
                let sideCurl = curlDir * pow(u, 1.8) * 0.26
                // Graceful perched arch: rests cleanly above local y = 0.01 (never penetrating flat reef ledges!)
                let rad = max(0.016, 0.115 * pow(1.0 - u, 0.85))
                let y = max(rad + 0.015, 0.24 * pow(1.0 - u, 1.7) + 0.08 + sin(u * .pi) * 0.06)

                let cx = dirX * reach + perpX * sideCurl
                let cz = dirZ * reach + perpZ * sideCurl
                let tang = simd_normalize(SIMD3<Float>(dirX + perpX * curlDir * u * 0.4, -0.25 * (1.0 - u), dirZ + perpZ * curlDir * u * 0.4))
                let upRef = SIMD3<Float>(0, 1, 0)
                let uAxis = simd_normalize(simd_cross(upRef, tang))
                let vAxis = simd_cross(tang, uAxis)

                var ring: [RideVertex] = []
                for s in 0...armSides {
                    let ang = Float(s % armSides) / Float(armSides) * (.pi * 2.0)
                    let dir = uAxis * cos(ang) + vAxis * sin(ang)
                    let p = SIMD3<Float>(cx, y, cz) + dir * rad
                    let isUnderside = dir.y < -0.25
                    ring.append(RideVertex(
                        position: p,
                        normal: simd_normalize(dir),
                        color: isUnderside ? suckerCol : mantleCol,
                        uv: SIMD2<Float>(u, Float(s) / Float(armSides)),
                        extra: SIMD4<Float>(3.0, Float(armIdx), u, 1.0)
                    ))
                }
                armGrid.append(ring)
            }
            KelpPelagicFaunaMeshes.appendClosedGrid(armGrid, into: &out)
        }
    }

    /// Appends a 1.3 m sculpted Bioluminescent Reef / Trench Squid (`z in [-0.65, +0.65]`, nose `-Z`).
    /// `extra = (species=4, part: 0=mantle/1=fin/2=tentacle, lengthT [0..1], photophoreMask)`.
    package static func appendSquid(into out: inout [RideVertex]) {
        let mantleCol = SIMD4<Float>(0.84, 0.56, 0.72, 1.0)
        let tipCol = SIMD4<Float>(0.94, 0.74, 0.84, 1.0)
        let tentCol = SIMD4<Float>(0.78, 0.44, 0.62, 1.0)

        // 1. Streamlined torpedo mantle (`z in [-0.62..+0.14]`)
        let rings = 10
        let sides = 10
        var grid: [[RideVertex]] = []
        for ir in 0...rings {
            let f = Float(ir) / Float(rings) // 0 = pointed mantle apex (-0.62), 1 = head collar (+0.14)
            let z = -0.62 + f * 0.76
            let rad: Float
            if f < 0.78 {
                rad = 0.015 + 0.145 * pow(sin((f / 0.78) * .pi * 0.5), 0.75)
            } else {
                let u = (f - 0.78) / 0.22
                rad = 0.16 - u * 0.045
            }
            let photo: Float = (f > 0.22 && f < 0.85) ? 1.0 : 0.0
            var ring: [RideVertex] = []
            for s in 0...sides {
                let ang = Float(s % sides) / Float(sides) * (.pi * 2.0)
                let ca = cos(ang), sa = sin(ang)
                let p = SIMD3<Float>(ca * rad, sa * rad, z)
                let n = simd_normalize(SIMD3<Float>(ca, sa, f < 0.35 ? -0.4 : 0.1))
                let col = f < 0.4 ? tipCol : mantleCol
                ring.append(RideVertex(
                    position: p,
                    normal: n,
                    color: col,
                    uv: SIMD2<Float>(f, Float(s) / Float(sides)),
                    extra: SIMD4<Float>(4.0, 0.0, f, photo)
                ))
            }
            grid.append(ring)
        }
        KelpPelagicFaunaMeshes.appendClosedGrid(grid, into: &out)

        // 2. Diamond stabilizing lateral fins near mantle apex (`z in [-0.58..-0.18]`)
        let finCol = SIMD4<Float>(0.92, 0.72, 0.86, 1.0)
        for side: Float in [-1.0, 1.0] {
            let a = RideVertex(position: SIMD3<Float>(side * 0.03, 0.0, -0.58), normal: SIMD3<Float>(0, 1, 0), color: finCol, uv: SIMD2<Float>(0, 0), extra: SIMD4<Float>(4.0, 1.0, 0.0, 0.5))
            let b = RideVertex(position: SIMD3<Float>(side * 0.30, 0.0, -0.38), normal: SIMD3<Float>(0, 1, 0), color: finCol, uv: SIMD2<Float>(1, 0.5), extra: SIMD4<Float>(4.0, 1.0, 1.0, 1.0))
            let c = RideVertex(position: SIMD3<Float>(side * 0.10, 0.0, -0.18), normal: SIMD3<Float>(0, 1, 0), color: finCol, uv: SIMD2<Float>(0, 1), extra: SIMD4<Float>(4.0, 1.0, 0.2, 0.5))
            // Thin double-sided wedge with outward upper + lower faces
            let aBot = RideVertex(position: a.position + SIMD3<Float>(0, -0.015, 0), normal: SIMD3<Float>(0, -1, 0), color: finCol, uv: a.uv, extra: a.extra)
            let bBot = RideVertex(position: b.position + SIMD3<Float>(0, -0.012, 0), normal: SIMD3<Float>(0, -1, 0), color: finCol, uv: b.uv, extra: b.extra)
            let cBot = RideVertex(position: c.position + SIMD3<Float>(0, -0.015, 0), normal: SIMD3<Float>(0, -1, 0), color: finCol, uv: c.uv, extra: c.extra)
            if side > 0 {
                out.append(contentsOf: [a, c, b, aBot, bBot, cBot])
            } else {
                out.append(contentsOf: [a, b, c, aBot, cBot, bBot])
            }
        }

        // 3. Trailing bundle of 8 arms + 2 longer glowing feeding tentacles (`z in [+0.12..+0.68]`)
        let tentSegs = 5
        let tentSides = 4
        for tIdx in 0..<10 {
            let isLong = (tIdx >= 8)
            let ang0 = Float(tIdx % 8) / 8.0 * (.pi * 2.0) + (isLong ? 0.39 : 0.0)
            let baseR: Float = isLong ? 0.055 : 0.075
            let len: Float = isLong ? 0.58 : 0.40
            var tGrid: [[RideVertex]] = []
            for seg in 0...tentSegs {
                let u = Float(seg) / Float(tentSegs)
                let z = 0.12 + u * len
                let spread = baseR * (1.0 - u * 0.45)
                let cx = cos(ang0) * spread
                let cy = sin(ang0) * spread
                let r = max(0.008, (isLong ? 0.018 : 0.022) * (1.0 - u * 0.65))
                var ring: [RideVertex] = []
                for s in 0...tentSides {
                    let a = Float(s % tentSides) / Float(tentSides) * (.pi * 2.0)
                    let n = SIMD3<Float>(cos(a), sin(a), 0.15)
                    ring.append(RideVertex(
                        position: SIMD3<Float>(cx + cos(a) * r, cy + sin(a) * r, z),
                        normal: simd_normalize(n),
                        color: tentCol,
                        uv: SIMD2<Float>(u, Float(s) / Float(tentSides)),
                        extra: SIMD4<Float>(4.0, 2.0, u, isLong ? 1.0 : 0.45)
                    ))
                }
                tGrid.append(ring)
            }
            KelpPelagicFaunaMeshes.appendClosedGrid(tGrid, into: &out)
        }
    }
}
