import Foundation
import simd

/// High-resolution indexed terrain strip mesh supporting O(log N) distance-windowed drawing
/// so multi-hour workouts render dense near-field & distant-peak geometry at constant frame cost.
public struct IndexedTerrainMesh {
    public let vertices: [RideVertex]
    public let indices: [UInt32]
    /// Course distance (meters) of each longitudinal ring `0 ..< ringCount` (monotonically increasing).
    public let ringDistances: [Float]
    /// Number of index entries per longitudinal ring strip across both left & right terrain flanks.
    public let indicesPerRingStrip: Int
    public let bandCount: Int

    public var ringCount: Int { ringDistances.count }
    public var triangleCount: Int { indices.count / 3 }

    public init(
        vertices: [RideVertex],
        indices: [UInt32],
        ringDistances: [Float],
        indicesPerRingStrip: Int,
        bandCount: Int
    ) {
        self.vertices = vertices
        self.indices = indices
        self.ringDistances = ringDistances
        self.indicesPerRingStrip = indicesPerRingStrip
        self.bandCount = bandCount
    }

    public static let empty = IndexedTerrainMesh(
        vertices: [],
        indices: [],
        ringDistances: [],
        indicesPerRingStrip: 0,
        bandCount: 0
    )

    /// Returns the half-open range of longitudinal ring strips `[startStrip ..< endStrip]`
    /// overlapping `[minDist, maxDist]`, suitable for `drawIndexedPrimitives`.
    public func stripRange(minDist: Float, maxDist: Float) -> Range<Int> {
        Self.stripRange(ringDistances: ringDistances, minDist: minDist, maxDist: maxDist)
    }

    /// Samples exact rendered terrain triangle height and face slope at `worldXZ` via 2D barycentric interpolation
    /// over the local ring strips around `nearCourseDist`.
    public func sampleSurface(
        at worldXZ: SIMD2<Float>,
        nearCourseDist: Float,
        searchMargin: Float = 44.0
    ) -> (y: Float, slope: Float)? {
        guard !vertices.isEmpty, !indices.isEmpty, indicesPerRingStrip >= 3 else { return nil }
        let strips = stripRange(minDist: nearCourseDist - searchMargin, maxDist: nearCourseDist + searchMargin)
        guard !strips.isEmpty else { return nil }
        let idxStart = strips.lowerBound * indicesPerRingStrip
        let idxEnd = min(indices.count, strips.upperBound * indicesPerRingStrip)
        guard idxStart + 2 < idxEnd else { return nil }

        let px = worldXZ.x
        let pz = worldXZ.y
        var bestY: Float = -Float.greatestFiniteMagnitude
        var bestSlope: Float = 0.0
        var found = false

        var k = idxStart
        while k + 2 < idxEnd {
            let p0 = vertices[Int(indices[k])].position
            let p1 = vertices[Int(indices[k + 1])].position
            let p2 = vertices[Int(indices[k + 2])].position
            k += 3

            let minX = min(p0.x, min(p1.x, p2.x))
            let maxX = max(p0.x, max(p1.x, p2.x))
            if px < minX - 1e-4 || px > maxX + 1e-4 { continue }
            let minZ = min(p0.z, min(p1.z, p2.z))
            let maxZ = max(p0.z, max(p1.z, p2.z))
            if pz < minZ - 1e-4 || pz > maxZ + 1e-4 { continue }

            let v0x = p1.x - p0.x, v0z = p1.z - p0.z
            let v1x = p2.x - p0.x, v1z = p2.z - p0.z
            let det = v0x * v1z - v1x * v0z
            if abs(det) < 1e-6 { continue }
            let invDet = 1.0 / det
            let dx = px - p0.x, dz = pz - p0.z
            let v = (dx * v1z - v1x * dz) * invDet
            if v < -1e-4 || v > 1.0001 { continue }
            let w = (v0x * dz - dx * v0z) * invDet
            if w < -1e-4 || v + w > 1.0001 { continue }
            let u = 1.0 - v - w
            if u < -1e-4 { continue }

            let y = u * p0.y + v * p1.y + w * p2.y
            if !found || y > bestY {
                let n = simd_cross(p1 - p0, p2 - p0)
                let slope = hypot(n.x, n.z) / max(1e-4, abs(n.y))
                bestY = y
                bestSlope = slope
                found = true
            }
        }
        return found ? (bestY, bestSlope) : nil
    }

