import Foundation
import simd

/// Interleaved vertex structure shared with Metal shaders.
public struct RideVertex {
    public var position: SIMD3<Float>
    public var normal: SIMD3<Float>
    public var color: SIMD4<Float>
    public var uv: SIMD2<Float>        // x = road/local U, y = course distance (meters)
    public var extra: SIMD4<Float>     // x = materialID, y = relHeight, z = powerFraction, w = emissive

    public init(
        position: SIMD3<Float>,
        normal: SIMD3<Float>,
        color: SIMD4<Float>,
        uv: SIMD2<Float>,
        extra: SIMD4<Float>
    ) {
        self.position = position
        self.normal = normal
        self.color = color
        self.uv = uv
        self.extra = extra
    }
}

public enum RideMaterialID: Float {
    case road = 0.0
    case terrain = 1.0
    case gate = 2.0
    case propTree = 3.0
    case propBollard = 4.0
    case rider = 5.0
    case water = 6.0
    case bridge = 7.0
    case wildlife = 8.0
}

public struct CourseMeshData {
    public let worldVertices: [RideVertex]
    public let riderVertices: [RideVertex]
}

public enum CourseMeshBuilder {
    public static func build(course: Course) -> CourseMeshData {
        var vertices: [RideVertex] = []
        vertices.reserveCapacity(course.samples.count * 120)

        // Subsample course at ~1.0s intervals for terrain & ~0.5s for silky-smooth road
        let roadSamples = course.samples
        buildRoadAndRails(samples: roadSamples, into: &vertices)
        buildTerrain(samples: roadSamples, into: &vertices)
        buildRoadsideProps(samples: roadSamples, into: &vertices)
        buildGates(gates: course.gates, into: &vertices)

        let riderVerts = buildRiderMesh()
        return CourseMeshData(worldVertices: vertices, riderVertices: riderVerts)
    }

    // MARK: - Road Ribbon & Rails

