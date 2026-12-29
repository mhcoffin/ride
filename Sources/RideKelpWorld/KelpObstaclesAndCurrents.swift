import Foundation
import simd
import RideWorld

/// Analytical 3D line-segment capsule shared 1:1 between obstacle clearance, camera sweep, and structure mesh builders.
package struct KelpCapsule3D: Sendable, Equatable {
    package let a: SIMD3<Float>
    package let b: SIMD3<Float>
    package let radius: Float

    package init(a: SIMD3<Float>, b: SIMD3<Float>, radius: Float) {
        self.a = a
        self.b = b
        self.radius = max(0.1, radius)
    }

    /// Evaluates closest point on segment `ab` (in local coordinates relative to `a`) and signed clearance to `point`.
    @inline(__always)
    package func signedDistanceAndNormal(to point: SIMD3<Float>) -> (signedDist: Float, normal: SIMD3<Float>, closest: SIMD3<Float>) {
        let ab = b - a
        let abLenSq = simd_length_squared(ab)
        let t: Float = abLenSq > 1e-6 ? max(0.0, min(1.0, simd_dot(point - a, ab) / abLenSq)) : 0.0
        let closest = a + ab * t
        let diff = point - closest
        let dist = simd_length(diff)
        let normal: SIMD3<Float> = dist > 1e-5 ? (diff / dist) : SIMD3<Float>(0, 1, 0)
        return (dist - radius, normal, closest)
    }
}

/// Freestanding coral/limestone swim-through arch placed over an authored low channel (`>= 18 m` clear height).
package struct KelpReefArch: Identifiable, Sendable, Equatable {
    package let id: Int
    /// Canonical wrapped horizontal center in `[-1600, +1600)^2`.
    package let centerXZ: SIMD2<Float>
    /// Tunnel axis yaw in radians (`0` = `-Z`, increasing rotates right toward `+X`).
    package let yaw: Float
    /// Clear navigable horizontal opening width between inner pillar surfaces (`>= 24 m`).
    package let clearSpanWidth: Float
    /// Clear navigable vertical opening height above `maxSeabedInFootprint` (`>= 18 m`).
    package let clearHeight: Float
    /// Conservative analytical pillar collision radius (visual rock + displacement strictly `<= pillarRadius - 0.55 m`).
    package let pillarRadius: Float
    /// Conservative analytical lintel collision radius (visual rock + displacement strictly `<= lintelRadius - 0.55 m`).
    package let lintelRadius: Float
    /// Authored depressed channel floor elevation under the arch opening.
    package let channelFloorY: Float
    /// Elevation of the underside of the arch crown (`>= channelFloorY + clearHeight`).
    package let crownUndersideY: Float
    /// Analytical solid capsules (2 pillars + 6 vaulted lintel segments) in canonical arch-relative world coordinates.
    package let capsules: [KelpCapsule3D]
    /// Conservative 3D bounding sphere enclosing all pillars and lintel.
    package let boundingCenter: SIMD3<Float>
    package let boundingRadius: Float
    package let seed: UInt32

    /// Unit tunnel travel direction in XZ.
    package var forwardXZ: SIMD2<Float> { SIMD2<Float>(sin(yaw), -cos(yaw)) }
    /// Unit horizontal axis spanning between left (`-`) and right (`+`) pillars.
    package var spanRightXZ: SIMD2<Float> { SIMD2<Float>(cos(yaw), sin(yaw)) }
    /// Half center-to-center pillar spacing.
    package var pillarHalfSpan: Float { clearSpanWidth * 0.5 + pillarRadius }
    /// Conservative horizontal footprint radius enclosing the entire arch.
    package var footprintRadius: Float { pillarHalfSpan + pillarRadius + 2.0 }

    /// Signed distance from `worldPos` (toroidally shifted to match this arch) to the closest solid capsule.
    package func signedClearanceAndNormal(at worldPos: SIMD3<Float>) -> (signedDist: Float, normal: SIMD3<Float>, isLintel: Bool) {
        let relXZ = KelpOceanField.wrapDeltaXZ(from: centerXZ, to: SIMD2<Float>(worldPos.x, worldPos.z))
        let localPos = SIMD3<Float>(centerXZ.x + relXZ.x, worldPos.y, centerXZ.y + relXZ.y)
        var bestDist: Float = 1e6
        var bestNormal = SIMD3<Float>(0, 1, 0)
        var bestIsLintel = false
        for (idx, cap) in capsules.enumerated() {
            let res = cap.signedDistanceAndNormal(to: localPos)
            if res.signedDist < bestDist {
                bestDist = res.signedDist
                bestNormal = res.normal
                bestIsLintel = (idx >= 2)
            }
        }
        return (bestDist, bestNormal, bestIsLintel)
    }

    /// True when `worldPos` lies horizontally inside the arch's open central tunnel corridor directly under the lintel.
    package func isInsideTunnelFootprint(atWorldXZ xz: SIMD2<Float>) -> Bool {
        let rel = KelpOceanField.wrapDeltaXZ(from: centerXZ, to: xz)
        let along = abs(simd_dot(rel, forwardXZ))
        let across = abs(simd_dot(rel, spanRightXZ))
        return along <= (lintelRadius + 1.5) && across <= (clearSpanWidth * 0.5 + 1.0)
    }

    /// Visual mesh radial margin kept strictly inside the analytical collision capsules (guarantees zero triangle intrusion).
    package static let visualSafetyMargin: Float = 0.55
}