    /// Pure binary-search window query over monotonically increasing `ringDistances`.
    public static func stripRange(ringDistances: [Float], minDist: Float, maxDist: Float) -> Range<Int> {
        guard ringDistances.count >= 2, maxDist >= minDist else { return 0..<0 }
        let stripCount = ringDistances.count - 1
        if maxDist < ringDistances[0] || minDist > ringDistances[stripCount] {
            return 0..<0
        }

        // First ring >= minDist, then back up 1 ring so the boundary strip containing minDist is covered
        var lo = 0
        var hi = ringDistances.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if ringDistances[mid] < minDist {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let startStrip = max(0, min(stripCount - 1, lo - 1))

        // First ring > maxDist covers the boundary strip containing maxDist
        lo = startStrip
        hi = ringDistances.count
        while lo < hi {
            let mid = (lo + hi) >> 1
            if ringDistances[mid] <= maxDist {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        let endStrip = max(startStrip, min(stripCount, lo))
        return startStrip..<endStrip
    }

    /// Evaluates a paired left/right terrain vertex grid in parallel per-core chunks, computes
    /// smooth central-difference normals, and emits ring-interleaved indices with alternating quad diagonals.
    public static func build(
        ringSamples: [CourseSample],
        offsets: [Float],
        evaluatePoint: @escaping (CourseSample, Float, Float) -> (position: SIMD3<Float>, relH: Float, hydro: SIMD4<Float>)
    ) -> IndexedTerrainMesh {
        let ringCount = ringSamples.count
        let bandCount = offsets.count
        guard ringCount >= 2, bandCount >= 2 else { return .empty }

        let sideVertCount = ringCount * bandCount
        let totalVertCount = sideVertCount * 2
        let terrainMat = RideMaterialID.terrain.rawValue

        let zeroVert = RideVertex(position: .zero, normal: SIMD3<Float>(0, 1, 0), color: .zero, uv: .zero, extra: .zero)
        var vertices = [RideVertex](repeating: zeroVert, count: totalVertCount)

        let workerCount = max(1, min(ringCount, ProcessInfo.processInfo.activeProcessorCount))
        let chunkSize = (ringCount + workerCount - 1) / workerCount

        vertices.withUnsafeMutableBufferPointer { vBuf in
            guard let vBase = vBuf.baseAddress else { return }

            // Pass 1: Evaluate vertex positions & hydrology channels across disjoint ring slices
            DispatchQueue.concurrentPerform(iterations: workerCount) { w in
                let rStart = w * chunkSize
                let rEnd = min(ringCount, rStart + chunkSize)
                guard rStart < rEnd else { return }
                for r in rStart..<rEnd {
                    let s = ringSamples[r]
                    let dist = Float(s.distance)
                    let power = Float(s.powerFraction)
                    for sideIdx in 0..<2 {
                        let side: Float = sideIdx == 0 ? -1.0 : 1.0
                        let rowOffset = sideIdx * sideVertCount + r * bandCount
                        for b in 0..<bandCount {
                            let lat = offsets[b]
                            let pt = evaluatePoint(s, side, lat)
                            vBase[rowOffset + b] = RideVertex(
                                position: pt.position,
                                normal: SIMD3<Float>(0, 1, 0),
                                color: pt.hydro,
                                uv: SIMD2<Float>(side * lat, dist),
                                extra: SIMD4<Float>(terrainMat, pt.relH, power, 0)
                            )
                        }
                    }
                }
            }

            // Pass 2: Smooth central-difference vertex normals over the high-resolution grid
            DispatchQueue.concurrentPerform(iterations: workerCount) { w in
                let rStart = w * chunkSize
                let rEnd = min(ringCount, rStart + chunkSize)
                guard rStart < rEnd else { return }
                for r in rStart..<rEnd {
                    let rPrev = max(0, r - 1)
                    let rNext = min(ringCount - 1, r + 1)
                    for sideIdx in 0..<2 {
                        let side: Float = sideIdx == 0 ? -1.0 : 1.0
                        let baseOff = sideIdx * sideVertCount
                        for b in 0..<bandCount {
                            let bPrev = max(0, b - 1)
                            let bNext = min(bandCount - 1, b + 1)

                            let pFwd = vBase[baseOff + rNext * bandCount + b].position - vBase[baseOff + rPrev * bandCount + b].position
                            let pLat = vBase[baseOff + r * bandCount + bNext].position - vBase[baseOff + r * bandCount + bPrev].position
                            var n = side > 0 ? simd_cross(pLat, pFwd) : simd_cross(pFwd, pLat)
                            let len2 = simd_length_squared(n)
                            if len2 > 1e-10 {
                                n /= sqrt(len2)
                                if n.y < 0 { n = -n }
                            } else {
                                n = SIMD3<Float>(0, 1, 0)
                            }
                            vBase[baseOff + r * bandCount + b].normal = n
                        }
                    }
                }
            }
        }

        // Ring-interleaved indexed triangles with alternating quad diagonals (zero diagonal striping bias)
        let indicesPerRingStrip = 2 * (bandCount - 1) * 6
        var indices = [UInt32]()
        indices.reserveCapacity((ringCount - 1) * indicesPerRingStrip)

        for r in 0..<(ringCount - 1) {
            for sideIdx in 0..<2 {
                let side: Float = sideIdx == 0 ? -1.0 : 1.0
                let baseOff = sideIdx * sideVertCount
                let row0 = baseOff + r * bandCount
                let row1 = baseOff + (r + 1) * bandCount

                for b in 0..<(bandCount - 1) {
                    let idx00 = row0 + b
                    let idx01 = row0 + b + 1
                    let idx10 = row1 + b
                    let idx11 = row1 + b + 1
                    let i00 = UInt32(idx00)
                    let i01 = UInt32(idx01)
                    let i10 = UInt32(idx10)
                    let i11 = UInt32(idx11)

                    // On open terrain, alternate quad diagonals to avoid directional striping.
                    // Across wet stream channels (both endpoints of the lower diagonal have wetness > 0.55),
                    // choose the lower diagonal so a bank-to-bank edge never bridges across an oblique creek
                    // or confluence mouth (leaving drier shrub/grass banks untouched).
                    var flipDiag = ((r + b) & 1) == 1
                    let v00 = vertices[idx00], v01 = vertices[idx01], v10 = vertices[idx10], v11 = vertices[idx11]
                    let diag00_11 = v00.position.y + v11.position.y
                    let diag01_10 = v01.position.y + v10.position.y
                    if abs(diag00_11 - diag01_10) > 0.12 {
                        let prefer00_11 = diag00_11 < diag01_10
                        let lowerMinWet = prefer00_11 ? min(v00.color.x, v11.color.x) : min(v01.color.x, v10.color.x)
                        if lowerMinWet > 0.55 {
                            flipDiag = side > 0 ? !prefer00_11 : prefer00_11
                        }
                    }

                    if side > 0 {
                        if !flipDiag {
                            indices.append(i00); indices.append(i01); indices.append(i11)
                            indices.append(i00); indices.append(i11); indices.append(i10)
                        } else {
                            indices.append(i00); indices.append(i01); indices.append(i10)
                            indices.append(i01); indices.append(i11); indices.append(i10)
                        }
                    } else {
                        if !flipDiag {
                            indices.append(i01); indices.append(i00); indices.append(i10)
                            indices.append(i01); indices.append(i10); indices.append(i11)
                        } else {
                            indices.append(i01); indices.append(i00); indices.append(i11)
                            indices.append(i00); indices.append(i10); indices.append(i11)
                        }
                    }
                }
            }
        }

        let ringDistances = ringSamples.map { Float($0.distance) }
        return IndexedTerrainMesh(
            vertices: vertices,
            indices: indices,
            ringDistances: ringDistances,
            indicesPerRingStrip: indicesPerRingStrip,
            bandCount: bandCount
        )
    }
}

/// Geomorphological small- and medium-scale slope detail returned by `TerrainDetailNoise`.
public struct TerrainSlopeDetail {
    public let heightOffset: Float
    public let ridgeBoost: Float
    public let couloirBoost: Float
    public let screeBoost: Float
}

/// Fast, C2-continuous, rotation-mixed 2D gradient noise & multi-scale alpine geomorphology helpers.
/// Uses integer bit-mixing (no `sin` calls, no large-coordinate precision decay) and per-octave
/// 2D rotation matrices to eliminate axis-aligned grid artifacts on bare mountain slopes and near-field turf.
public enum TerrainDetailNoise {

    @inline(__always)
    private static func hashInt(_ ix: Int32, _ iy: Int32) -> UInt32 {
        var h = UInt32(bitPattern: ix) &* 374761393
        h = (h ^ (UInt32(bitPattern: iy) &* 668265263)) &* 1274126177
        h ^= h >> 13
        h = h &* 1103515245
        return h ^ (h >> 16)
    }

    @inline(__always)
    private static func gradDot(_ h: UInt32, _ dx: Float, _ dy: Float) -> Float {
        // 8 isotropic unit gradients (4 cardinal + 4 diagonal)
        switch h & 7 {
        case 0: return  dx
        case 1: return -dx
        case 2: return  dy
        case 3: return -dy
        case 4: return ( dx + dy) * 0.70710678
        case 5: return (-dx + dy) * 0.70710678
        case 6: return ( dx - dy) * 0.70710678
        default: return (-dx - dy) * 0.70710678
        }
    }

    /// C2-continuous 2D gradient noise in approximately [-1, 1].
    /// Safely guards non-finite or extreme coordinates so `Int32` conversion never traps.
    @inline(__always)
    public static func gradNoise(_ x: Float, _ y: Float) -> Float {
        guard x.isFinite && y.isFinite else { return 0.0 }
        let cx = max(-1e7, min(1e7, x))
        let cy = max(-1e7, min(1e7, y))
        let fx0 = floor(cx)
        let fy0 = floor(cy)
        let ix = Int32(fx0)
        let iy = Int32(fy0)
        let dx = cx - fx0
        let dy = cy - fy0

        // Quintic Hermite fade: zero 1st & 2nd derivatives at cell boundaries
        let ux = dx * dx * dx * (dx * (dx * 6.0 - 15.0) + 10.0)
        let uy = dy * dy * dy * (dy * (dy * 6.0 - 15.0) + 10.0)

        let n00 = gradDot(hashInt(ix, iy), dx, dy)
        let n10 = gradDot(hashInt(ix &+ 1, iy), dx - 1.0, dy)
        let n01 = gradDot(hashInt(ix, iy &+ 1), dx, dy - 1.0)
        let n11 = gradDot(hashInt(ix &+ 1, iy &+ 1), dx - 1.0, dy - 1.0)

        let nx0 = n00 + (n10 - n00) * ux
        let nx1 = n01 + (n11 - n01) * ux
        return (nx0 + (nx1 - nx0) * uy) * 1.35
    }

    /// Rotated-octave FBM in approximately [-1, 1].
    @inline(__always)
    public static func rotatedFbm(
        x: Float,
        y: Float,
        octaves: Int = 3,
        lacunarity: Float = 2.04,
        gain: Float = 0.50
    ) -> Float {
        var px = x
        var py = y
        var amp: Float = 1.0
        var sum: Float = 0.0
        var norm: Float = 0.0

        for _ in 0..<octaves {
            sum += gradNoise(px, py) * amp
            norm += amp
            // 36.87-degree orthonormal rotation breaks all axis alignment
            let rx = 0.80 * px - 0.60 * py
            let ry = 0.60 * px + 0.80 * py
            px = rx * lacunarity + 19.31
            py = ry * lacunarity - 11.73
            amp *= gain
        }
        return norm > 1e-5 ? (sum / norm) : 0.0
    }

    /// Weighted Swiss/Musgrave ridged multifractal in [0, 1].
    /// Higher-frequency crags concentrate naturally on ridge crests while concave troughs stay cleaner.
    @inline(__always)
    public static func swissRidged(
        x: Float,
        y: Float,
        octaves: Int = 4,
        lacunarity: Float = 2.08,
        gain: Float = 0.50
    ) -> Float {
        var px = x
        var py = y
        var amp: Float = 1.0
        var weight: Float = 1.0
        var sum: Float = 0.0
        var norm: Float = 0.0

        for _ in 0..<octaves {
            var n = 1.0 - abs(gradNoise(px, py))
            n = max(0.0, n)
            n = n * n * weight
            weight = max(0.24, min(1.0, n * 1.85))
            sum += n * amp
            norm += amp

            let rx = 0.80 * px - 0.60 * py
            let ry = 0.60 * px + 0.80 * py
            px = rx * lacunarity - 13.47
            py = ry * lacunarity + 23.19
            amp *= gain
        }
        return norm > 1e-5 ? (sum / norm) : 0.0
    }

    /// Evaluates rich multi-scale small- and medium-level ground slope detail for both near-field
    /// meadows/embankments and bare distant alpine peaks (arêtes, erosion couloirs, crags, strata ledges).
    /// Each near/mid-field geometric octave is smoothly Nyquist-attenuated against `longitudinalSpacing`
    /// so instanced trees, plants, and wildlife placed via `evaluate()` remain flush with the interpolated
    /// mesh surface even on multi-hour rides where ring spacing widens, while finer micro-relief is handled
    /// in the fragment shader normal.
    public static func evaluateSlopeDetail(
        worldXZ p: SIMD2<Float>,
        baseRelH: Float,
        absLat: Float,
        drama: Float,
        dryChannelMask: Float,
        roadBlendMask: Float,
        longitudinalSpacing: Float = 2.8,
        alpineStrength: Float = 1.0
    ) -> TerrainSlopeDetail {
        let safetyMask = roadBlendMask * dryChannelMask
        if safetyMask <= 0.001 {
            return TerrainSlopeDetail(heightOffset: 0, ridgeBoost: 0, couloirBoost: 0, screeBoost: 0)
        }

        // Nyquist band-limiting masks based on longitudinal ring spacing (fade smoothly once spacing > ~0.32..0.48 * wavelength)
        let spacing = max(1.0, longitudinalSpacing)
        let hummockNyquist = 1.0 - smoothstep(0.32, 0.48, spacing / 9.5)
        let rollOct2Nyquist = 1.0 - smoothstep(0.32, 0.48, spacing / 11.1)
        let rollOct1Nyquist = 1.0 - smoothstep(0.32, 0.48, spacing / 22.7)
        let outcropNyquist = 1.0 - smoothstep(0.32, 0.48, spacing / 15.6)

        // Domain warp for organic geological folding (medium scale ~42m, reused across outcrops, arêtes & chutes)
        let warpX = gradNoise(p.x * 0.022 + 5.7, p.y * 0.022 - 3.1) * 8.5
                  + gradNoise(p.x * 0.045 - 2.1, p.y * 0.045 + 7.4) * 3.5 * rollOct1Nyquist
        let warpZ = gradNoise(p.x * 0.022 - 8.3, p.y * 0.022 + 6.4) * 8.5
                  + gradNoise(p.x * 0.045 + 4.9, p.y * 0.045 - 3.8) * 3.5 * rollOct1Nyquist
        let wp = SIMD2<Float>(p.x + warpX, p.y + warpZ)

        // 1. NEAR-FIELD & MID-FIELD MEADOW / FOOTHILL UNDULATIONS (lat 6m..75m)
        // Nyquist-limited wavelengths (~22.7m & ~11.1m swells + ~9.5m grassy hummocks) so foliage/wildlife seat flush!
        let meadowBand = 1.0 - smoothstep(42.0, 125.0, absLat) * 0.55
        var mediumRoll: Float = 0.0
        if rollOct1Nyquist > 0.001 {
            let rx0 = p.x * 0.044 + 1.9
            let ry0 = p.y * 0.044 - 4.2
            let o1 = gradNoise(rx0, ry0) * rollOct1Nyquist
            var o2: Float = 0.0
            if rollOct2Nyquist > 0.001 {
                let rx1 = (0.80 * rx0 - 0.60 * ry0) * 2.04 + 19.31
                let ry1 = (0.60 * rx0 + 0.80 * ry0) * 2.04 - 11.73
                o2 = gradNoise(rx1, ry1) * 0.50 * rollOct2Nyquist
            }
            mediumRoll = (o1 + o2) / 1.50
        }
        let smallHummock: Float = hummockNyquist > 0.001
            ? gradNoise(p.x * 0.105 - 7.1, p.y * 0.105 + 2.8) * hummockNyquist
            : 0.0

        let nearSwellAmp: Float = (1.50 + 0.78 * smoothstep(10.0, 38.0, absLat)) * meadowBand
        let nearHummockAmp: Float = (0.48 + 0.28 * smoothstep(8.0, 32.0, absLat)) * meadowBand

        var deltaY = mediumRoll * nearSwellAmp + smallHummock * nearHummockAmp

        // 2. MID-SLOPE ROCKY OUTCROPS & HILLSIDE BENCHING (visible on grass-to-rock transition hills!)
        let midSlopeMask = smoothstep(5.0, 22.0, baseRelH) * smoothstep(14.0, 44.0, absLat) * outcropNyquist
        var ridgeBoost: Float = 0.0
        var couloirBoost: Float = 0.0
        var screeBoost: Float = 0.0

        if midSlopeMask > 0.002 {
            let outcropRidge = swissRidged(x: wp.x * 0.064 + 11.2, y: wp.y * 0.064 - 6.7, octaves: 2)
            deltaY += (outcropRidge - 0.42) * 3.10 * midSlopeMask * drama
            ridgeBoost = smoothstep(0.56, 0.86, outcropRidge) * midSlopeMask * 0.62
        }

        // 3. DISTANT PEAKS & BARE UPPER SLOPES: ARÊTES, EROSION COULOIRS, CRAGS & STRATA LEDGES!
        let distPeakLat = smoothstep(26.0, 92.0, absLat)
        let elevPeakMask = smoothstep(8.5, 26.0, baseRelH)
        let highPeakBoost = smoothstep(22.0, 62.0, baseRelH)
        let peakMask = max(distPeakLat * smoothstep(4.0, 18.0, baseRelH), elevPeakMask * smoothstep(18.0, 58.0, absLat))
            * alpineStrength

        if peakMask > 0.002 {
            // 3A. Secondary alpine spurs & jagged arête buttresses (~36m -> 17m -> 8.5m)
            let secondaryArete = swissRidged(x: wp.x * 0.028 - 4.3, y: wp.y * 0.028 + 8.1, octaves: 3)
            let areteAmp = (4.8 + 6.8 * highPeakBoost) * drama
            let areteDisp = (secondaryArete - 0.44) * areteAmp

            // 3B. Anisotropic downslope erosion chutes (couloirs) & intervening granite ribs
            let chuteCoordX = p.x * 0.025 + warpX * 0.026
            let chuteCoordZ = p.y * 0.056 + warpZ * 0.056
            let chuteRidge = swissRidged(x: chuteCoordX, y: chuteCoordZ, octaves: 3, lacunarity: 2.12, gain: 0.48)
            let ribSignal = smoothstep(0.46, 0.88, chuteRidge)
            let chuteConcavity = smoothstep(0.42, 0.08, chuteRidge)
            let chuteDisp = (ribSignal * 2.8 - chuteConcavity * 3.8) * (0.65 + 0.65 * highPeakBoost) * drama

            // 3C. Fine alpine crags & rock serrations (~13m -> 6.5m) clustered along ridges & bare upper faces
            let fineCrag = swissRidged(x: wp.x * 0.076 + 14.7, y: wp.y * 0.076 - 19.3, octaves: 2)
            let cragWeight = 0.45 + 0.55 * max(secondaryArete, ribSignal)
            let cragDisp = (fineCrag - 0.44) * (2.6 + 2.2 * highPeakBoost) * cragWeight * drama

            // 3D. Tilted geological rock strata ledges
            let strataPhase = baseRelH * 0.36 + (p.x * 0.014 - p.y * 0.011) + warpX * 0.22
            let sWave = sin(strataPhase)
            let strataStep = (sWave + 0.35 * sin(strataPhase * 2.0)) * 0.85 * smoothstep(14.0, 38.0, baseRelH)

            deltaY += (areteDisp + chuteDisp + cragDisp + strataStep) * peakMask

            ridgeBoost = max(ridgeBoost, clamp((smoothstep(0.45, 0.86, secondaryArete) * 0.65 + ribSignal * 0.55 + smoothstep(0.55, 0.90, fineCrag) * 0.35) * peakMask, 0.0, 1.0))
            couloirBoost = clamp(chuteConcavity * peakMask * (0.72 + 0.28 * highPeakBoost), 0.0, 1.0)
            screeBoost = clamp(chuteConcavity * smoothstep(10.0, 28.0, baseRelH) * (1.0 - highPeakBoost * 0.35) * peakMask * 0.75, 0.0, 1.0)
        }

        return TerrainSlopeDetail(
            heightOffset: deltaY * safetyMask,
            ridgeBoost: ridgeBoost * safetyMask,
            couloirBoost: couloirBoost * safetyMask,
            screeBoost: screeBoost * safetyMask
        )
    }

    @inline(__always)
    private static func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
        let t = max(0.0, min(1.0, (x - edge0) / max(1e-5, edge1 - edge0)))
        return t * t * (3.0 - 2.0 * t)
    }

    @inline(__always)
    private static func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
        max(lo, min(hi, x))
    }
}