    private static func buildRoadAndRails(samples: [CourseSample], into out: inout [RideVertex]) {
        guard samples.count >= 2 else { return }
        let halfRoad: Float = 4.6
        let shoulderOuter: Float = 5.6
        let railInner: Float = 4.55
        let railOuter: Float = 4.90
        let railHeight: Float = 0.42

        for i in 0..<(samples.count - 1) {
            let a = samples[i]
            let b = samples[i + 1]

            let distA = Float(a.distance)
            let distB = Float(b.distance)
            let pA = Float(a.powerFraction)
            let pB = Float(b.powerFraction)
            let zoneColA = SIMD4<Float>(a.zone.rgb, 1.0)
            let zoneColB = SIMD4<Float>(b.zone.rgb, 1.0)

            // Main road deck (flat surface, uv.x in [-1, 1])
            let aL = a.position - a.right * halfRoad
            let aR = a.position + a.right * halfRoad
            let bL = b.position - b.right * halfRoad
            let bR = b.position + b.right * halfRoad

            addQuad(
                aL, aR, bR, bL,
                c0: zoneColA, c1: zoneColA, c2: zoneColB, c3: zoneColB,
                uv0: SIMD2<Float>(-1, distA), uv1: SIMD2<Float>(1, distA),
                uv2: SIMD2<Float>(1, distB), uv3: SIMD2<Float>(-1, distB),
                extra0: SIMD4<Float>(RideMaterialID.road.rawValue, 0, pA, 0),
                extra1: SIMD4<Float>(RideMaterialID.road.rawValue, 0, pB, 0),
                into: &out
            )

            // Left & right gravel/shoulder aprons sloping slightly down to terrain
            let drop = SIMD3<Float>(0, -0.35, 0)
            let aSL = a.position - a.right * shoulderOuter + drop
            let bSL = b.position - b.right * shoulderOuter + drop
            addQuad(
                aSL, aL, bL, bSL,
                c0: zoneColA, c1: zoneColA, c2: zoneColB, c3: zoneColB,
                uv0: SIMD2<Float>(-1.3, distA), uv1: SIMD2<Float>(-1.0, distA),
                uv2: SIMD2<Float>(-1.0, distB), uv3: SIMD2<Float>(-1.3, distB),
                extra0: SIMD4<Float>(RideMaterialID.road.rawValue, -0.3, pA, 0),
                extra1: SIMD4<Float>(RideMaterialID.road.rawValue, -0.3, pB, 0),
                into: &out
            )

            let aSR = a.position + a.right * shoulderOuter + drop
            let bSR = b.position + b.right * shoulderOuter + drop
            addQuad(
                aR, aSR, bSR, bR,
                c0: zoneColA, c1: zoneColA, c2: zoneColB, c3: zoneColB,
                uv0: SIMD2<Float>(1.0, distA), uv1: SIMD2<Float>(1.3, distA),
                uv2: SIMD2<Float>(1.3, distB), uv3: SIMD2<Float>(1.0, distB),
                extra0: SIMD4<Float>(RideMaterialID.road.rawValue, -0.3, pA, 0),
                extra1: SIMD4<Float>(RideMaterialID.road.rawValue, -0.3, pB, 0),
                into: &out
            )

            // Low curb / glowing energy rails along left & right edges
            for side: Float in [-1, 1] {
                let aBaseIn = a.position + a.right * (side * railInner)
                let aTopIn = aBaseIn + a.up * railHeight
                let aTopOut = a.position + a.right * (side * railOuter) + a.up * railHeight
                let bBaseIn = b.position + b.right * (side * railInner)
                let bTopIn = bBaseIn + b.up * railHeight
                let bTopOut = b.position + b.right * (side * railOuter) + b.up * railHeight

                let exA = SIMD4<Float>(RideMaterialID.gate.rawValue, 0.3, pA, 0.85)
                let exB = SIMD4<Float>(RideMaterialID.gate.rawValue, 0.3, pB, 0.85)
                if side < 0 {
                    addQuad(aTopIn, aBaseIn, bBaseIn, bTopIn, c0: zoneColA, c1: zoneColA, c2: zoneColB, c3: zoneColB, uv0: SIMD2<Float>(0, distA), uv1: SIMD2<Float>(1, distA), uv2: SIMD2<Float>(1, distB), uv3: SIMD2<Float>(0, distB), extra0: exA, extra1: exB, into: &out)
                    addQuad(aTopOut, aTopIn, bTopIn, bTopOut, c0: zoneColA, c1: zoneColA, c2: zoneColB, c3: zoneColB, uv0: SIMD2<Float>(0, distA), uv1: SIMD2<Float>(1, distA), uv2: SIMD2<Float>(1, distB), uv3: SIMD2<Float>(0, distB), extra0: exA, extra1: exB, into: &out)
                } else {
                    addQuad(aBaseIn, aTopIn, bTopIn, bBaseIn, c0: zoneColA, c1: zoneColA, c2: zoneColB, c3: zoneColB, uv0: SIMD2<Float>(0, distA), uv1: SIMD2<Float>(1, distA), uv2: SIMD2<Float>(1, distB), uv3: SIMD2<Float>(0, distB), extra0: exA, extra1: exB, into: &out)
                    addQuad(aTopIn, aTopOut, bTopOut, bTopIn, c0: zoneColA, c1: zoneColA, c2: zoneColB, c3: zoneColB, uv0: SIMD2<Float>(0, distA), uv1: SIMD2<Float>(1, distA), uv2: SIMD2<Float>(1, distB), uv3: SIMD2<Float>(0, distB), extra0: exA, extra1: exB, into: &out)
                }
            }
        }
    }

    // MARK: - Faceted Low-Poly / Synthwave Flanking Terrain