/// Sculpted dark-basalt hydrothermal volcanic chimney rising from a deep trench floor.
package struct KelpVolcanicChimney: Identifiable, Sendable, Equatable {
    package let id: Int
    package let baseXZ: SIMD2<Float>
    package let baseY: Float
    /// Deepest rooted skirt elevation strictly below the entire perimeter seabed (prevents floating downhill rims).
    package let embedBaseY: Float
    package let height: Float
    /// Conservative analytical collision radius at base and top (visual rock strictly `<= radius - visualSafetyMargin`).
    package let baseRadius: Float
    package let topRadius: Float
    package let hasActiveVent: Bool
    package let seed: UInt32

    package var topY: Float { baseY + height }
    package var boundingCenter: SIMD3<Float> { SIMD3<Float>(baseXZ.x, 0.5 * (embedBaseY + topY), baseXZ.y) }
    package var boundingRadius: Float { hypot(baseRadius + 1.5, 0.5 * (topY - embedBaseY) + 1.5) }
    package static let visualSafetyMargin: Float = 0.45

    /// Analytical conservative tapered-cylinder signed clearance & outward normal in toroidal world space.
    package func signedClearanceAndNormal(at worldPos: SIMD3<Float>) -> (signedDist: Float, normal: SIMD3<Float>) {
        let relXZ = KelpOceanField.wrapDeltaXZ(from: baseXZ, to: SIMD2<Float>(worldPos.x, worldPos.z))
        let yClamped = max(embedBaseY, min(topY, worldPos.y))
        let hFrac = max(0.0, min(1.0, (yClamped - baseY) / max(1.0, height)))
        let rAtY = baseRadius + (topRadius - baseRadius) * hFrac
        let horizDist = simd_length(relXZ)

        // Above chimney rim: distance to flat top cap disk of radius `topRadius`
        if worldPos.y > topY {
            let radialExcess = max(0.0, horizDist - topRadius)
            let dy = worldPos.y - topY
            let dist = hypot(radialExcess, dy)
            let horizDir = horizDist > 1e-4 ? (relXZ / horizDist) : SIMD2<Float>(1, 0)
            let normal = dist > 1e-5
                ? SIMD3<Float>(horizDir.x * (radialExcess / dist), dy / dist, horizDir.y * (radialExcess / dist))
                : SIMD3<Float>(0, 1, 0)
            return (dist, normal)
        }

        // Beside/inside tapered shaft
        let signedHoriz = horizDist - rAtY
        let horizDir = horizDist > 1e-4 ? (relXZ / horizDist) : SIMD2<Float>(1, 0)
        let slopeOutY = (baseRadius - topRadius) / max(1.0, height)
        let normal = simd_normalize(SIMD3<Float>(horizDir.x, slopeOutY, horizDir.y))
        return (signedHoriz, normal)
    }
}

/// Rising hydrothermal vent updraft (`+1`) or cold trench downwelling (`-1`) column in toroidal 3D ocean space.
package struct KelpVerticalCurrent: Identifiable, Sendable, Equatable {
    package let id: Int
    /// `+1` hydrothermal warm updraft, `-1` cold sapphire downwelling.
    package let kind: Int
    package let basePosition: SIMD3<Float>
    package let baseY: Float
    package let topY: Float
    package let radius: Float
    /// Peak vertical water velocity at column core (m/s, positive = updraft, negative = downwelling).
    package let peakVerticalSpeedMS: Float

    package init(
        id: Int,
        kind: Int,
        basePosition: SIMD3<Float>,
        baseY: Float,
        topY: Float,
        radius: Float,
        peakVerticalSpeedMS: Float
    ) {
        self.id = id
        self.kind = kind >= 0 ? 1 : -1
        self.basePosition = KelpOceanField.wrapPosition(basePosition)
        self.baseY = baseY
        self.topY = topY
        self.radius = max(2.0, radius)
        self.peakVerticalSpeedMS = peakVerticalSpeedMS
    }

    package func verticalVelocity(at worldPos: SIMD3<Float>) -> Float {
        guard worldPos.y >= baseY - 3.0 && worldPos.y <= topY + 3.0 else { return 0.0 }
        let dXZ = KelpOceanField.wrapDeltaXZ(
            from: SIMD2<Float>(basePosition.x, basePosition.z),
            to: SIMD2<Float>(worldPos.x, worldPos.z)
        )
        let rSq = simd_length_squared(dXZ)
        guard rSq < radius * radius else { return 0.0 }
        let rFrac = sqrt(rSq) / radius
        let radial = 1.0 - rFrac * rFrac * (3.0 - 2.0 * rFrac)
        let botT = max(0.0, min(1.0, (worldPos.y - (baseY - 3.0)) / 7.0))
        let botFade = botT * botT * (3.0 - 2.0 * botT)
        let topT = max(0.0, min(1.0, ((topY + 3.0) - worldPos.y) / 9.0))
        let topFade = topT * topT * (3.0 - 2.0 * topT)
        return peakVerticalSpeedMS * radial * botFade * topFade
    }
}

/// Sweeping curved horizontal ocean jet current (East Australian Current style) accelerating visual swim speed.
package struct KelpJetCurrent: Identifiable, Sendable, Equatable {
    package let id: Int
    package let originXZ: SIMD2<Float>
    package let directionXZ: SIMD2<Float>
    package let length: Float
    package let lateralSwayAmp: Float
    package let lateralSwayPhase: Float
    /// Nominal swim elevation (world Y meters, `< -8.0`), gently elevated over local seabed.
    package let baseY: Float
    package let tubeRadius: Float
    /// Fractional visual speed boost at centerline (e.g. `0.70` -> `1.70×` visual swim speed).
    package let speedBoost: Float

    package init(
        id: Int,
        originXZ: SIMD2<Float>,
        directionXZ: SIMD2<Float>,
        length: Float,
        lateralSwayAmp: Float,
        lateralSwayPhase: Float,
        baseY: Float,
        tubeRadius: Float,
        speedBoost: Float
    ) {
        self.id = id
        self.originXZ = KelpOceanField.wrapXZ(originXZ)
        let lenSq = simd_length_squared(directionXZ)
        self.directionXZ = lenSq > 1e-6 ? (directionXZ / sqrt(lenSq)) : SIMD2<Float>(0, -1)
        self.length = max(10.0, length)
        self.lateralSwayAmp = lateralSwayAmp
        self.lateralSwayPhase = lateralSwayPhase
        self.baseY = baseY
        self.tubeRadius = max(4.0, tubeRadius)
        self.speedBoost = max(0.0, speedBoost)
    }

    package var perpXZ: SIMD2<Float> { SIMD2<Float>(-directionXZ.y, directionXZ.x) }
    package var wrappedMidpointXZ: SIMD2<Float> { KelpOceanField.wrapXZ(originXZ + directionXZ * (length * 0.5)) }

    /// Unwrapped 3D centerline point at `u in [0...1]` suitable for emitting continuous ribbon chunks shifted toroidally.
    package func continuousCenterPosition(in field: KelpOceanField, atU uRaw: Float) -> SIMD3<Float> {
        let u = max(0.0, min(1.0, uRaw))
        let sway = sin(u * .pi * 2.0 + lateralSwayPhase) * lateralSwayAmp
        let xz = originXZ + directionXZ * (u * length) + perpXZ * sway
        let seabedY = field.seabedHeight(atWorldXZ: xz)
        let y = min(-9.5, max(baseY, seabedY + 9.0))
        return SIMD3<Float>(xz.x, y, xz.y)
    }

    package func continuousMidpoint(in field: KelpOceanField) -> SIMD3<Float> {
        continuousCenterPosition(in: field, atU: 0.5)
    }

    package func evaluateBoost(in field: KelpOceanField, at worldPos: SIMD3<Float>) -> (intensity: Float, boost: Float) {
        let posXZ = SIMD2<Float>(worldPos.x, worldPos.z)
        let relMid = KelpOceanField.wrapDeltaXZ(from: wrappedMidpointXZ, to: posXZ)
        let alongFromMid = simd_dot(relMid, directionXZ)
        let u = (alongFromMid + length * 0.5) / length
        guard u >= 0.0 && u <= 1.0 else { return (0.0, 0.0) }

        let enterT = max(0.0, min(1.0, u / 0.14))
        let exitT = max(0.0, min(1.0, (1.0 - u) / 0.14))
        let entryExit = (enterT * enterT * (3.0 - 2.0 * enterT)) * (exitT * exitT * (3.0 - 2.0 * exitT))
        guard entryExit > 0.001 else { return (0.0, 0.0) }

        let sway = sin(u * .pi * 2.0 + lateralSwayPhase) * lateralSwayAmp
        let dLat = simd_dot(relMid, perpXZ) - sway
        guard abs(dLat) < tubeRadius else { return (0.0, 0.0) }

        let centerXZ = wrappedMidpointXZ + directionXZ * alongFromMid + perpXZ * sway
        let seabedY = field.seabedHeight(atWorldXZ: centerXZ)
        let centerY = min(-9.5, max(baseY, seabedY + 9.0))
        let dY = (worldPos.y - centerY) * 1.15
        let rDist = hypot(dLat, dY)
        guard rDist < tubeRadius else { return (0.0, 0.0) }

        let t = rDist / tubeRadius
        let radial = 1.0 - t * t * (3.0 - 2.0 * t)
        let intensity = radial * entryExit
        return (intensity, speedBoost * intensity)
    }
}