    private static func buildTerrain(samples: [CourseSample], into out: inout [RideVertex]) {
        // Step every 2 samples (~1.0s / ~10m) for crisp bold low-poly facets!
        let stride = 2
        var ringIndices: [Int] = []
        var idx = 0
        while idx < samples.count {
            ringIndices.append(idx)
            idx += stride
        }
        if ringIndices.last != samples.count - 1 {
            ringIndices.append(samples.count - 1)
        }
        guard ringIndices.count >= 2 else { return }

        // Lateral offsets from road centerline (meters)
        let offsets: [Float] = [5.5, 13.0, 26.0, 46.0, 76.0, 118.0, 172.0]

        func terrainPoint(sample: CourseSample, side: Float, bandIndex: Int) -> (pos: SIMD3<Float>, relH: Float) {
            let lat = offsets[bandIndex]
            let base = sample.position + sample.right * (side * lat)
            if bandIndex == 0 {
                // Stitch flush to road shoulder edge
                return (base + SIMD3<Float>(0, -0.35, 0), -0.35)
            }

            let wx = base.x
            let wz = base.z
            let drama = sample.mountainScale

            // Deterministic multi-octave ridge noise for bold mountains
            let n1 = fbm(x: wx * 0.016 + side * 7.3, y: wz * 0.016)
            let n2 = ridgedNoise(x: wx * 0.0085 - side * 3.1, y: wz * 0.0085)

            // Ramp mountain amplitude smoothly outward from road
            let t = Float(bandIndex) / Float(offsets.count - 1) // 0..1
            let valleyBowl = -1.6 * (1.0 - t)
            let ridgeEnvelope = pow(t, 1.48) * 68.0 * drama
            let rollingFoothills = pow(t, 0.9) * 14.0 * drama

            // Keep an asymmetric scenic corridor (sometimes valley opens slightly on one side)
            let sideMod: Float = 0.78 + 0.38 * sin(Float(sample.distance) * 0.0028 + (side > 0 ? 0.0 : 2.3))

            let relH = valleyBowl + (n2 * ridgeEnvelope + n1 * rollingFoothills) * sideMod
            return (SIMD3<Float>(base.x, sample.position.y + relH, base.z), relH)
        }

        for r in 0..<(ringIndices.count - 1) {
            let sA = samples[ringIndices[r]]
            let sB = samples[ringIndices[r + 1]]
            let distA = Float(sA.distance)
            let distB = Float(sB.distance)
            let pA = Float(sA.powerFraction)
            let pB = Float(sB.powerFraction)

            for side: Float in [-1, 1] {
                for b in 0..<(offsets.count - 1) {
                    let p00 = terrainPoint(sample: sA, side: side, bandIndex: b)
                    let p01 = terrainPoint(sample: sA, side: side, bandIndex: b + 1)
                    let p10 = terrainPoint(sample: sB, side: side, bandIndex: b)
                    let p11 = terrainPoint(sample: sB, side: side, bandIndex: b + 1)

                    let avgH = (p00.relH + p01.relH + p10.relH + p11.relH) * 0.25
                    let col = SIMD4<Float>(sA.zone.rgb, 1.0)
                    let u0 = side * offsets[b]
                    let u1 = side * offsets[b + 1]

                    let exA = SIMD4<Float>(RideMaterialID.terrain.rawValue, avgH, pA, 0)
                    let exB = SIMD4<Float>(RideMaterialID.terrain.rawValue, avgH, pB, 0)

                    if side > 0 {
                        addQuad(
                            p00.pos, p01.pos, p11.pos, p10.pos,
                            c0: col, c1: col, c2: col, c3: col,
                            uv0: SIMD2<Float>(u0, distA), uv1: SIMD2<Float>(u1, distA),
                            uv2: SIMD2<Float>(u1, distB), uv3: SIMD2<Float>(u0, distB),
                            extra0: exA, extra1: exB,
                            into: &out
                        )
                    } else {
                        addQuad(
                            p01.pos, p00.pos, p10.pos, p11.pos,
                            c0: col, c1: col, c2: col, c3: col,
                            uv0: SIMD2<Float>(u1, distA), uv1: SIMD2<Float>(u0, distA),
                            uv2: SIMD2<Float>(u0, distB), uv3: SIMD2<Float>(u1, distB),
                            extra0: exA, extra1: exB,
                            into: &out
                        )
                    }
                }
            }
        }
    }

    // MARK: - Roadside Props (Low-Poly Pines / Neon Spires + Speed Bollards)

    private static func buildRoadsideProps(samples: [CourseSample], into out: inout [RideVertex]) {
        var nextBollardDist: Double = 14.0
        var nextTreeDist: Double = 10.0
        var treeIndex = 0

        for s in samples {
            // Speed bollards along road edges every 18m (huge for velocity cues)
            if s.distance >= nextBollardDist {
                nextBollardDist += 18.0
                for side: Float in [-1, 1] {
                    let base = s.position + s.right * (side * 5.25)
                    addBollard(
                        base: base,
                        right: s.right,
                        forward: s.tangent,
                        color: SIMD4<Float>(s.zone.rgb, 1.0),
                        dist: Float(s.distance),
                        power: Float(s.powerFraction),
                        into: &out
                    )
                }
            }

            // Stylized evergreen trees / neon crystal spires flanking the road every ~16m
            if s.distance >= nextTreeDist {
                nextTreeDist += 15.0
                for side: Float in [-1, 1] {
                    let h1 = hash21(Float(treeIndex) * 1.37 + side * 4.1, Float(s.distance) * 0.03)
                    let latOffset: Float = 8.2 + h1 * 16.0
                    let scale: Float = 0.85 + hash21(Float(treeIndex) * 3.1, side * 9.7) * 0.85
                    let base = s.position + s.right * (side * latOffset) + SIMD3<Float>(0, -0.5, 0)
                    addStylizedPine(
                        base: base,
                        scale: scale,
                        zoneColor: SIMD4<Float>(s.zone.rgb, 1.0),
                        dist: Float(s.distance),
                        power: Float(s.powerFraction),
                        into: &out
                    )
                }
                treeIndex += 1
            }
        }
    }