/// Authored channel depression baked into `KelpOceanField` beneath each freestanding reef arch so the
/// heightfield never occupies the arch's swim-through opening.
struct KelpArchChannelDepression: Sendable, Equatable {
    let centerXZ: SIMD2<Float>
    let forwardXZ: SIMD2<Float>
    let spanRightXZ: SIMD2<Float>
    let halfLength: Float
    let halfWidth: Float
    let targetFloorY: Float
}

/// Result of querying solid non-seabed obstacles (freestanding reef arches + volcanic chimneys).
package struct KelpObstacleClearance: Sendable {
    /// Minimum signed clearance (`> 0` clear, `<= 0` penetrating) relative to the queried bounding radius.
    package let signedClearance: Float
    /// Unit outward push normal pointing away from the closest obstacle surface.
    package let outwardNormal: SIMD3<Float>
    /// True when the closest surface is an overhead arch lintel (used for vertical constraint priority).
    package let isOverheadLintel: Bool
    /// True when horizontally inside an arch's open central tunnel (reduces floor cushion to avoid lintel squeeze).
    package let insideArchTunnel: Bool
    /// Conservative underside ceiling Y of the enclosing arch lintel if `insideArchTunnel` is true, else `nil`.
    package let archCeilingY: Float?

    package static let clear = KelpObstacleClearance(
        signedClearance: 1e6,
        outwardNormal: SIMD3<Float>(0, 1, 0),
        isOverheadLintel: false,
        insideArchTunnel: false,
        archCeilingY: nil
    )
}

/// Deterministic RNG + placement planner for Kelp World's freestanding arches, volcanic chimneys, and ocean currents.
enum KelpFeaturesPlanner {
    private struct SplitMix64 {
        var state: UInt64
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

    static func buildArch(
        id: Int,
        centerXZ: SIMD2<Float>,
        yaw: Float,
        clearSpanWidth: Float,
        clearHeight: Float,
        pillarRadius: Float,
        lintelRadius: Float,
        channelFloorY: Float,
        leftFootY: Float,
        rightFootY: Float,
        seed: UInt32
    ) -> KelpReefArch {
        let wrappedCenter = KelpOceanField.wrapXZ(centerXZ)
        let spanRight = SIMD2<Float>(cos(yaw), sin(yaw))
        let halfSpan = clearSpanWidth * 0.5 + pillarRadius
        let crownUndersideY = channelFloorY + clearHeight
        let springLineY = crownUndersideY - max(4.5, clearSpanWidth * 0.18)

        let leftBase = SIMD3<Float>(wrappedCenter.x - spanRight.x * halfSpan, leftFootY, wrappedCenter.y - spanRight.y * halfSpan)
        let leftTop = SIMD3<Float>(wrappedCenter.x - spanRight.x * halfSpan, springLineY, wrappedCenter.y - spanRight.y * halfSpan)
        let rightBase = SIMD3<Float>(wrappedCenter.x + spanRight.x * halfSpan, rightFootY, wrappedCenter.y + spanRight.y * halfSpan)
        let rightTop = SIMD3<Float>(wrappedCenter.x + spanRight.x * halfSpan, springLineY, wrappedCenter.y + spanRight.y * halfSpan)

        // Even 6-segment vaulted lintel so apex vertex lands at xFrac = 0.0 (with +0.06 m chord margin so capsule underside >= crownUndersideY!)
        let lintelMidCenterY = crownUndersideY + lintelRadius + 0.06
        let lintelSegCount = 6
        var arcPts: [SIMD3<Float>] = []
        arcPts.reserveCapacity(lintelSegCount + 1)
        for i in 0...lintelSegCount {
            let t = Float(i) / Float(lintelSegCount) // 0 = left, 1 = right
            let xFrac = -1.0 + 2.0 * t
            let archRise = cos(xFrac * .pi * 0.5)
            let posXZ = wrappedCenter + spanRight * (xFrac * halfSpan)
            let y = springLineY + (lintelMidCenterY - springLineY) * pow(max(0.0, archRise), 0.72)
            arcPts.append(SIMD3<Float>(posXZ.x, y, posXZ.y))
        }

        var capsules: [KelpCapsule3D] = [
            KelpCapsule3D(a: leftBase, b: leftTop, radius: pillarRadius),
            KelpCapsule3D(a: rightBase, b: rightTop, radius: pillarRadius)
        ]
        for i in 0..<lintelSegCount {
            capsules.append(KelpCapsule3D(a: arcPts[i], b: arcPts[i + 1], radius: lintelRadius))
        }

        let minFootY = min(leftFootY, rightFootY)
        let topBoundY = lintelMidCenterY + lintelRadius + 1.0
        let midY = 0.5 * (minFootY + topBoundY)
        let halfH = 0.5 * (topBoundY - minFootY) + 1.0
        let boundR = hypot(halfSpan + pillarRadius + 2.0, halfH)

        return KelpReefArch(
            id: id,
            centerXZ: wrappedCenter,
            yaw: yaw,
            clearSpanWidth: clearSpanWidth,
            clearHeight: clearHeight,
            pillarRadius: pillarRadius,
            lintelRadius: lintelRadius,
            channelFloorY: channelFloorY,
            crownUndersideY: crownUndersideY,
            capsules: capsules,
            boundingCenter: SIMD3<Float>(wrappedCenter.x, midY, wrappedCenter.y),
            boundingRadius: boundR,
            seed: seed
        )
    }