    private static func addBollard(
        base: SIMD3<Float>,
        right: SIMD3<Float>,
        forward: SIMD3<Float>,
        color: SIMD4<Float>,
        dist: Float,
        power: Float,
        into out: inout [RideVertex]
    ) {
        let up = SIMD3<Float>(0, 1, 0)
        let w: Float = 0.14
        let h: Float = 1.15
        let top = base + up * h
        let extra = SIMD4<Float>(RideMaterialID.propBollard.rawValue, h, power, 0.9)

        let p0 = base - right * w - forward * w
        let p1 = base + right * w - forward * w
        let p2 = base + right * w + forward * w
        let p3 = base - right * w + forward * w
        let t0 = top - right * (w * 0.6) - forward * (w * 0.6)
        let t1 = top + right * (w * 0.6) - forward * (w * 0.6)
        let t2 = top + right * (w * 0.6) + forward * (w * 0.6)
        let t3 = top - right * (w * 0.6) + forward * (w * 0.6)

        addQuad(p0, p1, t1, t0, c0: color, c1: color, c2: color, c3: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), uv2: SIMD2<Float>(1, dist), uv3: SIMD2<Float>(0, dist), extra0: extra, extra1: extra, into: &out)
        addQuad(p1, p2, t2, t1, c0: color, c1: color, c2: color, c3: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), uv2: SIMD2<Float>(1, dist), uv3: SIMD2<Float>(0, dist), extra0: extra, extra1: extra, into: &out)
        addQuad(p2, p3, t3, t2, c0: color, c1: color, c2: color, c3: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), uv2: SIMD2<Float>(1, dist), uv3: SIMD2<Float>(0, dist), extra0: extra, extra1: extra, into: &out)
        addQuad(p3, p0, t0, t3, c0: color, c1: color, c2: color, c3: color, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), uv2: SIMD2<Float>(1, dist), uv3: SIMD2<Float>(0, dist), extra0: extra, extra1: extra, into: &out)
    }

    private static func addStylizedPine(
        base: SIMD3<Float>,
        scale: Float,
        zoneColor: SIMD4<Float>,
        dist: Float,
        power: Float,
        into out: inout [RideVertex]
    ) {
        let up = SIMD3<Float>(0, 1, 0)
        // Two stacked 5-sided low-poly cones anchored solidly into terrain slopes
        let tiers: [(y0: Float, y1: Float, r: Float, shade: Float)] = [
            (-1.4 * scale, 4.4 * scale, 2.25 * scale, 0.76),
            (2.8 * scale, 7.2 * scale, 1.50 * scale, 1.0)
        ]

        let sides = 5
        for tier in tiers {
            let apex = base + up * tier.y1
            let ringY = base + up * tier.y0
            let extra = SIMD4<Float>(RideMaterialID.propTree.rawValue, tier.y1, power, tier.shade)

            for s in 0..<sides {
                let a0 = Float(s) / Float(sides) * (.pi * 2)
                let a1 = Float(s + 1) / Float(sides) * (.pi * 2)
                let v0 = ringY + SIMD3<Float>(cos(a0) * tier.r, 0, sin(a0) * tier.r)
                let v1 = ringY + SIMD3<Float>(cos(a1) * tier.r, 0, sin(a1) * tier.r)
                addTriangle(
                    v0, v1, apex,
                    c0: zoneColor, c1: zoneColor, c2: zoneColor,
                    uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), uv2: SIMD2<Float>(0.5, dist),
                    extra0: extra, extra1: extra, extra2: extra,
                    into: &out
                )
            }
        }
    }

    // MARK: - Interval Gates & Summit Arches

    private static func buildGates(gates: [CourseGate], into out: inout [RideVertex]) {
        let up = SIMD3<Float>(0, 1, 0)
        for gate in gates {
            let col = SIMD4<Float>(gate.zone.rgb, 1.0)
            let halfSpan: Float = 5.4
            let archHeight: Float = gate.isSummit ? 7.6 : 6.4
            let pillarThickness: Float = 0.55
            let depth: Float = 0.75
            let dist = Float(gate.distance)
            let p = Float(gate.targetPowerFraction)
            let extra = SIMD4<Float>(RideMaterialID.gate.rawValue, archHeight, p, 1.0)

            // Left & right angled pillars
            for side: Float in [-1, 1] {
                let pBase = gate.position + gate.right * (side * halfSpan)
                let pTop = gate.position + gate.right * (side * (halfSpan - 0.65)) + up * archHeight
                addBeam(from: pBase, to: pTop, right: gate.right, forward: gate.tangent, width: pillarThickness, depth: depth, color: col, dist: dist, extra: extra, into: &out)
            }

            // Overhead gantry crossbar
            let topL = gate.position - gate.right * (halfSpan - 0.2) + up * archHeight
            let topR = gate.position + gate.right * (halfSpan - 0.2) + up * archHeight
            addBoxBeam(a: topL, b: topR, up: up, forward: gate.tangent, height: 0.95, depth: 0.85, color: col, dist: dist, extra: extra, into: &out)

            // Summit chevron crown above the crossbar
            if gate.isSummit {
                let crownL = gate.position - gate.right * 2.6 + up * (archHeight + 0.5)
                let crownR = gate.position + gate.right * 2.6 + up * (archHeight + 0.5)
                let crownPeak = gate.position + up * (archHeight + 2.4)
                addTriangle(crownL, crownR, crownPeak, c0: col, c1: col, c2: col, uv0: SIMD2<Float>(0, dist), uv1: SIMD2<Float>(1, dist), uv2: SIMD2<Float>(0.5, dist), extra0: extra, extra1: extra, extra2: extra, into: &out)
                addTriangle(crownR, crownL, crownPeak, c0: col, c1: col, c2: col, uv0: SIMD2<Float>(1, dist), uv1: SIMD2<Float>(0, dist), uv2: SIMD2<Float>(0.5, dist), extra0: extra, extra1: extra, extra2: extra, into: &out)
            }
        }
    }

    // MARK: - Stylized Aero Cyclist Avatar (Local Space: +Z backward, -Z forward, +Y up)

    private static func buildRiderMesh() -> [RideVertex] {
        var out: [RideVertex] = []
        let bodyCol = SIMD4<Float>(0.12, 0.14, 0.20, 1.0)
        let glowCol = SIMD4<Float>(1.0, 1.0, 1.0, 1.0) // tinted dynamically by zone in shader!
        let darkExtra = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.5, 1.0, 0.0)
        let glowExtra = SIMD4<Float>(RideMaterialID.rider.rawValue, 1.0, 1.0, 1.0)

        // Rear & Front aero wheels (thin sleek glowing rims)
        addWheel(center: SIMD3<Float>(0, 0.36, 0.56), radius: 0.36, thickness: 0.08, color: glowCol, extra: glowExtra, into: &out)
        addWheel(center: SIMD3<Float>(0, 0.36, -0.58), radius: 0.36, thickness: 0.08, color: glowCol, extra: glowExtra, into: &out)

        // Sleek aero frame body
        addPrism(
            min: SIMD3<Float>(-0.07, 0.38, -0.52),
            max: SIMD3<Float>(0.07, 0.78, 0.45),
            color: bodyCol,
            extra: darkExtra,
            into: &out
        )

        // Glowing rear tail power bar
        addPrism(
            min: SIMD3<Float>(-0.11, 0.76, 0.42),
            max: SIMD3<Float>(0.11, 0.88, 0.56),
            color: glowCol,
            extra: glowExtra,
            into: &out
        )

        // Cyclist torso (angled aero tuck)
        let hipL = SIMD3<Float>(-0.22, 0.92, 0.34)
        let hipR = SIMD3<Float>(0.22, 0.92, 0.34)
        let shoulderL = SIMD3<Float>(-0.24, 1.32, -0.26)
        let shoulderR = SIMD3<Float>(0.24, 1.32, -0.26)
        let backMid = SIMD3<Float>(0, 1.40, 0.02)
        let chestMid = SIMD3<Float>(0, 1.06, -0.04)

        addTriangle(hipL, hipR, backMid, c0: bodyCol, c1: bodyCol, c2: bodyCol, uv0: .zero, uv1: .zero, uv2: .zero, extra0: darkExtra, extra1: darkExtra, extra2: darkExtra, into: &out)
        addTriangle(hipR, shoulderR, backMid, c0: bodyCol, c1: bodyCol, c2: bodyCol, uv0: .zero, uv1: .zero, uv2: .zero, extra0: darkExtra, extra1: darkExtra, extra2: darkExtra, into: &out)
        addTriangle(shoulderR, shoulderL, backMid, c0: bodyCol, c1: bodyCol, c2: bodyCol, uv0: .zero, uv1: .zero, uv2: .zero, extra0: darkExtra, extra1: darkExtra, extra2: darkExtra, into: &out)
        addTriangle(shoulderL, hipL, backMid, c0: bodyCol, c1: bodyCol, c2: bodyCol, uv0: .zero, uv1: .zero, uv2: .zero, extra0: darkExtra, extra1: darkExtra, extra2: darkExtra, into: &out)

        // Glowing dorsal power spine stripe along jersey
        addPrism(
            min: SIMD3<Float>(-0.045, 1.24, -0.20),
            max: SIMD3<Float>(0.045, 1.38, 0.24),
            color: glowCol,
            extra: glowExtra,
            into: &out
        )

        // Underside chest closure
        addTriangle(hipR, hipL, chestMid, c0: bodyCol, c1: bodyCol, c2: bodyCol, uv0: .zero, uv1: .zero, uv2: .zero, extra0: darkExtra, extra1: darkExtra, extra2: darkExtra, into: &out)
        addTriangle(shoulderL, shoulderR, chestMid, c0: bodyCol, c1: bodyCol, c2: bodyCol, uv0: .zero, uv1: .zero, uv2: .zero, extra0: darkExtra, extra1: darkExtra, extra2: darkExtra, into: &out)

        // Aero helmet
        addPrism(
            min: SIMD3<Float>(-0.14, 1.34, -0.54),
            max: SIMD3<Float>(0.14, 1.56, -0.18),
            color: glowCol,
            extra: glowExtra,
            into: &out
        )

        // Handlebars
        addPrism(
            min: SIMD3<Float>(-0.32, 0.94, -0.58),
            max: SIMD3<Float>(0.32, 1.00, -0.48),
            color: bodyCol,
            extra: darkExtra,
            into: &out
        )

        return out
    }

    private static func addWheel(
        center: SIMD3<Float>,
        radius: Float,
        thickness: Float,
        color: SIMD4<Float>,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let segs = 12
        let halfT = thickness * 0.5
        for i in 0..<segs {
            let a0 = Float(i) / Float(segs) * (.pi * 2)
            let a1 = Float(i + 1) / Float(segs) * (.pi * 2)
            let p0 = SIMD3<Float>(0, sin(a0) * radius, cos(a0) * radius)
            let p1 = SIMD3<Float>(0, sin(a1) * radius, cos(a1) * radius)

            let l0 = center + p0 - SIMD3<Float>(halfT, 0, 0)
            let l1 = center + p1 - SIMD3<Float>(halfT, 0, 0)
            let r0 = center + p0 + SIMD3<Float>(halfT, 0, 0)
            let r1 = center + p1 + SIMD3<Float>(halfT, 0, 0)
            let cL = center - SIMD3<Float>(halfT, 0, 0)
            let cR = center + SIMD3<Float>(halfT, 0, 0)

            // Outer rim band
            addQuad(l0, r0, r1, l1, c0: color, c1: color, c2: color, c3: color, uv0: .zero, uv1: .zero, uv2: .zero, uv3: .zero, extra0: extra, extra1: extra, into: &out)
            // Side discs
            let darkDisc = SIMD4<Float>(0.08, 0.10, 0.15, 1.0)
            let darkEx = SIMD4<Float>(RideMaterialID.rider.rawValue, 0.2, 1.0, 0.0)
            addTriangle(cL, l1, l0, c0: darkDisc, c1: darkDisc, c2: darkDisc, uv0: .zero, uv1: .zero, uv2: .zero, extra0: darkEx, extra1: darkEx, extra2: darkEx, into: &out)
            addTriangle(cR, r0, r1, c0: darkDisc, c1: darkDisc, c2: darkDisc, uv0: .zero, uv1: .zero, uv2: .zero, extra0: darkEx, extra1: darkEx, extra2: darkEx, into: &out)
        }
    }

    // MARK: - Primitive Helpers (Flat-Shaded Triangles)

    private static func addBeam(
        from a: SIMD3<Float>,
        to b: SIMD3<Float>,
        right: SIMD3<Float>,
        forward: SIMD3<Float>,
        width: Float,
        depth: Float,
        color: SIMD4<Float>,
        dist: Float,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let hw = right * (width * 0.5)
        let hd = forward * (depth * 0.5)
        let a0 = a - hw - hd, a1 = a + hw - hd, a2 = a + hw + hd, a3 = a - hw + hd
        let b0 = b - hw - hd, b1 = b + hw - hd, b2 = b + hw + hd, b3 = b - hw + hd
        let uv = SIMD2<Float>(0, dist)
        addQuad(a0, a1, b1, b0, c0: color, c1: color, c2: color, c3: color, uv0: uv, uv1: uv, uv2: uv, uv3: uv, extra0: extra, extra1: extra, into: &out)
        addQuad(a1, a2, b2, b1, c0: color, c1: color, c2: color, c3: color, uv0: uv, uv1: uv, uv2: uv, uv3: uv, extra0: extra, extra1: extra, into: &out)
        addQuad(a2, a3, b3, b2, c0: color, c1: color, c2: color, c3: color, uv0: uv, uv1: uv, uv2: uv, uv3: uv, extra0: extra, extra1: extra, into: &out)
        addQuad(a3, a0, b0, b3, c0: color, c1: color, c2: color, c3: color, uv0: uv, uv1: uv, uv2: uv, uv3: uv, extra0: extra, extra1: extra, into: &out)
    }

    private static func addBoxBeam(
        a: SIMD3<Float>,
        b: SIMD3<Float>,
        up: SIMD3<Float>,
        forward: SIMD3<Float>,
        height: Float,
        depth: Float,
        color: SIMD4<Float>,
        dist: Float,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let hh = up * (height * 0.5)
        let hd = forward * (depth * 0.5)
        let a0 = a - hh - hd, a1 = a + hh - hd, a2 = a + hh + hd, a3 = a - hh + hd
        let b0 = b - hh - hd, b1 = b + hh - hd, b2 = b + hh + hd, b3 = b - hh + hd
        let uv = SIMD2<Float>(0, dist)
        addQuad(a0, b0, b1, a1, c0: color, c1: color, c2: color, c3: color, uv0: uv, uv1: uv, uv2: uv, uv3: uv, extra0: extra, extra1: extra, into: &out)
        addQuad(a1, b1, b2, a2, c0: color, c1: color, c2: color, c3: color, uv0: uv, uv1: uv, uv2: uv, uv3: uv, extra0: extra, extra1: extra, into: &out)
        addQuad(a2, b2, b3, a3, c0: color, c1: color, c2: color, c3: color, uv0: uv, uv1: uv, uv2: uv, uv3: uv, extra0: extra, extra1: extra, into: &out)
        addQuad(a3, b3, b0, a0, c0: color, c1: color, c2: color, c3: color, uv0: uv, uv1: uv, uv2: uv, uv3: uv, extra0: extra, extra1: extra, into: &out)
    }

    private static func addPrism(
        min lo: SIMD3<Float>,
        max hi: SIMD3<Float>,
        color: SIMD4<Float>,
        extra: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let v000 = SIMD3<Float>(lo.x, lo.y, lo.z)
        let v100 = SIMD3<Float>(hi.x, lo.y, lo.z)
        let v110 = SIMD3<Float>(hi.x, hi.y, lo.z)
        let v010 = SIMD3<Float>(lo.x, hi.y, lo.z)
        let v001 = SIMD3<Float>(lo.x, lo.y, hi.z)
        let v101 = SIMD3<Float>(hi.x, lo.y, hi.z)
        let v111 = SIMD3<Float>(hi.x, hi.y, hi.z)
        let v011 = SIMD3<Float>(lo.x, hi.y, hi.z)

        addQuad(v001, v101, v111, v011, c0: color, c1: color, c2: color, c3: color, uv0: .zero, uv1: .zero, uv2: .zero, uv3: .zero, extra0: extra, extra1: extra, into: &out)
        addQuad(v100, v000, v010, v110, c0: color, c1: color, c2: color, c3: color, uv0: .zero, uv1: .zero, uv2: .zero, uv3: .zero, extra0: extra, extra1: extra, into: &out)
        addQuad(v011, v111, v110, v010, c0: color, c1: color, c2: color, c3: color, uv0: .zero, uv1: .zero, uv2: .zero, uv3: .zero, extra0: extra, extra1: extra, into: &out)
        addQuad(v000, v100, v101, v001, c0: color, c1: color, c2: color, c3: color, uv0: .zero, uv1: .zero, uv2: .zero, uv3: .zero, extra0: extra, extra1: extra, into: &out)
        addQuad(v101, v100, v110, v111, c0: color, c1: color, c2: color, c3: color, uv0: .zero, uv1: .zero, uv2: .zero, uv3: .zero, extra0: extra, extra1: extra, into: &out)
        addQuad(v000, v001, v011, v010, c0: color, c1: color, c2: color, c3: color, uv0: .zero, uv1: .zero, uv2: .zero, uv3: .zero, extra0: extra, extra1: extra, into: &out)
    }

    private static func addQuad(
        _ v0: SIMD3<Float>, _ v1: SIMD3<Float>, _ v2: SIMD3<Float>, _ v3: SIMD3<Float>,
        c0: SIMD4<Float>, c1: SIMD4<Float>, c2: SIMD4<Float>, c3: SIMD4<Float>,
        uv0: SIMD2<Float>, uv1: SIMD2<Float>, uv2: SIMD2<Float>, uv3: SIMD2<Float>,
        extra0: SIMD4<Float>, extra1: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        addTriangle(v0, v1, v2, c0: c0, c1: c1, c2: c2, uv0: uv0, uv1: uv1, uv2: uv2, extra0: extra0, extra1: extra0, extra2: extra1, into: &out)
        addTriangle(v0, v2, v3, c0: c0, c1: c2, c2: c3, uv0: uv0, uv1: uv2, uv2: uv3, extra0: extra0, extra1: extra1, extra2: extra1, into: &out)
    }

    private static func addTriangle(
        _ v0: SIMD3<Float>, _ v1: SIMD3<Float>, _ v2: SIMD3<Float>,
        c0: SIMD4<Float>, c1: SIMD4<Float>, c2: SIMD4<Float>,
        uv0: SIMD2<Float>, uv1: SIMD2<Float>, uv2: SIMD2<Float>,
        extra0: SIMD4<Float>, extra1: SIMD4<Float>, extra2: SIMD4<Float>,
        into out: inout [RideVertex]
    ) {
        let e1 = v1 - v0
        let e2 = v2 - v0
        var n = simd_cross(e1, e2)
        let len2 = simd_length_squared(n)
        n = len2 > 1e-10 ? n / sqrt(len2) : SIMD3<Float>(0, 1, 0)
        // Ensure upward-ish terrain/road normals stay consistent
        out.append(RideVertex(position: v0, normal: n, color: c0, uv: uv0, extra: extra0))
        out.append(RideVertex(position: v1, normal: n, color: c1, uv: uv1, extra: extra1))
        out.append(RideVertex(position: v2, normal: n, color: c2, uv: uv2, extra: extra2))
    }

    // MARK: - Deterministic Procedural Noise

    private static func hash21(_ x: Float, _ y: Float) -> Float {
        let p = sin(x * 127.1 + y * 311.7) * 43758.5453
        return p - floor(p)
    }

    private static func valueNoise(_ x: Float, _ y: Float) -> Float {
        let ix = floor(x), iy = floor(y)
        let fx = x - ix, fy = y - iy
        let ux = fx * fx * (3 - 2 * fx)
        let uy = fy * fy * (3 - 2 * fy)

        let a = hash21(ix, iy)
        let b = hash21(ix + 1, iy)
        let c = hash21(ix, iy + 1)
        let d = hash21(ix + 1, iy + 1)

        return (a * (1 - ux) + b * ux) * (1 - uy) + (c * (1 - ux) + d * ux) * uy
    }

    private static func fbm(x: Float, y: Float) -> Float {
        var val: Float = 0
        var amp: Float = 0.55
        var freq: Float = 1.0
        for _ in 0..<3 {
            val += amp * valueNoise(x * freq, y * freq)
            freq *= 2.05
            amp *= 0.48
        }
        return val
    }

    private static func ridgedNoise(x: Float, y: Float) -> Float {
        var val: Float = 0
        var amp: Float = 0.65
        var freq: Float = 1.0
        for _ in 0..<3 {
            let n = 1.0 - abs(valueNoise(x * freq, y * freq) * 2.0 - 1.0)
            val += amp * n * n
            freq *= 2.1
            amp *= 0.45
        }
        return val
    }
}