    /// Two-phase generation: first plans arch locations & authored channel depressions so `seabedHeight`
    /// already includes the smooth arch channels, then validates final arch clear heights, chimneys, and currents!
    static func planChannelDepressions(
        seed: UInt64,
        baseSeabed: (SIMD2<Float>) -> Float,
        biomeWeights: (SIMD2<Float>) -> KelpBiomeWeights
    ) -> [(id: Int, centerXZ: SIMD2<Float>, yaw: Float, clearSpan: Float, clearHeight: Float, pillarR: Float, lintelR: Float, targetFloorY: Float, seed: UInt32, depression: KelpArchChannelDepression)] {
        var rng = SplitMix64(state: seed ^ 0xA1C4_5EED_1001)
        var specs: [(id: Int, centerXZ: SIMD2<Float>, yaw: Float, clearSpan: Float, clearHeight: Float, pillarR: Float, lintelR: Float, targetFloorY: Float, seed: UInt32, depression: KelpArchChannelDepression)] = []

        func canPlace(centerXZ: SIMD2<Float>, footprintR: Float) -> Bool {
            // Keep opening spawn bubble clear (40 m around (0, 0))
            let dSpawn = simd_length(KelpOceanField.wrapDeltaXZ(from: .zero, to: centerXZ))
            if dSpawn < footprintR + 40.0 { return false }
            for existing in specs {
                let existFootR = existing.clearSpan * 0.5 + existing.pillarR * 2.0 + 2.0
                let minCenterSep = footprintR + existFootR + 24.0 // >= 18 m navigable gap + margin
                let d = simd_length(KelpOceanField.wrapDeltaXZ(from: existing.centerXZ, to: centerXZ))
                if d < minCenterSep { return false }
            }
            return true
        }

        // 1. Authored hero swim-through coral arch straight ahead in the opening vista at (0, -172) facing -Z!
        let heroCenter = SIMD2<Float>(0.0, -172.0)
        let heroClearSpan: Float = 28.0
        let heroClearH: Float = 20.5
        let heroPillarR: Float = 4.4
        let heroLintelR: Float = 3.6
        let heroFloorY: Float = min(-36.5, baseSeabed(heroCenter) - 2.0)
        let heroDep = KelpArchChannelDepression(
            centerXZ: heroCenter,
            forwardXZ: SIMD2<Float>(0, -1),
            spanRightXZ: SIMD2<Float>(1, 0),
            halfLength: 26.0,
            halfWidth: heroClearSpan * 0.5 + heroPillarR * 0.6,
            targetFloorY: heroFloorY
        )
        specs.append((0, heroCenter, 0.0, heroClearSpan, heroClearH, heroPillarR, heroLintelR, heroFloorY, UInt32(truncatingIfNeeded: seed ^ 0x1111), heroDep))

        // 2. Scatter 15 additional freestanding arches across sunlit coral & kelp shelves
        var attempts = 0
        while specs.count < 16 && attempts < 280 {
            attempts += 1
            let cx = rng.nextRange(-1520.0, 1520.0)
            let cz = rng.nextRange(-1520.0, 1520.0)
            let pt = SIMD2<Float>(cx, cz)
            let w = biomeWeights(pt)
            guard (w.coral + w.kelp * 0.75) > 0.42 else { continue }
            let rawY = baseSeabed(pt)
            guard rawY <= -28.0 && rawY >= -68.0 else { continue }

            let clearSpan = rng.nextRange(24.0, 32.0)
            let clearH = rng.nextRange(18.5, 22.0)
            let pillarR = rng.nextRange(3.8, 4.9)
            let lintelR = rng.nextRange(3.2, 4.0)
            let footprintR = clearSpan * 0.5 + pillarR * 2.0 + 2.0
            guard canPlace(centerXZ: pt, footprintR: footprintR) else { continue }

            let targetFloorY = max(-72.0, min(rawY - 1.5, -(clearH + lintelR * 2.0 + 8.5)))
            // Ensure crown stays comfortably underwater (<= -6.5 m)
            guard targetFloorY + clearH + lintelR * 2.0 <= -6.5 else { continue }

            let yaw = rng.nextRange(0.0, .pi * 2.0)
            let dep = KelpArchChannelDepression(
                centerXZ: pt,
                forwardXZ: SIMD2<Float>(sin(yaw), -cos(yaw)),
                spanRightXZ: SIMD2<Float>(cos(yaw), sin(yaw)),
                halfLength: 24.0,
                halfWidth: clearSpan * 0.5 + pillarR * 0.5,
                targetFloorY: targetFloorY
            )
            specs.append((specs.count, pt, yaw, clearSpan, clearH, pillarR, lintelR, targetFloorY, UInt32(truncatingIfNeeded: rng.next()), dep))
        }
        return specs
    }

    static func buildFeatures(
        seed: UInt64,
        archSpecs: [(id: Int, centerXZ: SIMD2<Float>, yaw: Float, clearSpan: Float, clearHeight: Float, pillarR: Float, lintelR: Float, targetFloorY: Float, seed: UInt32, depression: KelpArchChannelDepression)],
        finalSeabed: (SIMD2<Float>) -> Float,
        biomeWeights: (SIMD2<Float>) -> KelpBiomeWeights
    ) -> (arches: [KelpReefArch], chimneys: [KelpVolcanicChimney], verticalCurrents: [KelpVerticalCurrent], jetCurrents: [KelpJetCurrent]) {
        var rng = SplitMix64(state: seed ^ 0xC41A_7E00_2002)

        func minPerimeterSeabed(centerXZ: SIMD2<Float>, radius: Float) -> Float {
            var minY = finalSeabed(centerXZ)
            let sampleR = radius + 1.5
            for s in 0..<8 {
                let ang = Float(s) / 8.0 * (.pi * 2.0)
                let pt = KelpOceanField.wrapXZ(centerXZ + SIMD2<Float>(cos(ang) * sampleR, sin(ang) * sampleR))
                minY = min(minY, finalSeabed(pt))
            }
            return minY
        }

        // 1. Finalize freestanding arches, measuring exact max seabed across the entire tunnel footprint
        //    AND grounding left/right pillar feet independently below their local perimeter seabed!
        var arches: [KelpReefArch] = []
        arches.reserveCapacity(archSpecs.count)
        for sp in archSpecs {
            let fwd = SIMD2<Float>(sin(sp.yaw), -cos(sp.yaw))
            let right = SIMD2<Float>(cos(sp.yaw), sin(sp.yaw))
            var maxTunnelFloorY = finalSeabed(sp.centerXZ)
            for ia in -2...2 {
                let along = Float(ia) * (sp.lintelR * 0.85)
                for ir in -3...3 {
                    let across = Float(ir) * (sp.clearSpan * 0.16)
                    let probe = KelpOceanField.wrapXZ(sp.centerXZ + fwd * along + right * across)
                    maxTunnelFloorY = max(maxTunnelFloorY, finalSeabed(probe))
                }
            }
            let effectiveFloorY = maxTunnelFloorY + KelpOceanField.seabedChordMargin
            let safeClearH = max(18.5, sp.clearHeight)
            let halfSpan = sp.clearSpan * 0.5 + sp.pillarR
            let leftXZ = KelpOceanField.wrapXZ(sp.centerXZ - right * halfSpan)
            let rightXZ = KelpOceanField.wrapXZ(sp.centerXZ + right * halfSpan)
            let leftFootY = min(effectiveFloorY - 4.0, minPerimeterSeabed(centerXZ: leftXZ, radius: sp.pillarR) - 3.5)
            let rightFootY = min(effectiveFloorY - 4.0, minPerimeterSeabed(centerXZ: rightXZ, radius: sp.pillarR) - 3.5)

            let arch = buildArch(
                id: sp.id,
                centerXZ: sp.centerXZ,
                yaw: sp.yaw,
                clearSpanWidth: sp.clearSpan,
                clearHeight: safeClearH,
                pillarRadius: sp.pillarR,
                lintelRadius: sp.lintelR,
                channelFloorY: effectiveFloorY,
                leftFootY: leftFootY,
                rightFootY: rightFootY,
                seed: sp.seed
            )
            // Only keep arches whose crown stays safely below surface waves
            if arch.crownUndersideY + arch.lintelRadius * 2.0 <= -5.5 {
                arches.append(arch)
            }
        }

        // 2. Place volcanic black-smoker chimneys in deep vent trenches (enforcing >= 18 m navigable gap from all arches & chimneys!)
        var chimneys: [KelpVolcanicChimney] = []
        var verticalCurrents: [KelpVerticalCurrent] = []

        func chimneyClear(xz: SIMD2<Float>, baseR: Float) -> Bool {
            let dSpawn = simd_length(KelpOceanField.wrapDeltaXZ(from: .zero, to: xz))
            if dSpawn < baseR + 40.0 { return false }
            for arch in arches {
                let minSep = arch.footprintRadius + baseR + 20.0
                if simd_length(KelpOceanField.wrapDeltaXZ(from: arch.centerXZ, to: xz)) < minSep { return false }
            }
            for ch in chimneys {
                let minSep = ch.baseRadius + baseR + 20.0
                if simd_length(KelpOceanField.wrapDeltaXZ(from: ch.baseXZ, to: xz)) < minSep { return false }
            }
            return true
        }

        // Authored opening-vista volcanic chimney + warm hydrothermal updraft off to right-forward (+155, -165)
        let heroVentXZ = SIMD2<Float>(155.0, -165.0)
        let heroVentBaseY = finalSeabed(heroVentXZ)
        if chimneyClear(xz: heroVentXZ, baseR: 4.2) {
            let heroEmbedY = min(heroVentBaseY - 2.5, minPerimeterSeabed(centerXZ: heroVentXZ, radius: 4.2) - 3.0)
            let ch = KelpVolcanicChimney(
                id: 0,
                baseXZ: heroVentXZ,
                baseY: heroVentBaseY,
                embedBaseY: heroEmbedY,
                height: 18.0,
                baseRadius: 4.2,
                topRadius: 2.0,
                hasActiveVent: true,
                seed: UInt32(truncatingIfNeeded: seed ^ 0x5555)
            )
            chimneys.append(ch)
            verticalCurrents.append(KelpVerticalCurrent(
                id: 0,
                kind: 1,
                basePosition: SIMD3<Float>(ch.baseXZ.x, ch.topY, ch.baseXZ.y),
                baseY: ch.topY - 1.0,
                topY: min(-10.0, ch.topY + 62.0),
                radius: 17.5,
                peakVerticalSpeedMS: 3.8
            ))
        }

        var chAttempts = 0
        while chimneys.count < 22 && chAttempts < 420 {
            chAttempts += 1
            let pt = SIMD2<Float>(rng.nextRange(-1520.0, 1520.0), rng.nextRange(-1520.0, 1520.0))
            let w = biomeWeights(pt)
            guard w.vent > 0.34 else { continue }
            let baseY = finalSeabed(pt)
            guard baseY < -62.0 else { continue }
            let baseR = rng.nextRange(3.2, 4.6)
            guard chimneyClear(xz: pt, baseR: baseR) else { continue }
            let height = rng.nextRange(11.0, 21.0)
            let topR = baseR * rng.nextRange(0.44, 0.56)
            let isActive = rng.nextUnit() < 0.72
            let embedY = min(baseY - 2.5, minPerimeterSeabed(centerXZ: pt, radius: baseR) - 3.0)
            let ch = KelpVolcanicChimney(
                id: chimneys.count,
                baseXZ: pt,
                baseY: baseY,
                embedBaseY: embedY,
                height: height,
                baseRadius: baseR,
                topRadius: topR,
                hasActiveVent: isActive,
                seed: UInt32(truncatingIfNeeded: rng.next())
            )
            chimneys.append(ch)
            if isActive {
                let topPlume = min(-9.0, ch.topY + rng.nextRange(48.0, 74.0))
                verticalCurrents.append(KelpVerticalCurrent(
                    id: verticalCurrents.count,
                    kind: 1,
                    basePosition: SIMD3<Float>(ch.baseXZ.x, ch.topY, ch.baseXZ.y),
                    baseY: ch.topY - 1.0,
                    topY: topPlume,
                    radius: rng.nextRange(14.5, 21.0),
                    peakVerticalSpeedMS: rng.nextRange(2.6, 4.4)
                ))
            }
        }

        // 3. Cold downwelling columns along pelagic drop-offs & deep shelf walls
        var downAttempts = 0
        var downCount = 0
        while downCount < 10 && downAttempts < 240 {
            downAttempts += 1
            let pt = SIMD2<Float>(rng.nextRange(-1520.0, 1520.0), rng.nextRange(-1520.0, 1520.0))
            let w = biomeWeights(pt)
            guard (w.pelagic + w.vent * 0.5) > 0.40 else { continue }
            let floorY = finalSeabed(pt)
            guard floorY < -68.0 else { continue }
            guard chimneyClear(xz: pt, baseR: 12.0) else { continue }
            var overlapsCurrent = false
            for vc in verticalCurrents {
                let d = simd_length(KelpOceanField.wrapDeltaXZ(from: SIMD2<Float>(vc.basePosition.x, vc.basePosition.z), to: pt))
                if d < vc.radius + 32.0 { overlapsCurrent = true; break }
            }
            if overlapsCurrent { continue }
            let rad = rng.nextRange(15.0, 21.0)
            verticalCurrents.append(KelpVerticalCurrent(
                id: verticalCurrents.count,
                kind: -1,
                basePosition: SIMD3<Float>(pt.x, floorY + 10.0, pt.y),
                baseY: floorY + 10.0,
                topY: -12.0,
                radius: rad,
                peakVerticalSpeedMS: -rng.nextRange(2.2, 3.8)
            ))
            downCount += 1
        }

        // 4. Sweeping curved ocean jet currents (East Australian Current style) kept clear of solid pillars & chimneys
        var jetCurrents: [KelpJetCurrent] = []
        // Opening-vista welcoming jet current sweeping diagonally across the left-forward kelp/pelagic lane
        jetCurrents.append(KelpJetCurrent(
            id: 0,
            originXZ: SIMD2<Float>(-95.0, -30.0),
            directionXZ: simd_normalize(SIMD2<Float>(0.22, -0.975)),
            length: 340.0,
            lateralSwayAmp: 22.0,
            lateralSwayPhase: 0.4,
            baseY: -24.0,
            tubeRadius: 17.5,
            speedBoost: 0.68
        ))

        var jetAttempts = 0
        while jetCurrents.count < 12 && jetAttempts < 240 {
            jetAttempts += 1
            let orig = SIMD2<Float>(rng.nextRange(-1500.0, 1500.0), rng.nextRange(-1500.0, 1500.0))
            let ang = rng.nextRange(0.0, .pi * 2.0)
            let dir = SIMD2<Float>(cos(ang), sin(ang))
            let len = rng.nextRange(270.0, 420.0)
            let swayAmp = rng.nextRange(14.0, 32.0)
            let swayPhase = rng.nextRange(0.0, .pi * 2.0)
            let baseY = rng.nextRange(-48.0, -18.0)
            let tubeR = rng.nextRange(15.5, 21.0)
            let boost = rng.nextRange(0.55, 0.75)

            // Verify sample points along the centerline don't collide with arch pillars or volcanic chimneys
            let perp = SIMD2<Float>(-dir.y, dir.x)
            var blocked = false
            for s in 0...8 {
                let u = Float(s) / 8.0
                let sway = sin(u * .pi * 2.0 + swayPhase) * swayAmp
                let pXZ = KelpOceanField.wrapXZ(orig + dir * (u * len) + perp * sway)
                let floorY = finalSeabed(pXZ)
                let py = min(-9.5, max(baseY, floorY + 9.0))
                let p3 = SIMD3<Float>(pXZ.x, py, pXZ.y)
                for arch in arches {
                    let clr = arch.signedClearanceAndNormal(at: p3)
                    if clr.signedDist < 6.0 { blocked = true; break }
                }
                if blocked { break }
                for ch in chimneys {
                    let clr = ch.signedClearanceAndNormal(at: p3)
                    if clr.signedDist < 6.0 { blocked = true; break }
                }
                if blocked { break }
            }
            if blocked { continue }
            jetCurrents.append(KelpJetCurrent(
                id: jetCurrents.count,
                originXZ: orig,
                directionXZ: dir,
                length: len,
                lateralSwayAmp: swayAmp,
                lateralSwayPhase: swayPhase,
                baseY: baseY,
                tubeRadius: tubeR,
                speedBoost: boost
            ))
        }

        return (arches, chimneys, verticalCurrents, jetCurrents)
    }
}
