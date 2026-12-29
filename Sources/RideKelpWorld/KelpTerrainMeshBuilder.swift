import Foundation
import simd
import RideWorld

/// Indexed mesh slice for one `200 × 200 m` seabed chunk in the `16 × 16` periodic ocean grid.
package struct KelpMeshChunk: Sendable {
    package let chunkX: Int
    package let chunkZ: Int
    package let center: SIMD3<Float>
    package let boundingRadius: Float
    /// Start index of this chunk's surface grid vertices in its LOD vertex buffer.
    package let surfaceVertexStart: Int
    package let indexStart: Int
    package let indexCount: Int
    /// Maximum measured fine-vs-coarse height discrepancy along this chunk's 4 border edges (meters).
    package let maxBorderDiscrepancy: Float
    /// Downward skirt drop depth applied along all 4 chunk borders (strictly `>= maxBorderDiscrepancy + 0.85 m`).
    package let skirtDropDepth: Float

    package init(
        chunkX: Int,
        chunkZ: Int,
        center: SIMD3<Float>,
        boundingRadius: Float,
        surfaceVertexStart: Int,
        indexStart: Int,
        indexCount: Int,
        maxBorderDiscrepancy: Float,
        skirtDropDepth: Float
    ) {
        self.chunkX = chunkX
        self.chunkZ = chunkZ
        self.center = center
        self.boundingRadius = boundingRadius
        self.surfaceVertexStart = surfaceVertexStart
        self.indexStart = indexStart
        self.indexCount = indexCount
        self.maxBorderDiscrepancy = maxBorderDiscrepancy
        self.skirtDropDepth = skirtDropDepth
    }
}

/// Complete Near-LOD + Far-LOD seabed mesh build for a `KelpOceanField`.
package struct KelpTerrainBuild {
    package let field: KelpOceanField
    package let nearVertices: [RideVertex]
    package let nearIndices: [UInt32]
    package let nearChunks: [KelpMeshChunk]
    package let farVertices: [RideVertex]
    package let farIndices: [UInt32]
    package let farChunks: [KelpMeshChunk]

    package init(
        field: KelpOceanField,
        nearVertices: [RideVertex],
        nearIndices: [UInt32],
        nearChunks: [KelpMeshChunk],
        farVertices: [RideVertex],
        farIndices: [UInt32],
        farChunks: [KelpMeshChunk]
    ) {
        self.field = field
        self.nearVertices = nearVertices
        self.nearIndices = nearIndices
        self.nearChunks = nearChunks
        self.farVertices = farVertices
        self.farIndices = farIndices
        self.farChunks = farChunks
    }
}

/// Builds the `16 × 16` periodic toroidal Near-LOD (`32×32`) and Far-LOD (`8×8`) seabed geometry
/// with matching error-bounded downward skirts on BOTH Near and Far chunk borders so convex (`fine > coarse`)
/// and concave (`coarse > fine`) Near/Far LOD transitions are both strictly sealed.
package enum KelpTerrainMeshBuilder {
    private struct GridSample {
        let y: Float
        let weights: KelpBiomeWeights
        let sandMask: Float
        let rockMask: Float
        let fissureGlow: Float
    }

    package static func build(for course: Course) -> KelpTerrainBuild {
        build(for: KelpOceanField.generate(for: course))
    }

    package static func build(for field: KelpOceanField) -> KelpTerrainBuild {
        let gridCount = KelpOceanField.chunkGridCount    // 16
        let chunkSize = KelpOceanField.chunkSize         // 200 m
        let nearSub = KelpOceanField.nearLODSubdivisions // 32
        let farSub = KelpOceanField.farLODSubdivisions   // 8
        let nearVertsPerAxis = nearSub + 1               // 33
        let farVertsPerAxis = farSub + 1                 // 9
        let halfWorld = KelpOceanField.halfWorldExtent   // 1600 m

        var nearVertices: [RideVertex] = []
        var nearIndices: [UInt32] = []
        var nearChunks: [KelpMeshChunk] = []
        let nearSkirtVertsPerChunk = nearVertsPerAxis * 4
        nearVertices.reserveCapacity(gridCount * gridCount * (nearVertsPerAxis * nearVertsPerAxis + nearSkirtVertsPerChunk))
        nearIndices.reserveCapacity(gridCount * gridCount * (nearSub * nearSub * 6 + nearSub * 4 * 6))
        nearChunks.reserveCapacity(gridCount * gridCount)

        var farVertices: [RideVertex] = []
        var farIndices: [UInt32] = []
        var farChunks: [KelpMeshChunk] = []
        let farSkirtVertsPerChunk = farVertsPerAxis * 4
        farVertices.reserveCapacity(gridCount * gridCount * (farVertsPerAxis * farVertsPerAxis + farSkirtVertsPerChunk))
        farIndices.reserveCapacity(gridCount * gridCount * (farSub * farSub * 6 + farSub * 4 * 6))
        farChunks.reserveCapacity(gridCount * gridCount)

        let nearStep = chunkSize / Float(nearSub) // 6.25 m
        let farStep = chunkSize / Float(farSub)   // 25.0 m
        let ratio = nearSub / farSub              // 4

        var sampleGrid: [GridSample] = []
        sampleGrid.reserveCapacity(nearVertsPerAxis * nearVertsPerAxis)

        for cz in 0..<gridCount {
            let zOrigin = Float(cz) * chunkSize - halfWorld
            for cx in 0..<gridCount {
                let xOrigin = Float(cx) * chunkSize - halfWorld

                // 1. Sample 33×33 periodic seabed grid ONCE per vertex (no redundant central-difference calls!)
                sampleGrid.removeAll(keepingCapacity: true)
                var minY: Float = 0.0
                var maxY: Float = -200.0
                for iz in 0..<nearVertsPerAxis {
                    let wz = zOrigin + Float(iz) * nearStep
                    for ix in 0..<nearVertsPerAxis {
                        let wx = xOrigin + Float(ix) * nearStep
                        let pt = field.seabedPoint(atWorldXZ: SIMD2<Float>(wx, wz))
                        sampleGrid.append(GridSample(
                            y: pt.y,
                            weights: pt.weights,
                            sandMask: pt.sandMask,
                            rockMask: pt.rockMask,
                            fissureGlow: pt.fissureGlow
                        ))
                        minY = min(minY, pt.y)
                        maxY = max(maxY, pt.y)
                    }
                }

                // 2. Measure exact maximum fine-vs-coarse height discrepancy along all 4 border edges
                var maxBorderDiff: Float = 0.0
                for edgeIZ in [0, nearSub] {
                    for fi in 0..<farSub {
                        let ixA = fi * ratio
                        let ixB = ixA + ratio
                        let hA = sampleGrid[edgeIZ * nearVertsPerAxis + ixA].y
                        let hB = sampleGrid[edgeIZ * nearVertsPerAxis + ixB].y
                        for k in 1..<ratio {
                            let t = Float(k) / Float(ratio)
                            let coarseH = hA + (hB - hA) * t
                            let fineH = sampleGrid[edgeIZ * nearVertsPerAxis + ixA + k].y
                            maxBorderDiff = max(maxBorderDiff, abs(fineH - coarseH))
                        }
                    }
                }
                for edgeIX in [0, nearSub] {
                    for fi in 0..<farSub {
                        let izA = fi * ratio
                        let izB = izA + ratio
                        let hA = sampleGrid[izA * nearVertsPerAxis + edgeIX].y
                        let hB = sampleGrid[izB * nearVertsPerAxis + edgeIX].y
                        for k in 1..<ratio {
                            let t = Float(k) / Float(ratio)
                            let coarseH = hA + (hB - hA) * t
                            let fineH = sampleGrid[(izA + k) * nearVertsPerAxis + edgeIX].y
                            maxBorderDiff = max(maxBorderDiff, abs(fineH - coarseH))
                        }
                    }
                }
                let skirtDrop = max(1.5, maxBorderDiff + 0.85)

                func vertexNormal(ix: Int, iz: Int) -> SIMD3<Float> {
                    let x0 = xOrigin + Float(ix) * nearStep
                    let z0 = zOrigin + Float(iz) * nearStep
                    let hL: Float = (ix > 0)
                        ? sampleGrid[iz * nearVertsPerAxis + (ix - 1)].y
                        : field.seabedHeight(atWorldXZ: SIMD2<Float>(x0 - nearStep, z0))
                    let hR: Float = (ix < nearSub)
                        ? sampleGrid[iz * nearVertsPerAxis + (ix + 1)].y
                        : field.seabedHeight(atWorldXZ: SIMD2<Float>(x0 + nearStep, z0))
                    let hD: Float = (iz > 0)
                        ? sampleGrid[(iz - 1) * nearVertsPerAxis + ix].y
                        : field.seabedHeight(atWorldXZ: SIMD2<Float>(x0, z0 - nearStep))
                    let hU: Float = (iz < nearSub)
                        ? sampleGrid[(iz + 1) * nearVertsPerAxis + ix].y
                        : field.seabedHeight(atWorldXZ: SIMD2<Float>(x0, z0 + nearStep))
                    return simd_normalize(SIMD3<Float>(hL - hR, 2.0 * nearStep, hD - hU))
                }

                func makeVertex(wx: Float, wz: Float, samp: GridSample, normal: SIMD3<Float>, yOverride: Float? = nil, isSkirt: Bool = false) -> RideVertex {
                    let yPos = yOverride ?? samp.y
                    return RideVertex(
                        position: SIMD3<Float>(wx, yPos, wz),
                        normal: normal,
                        color: SIMD4<Float>(samp.weights.kelp, samp.weights.coral, samp.weights.vent, samp.weights.pelagic),
                        uv: SIMD2<Float>(samp.sandMask, samp.rockMask),
                        extra: SIMD4<Float>(
                            RideMaterialID.terrain.rawValue,
                            max(0.0, -yPos),
                            isSkirt ? 0.0 : samp.fissureGlow,
                            isSkirt ? 1.0 : 0.0
                        )
                    )
                }

                // 3. Emit Near-LOD chunk surface + error-bounded downward skirts (seals convex fine > coarse LOD ridges!)
                let nearSurfaceStart = nearVertices.count
                let nearBaseVert = UInt32(nearSurfaceStart)
                let nearIdxStart = nearIndices.count
                for iz in 0..<nearVertsPerAxis {
                    let wz = zOrigin + Float(iz) * nearStep
                    for ix in 0..<nearVertsPerAxis {
                        let wx = xOrigin + Float(ix) * nearStep
                        let samp = sampleGrid[iz * nearVertsPerAxis + ix]
                        let n = vertexNormal(ix: ix, iz: iz)
                        nearVertices.append(makeVertex(wx: wx, wz: wz, samp: samp, normal: n))
                    }
                }
                for iz in 0..<nearSub {
                    for ix in 0..<nearSub {
                        let i00 = nearBaseVert + UInt32(iz * nearVertsPerAxis + ix)
                        let i10 = i00 + 1
                        let i01 = i00 + UInt32(nearVertsPerAxis)
                        let i11 = i01 + 1
                        nearIndices.append(contentsOf: [i00, i10, i11, i00, i11, i01])
                    }
                }

                func appendNearSkirtEdge(_ edgeCoords: [(ix: Int, iz: Int)]) {
                    let skirtBase = UInt32(nearVertices.count)
                    for (ix, iz) in edgeCoords {
                        let wx = xOrigin + Float(ix) * nearStep
                        let wz = zOrigin + Float(iz) * nearStep
                        let samp = sampleGrid[iz * nearVertsPerAxis + ix]
                        let n = vertexNormal(ix: ix, iz: iz)
                        nearVertices.append(makeVertex(
                            wx: wx,
                            wz: wz,
                            samp: samp,
                            normal: n,
                            yOverride: samp.y - skirtDrop,
                            isSkirt: true
                        ))
                    }
                    for k in 0..<(edgeCoords.count - 1) {
                        let (ix0, iz0) = edgeCoords[k]
                        let (ix1, iz1) = edgeCoords[k + 1]
                        let top0 = nearBaseVert + UInt32(iz0 * nearVertsPerAxis + ix0)
                        let top1 = nearBaseVert + UInt32(iz1 * nearVertsPerAxis + ix1)
                        let bot0 = skirtBase + UInt32(k)
                        let bot1 = skirtBase + UInt32(k + 1)
                        nearIndices.append(contentsOf: [top0, top1, bot1, top0, bot1, bot0])
                    }
                }

                appendNearSkirtEdge((0..<nearVertsPerAxis).map { ($0, 0) })
                appendNearSkirtEdge((0..<nearVertsPerAxis).map { (nearSub, $0) })
                appendNearSkirtEdge((0..<nearVertsPerAxis).reversed().map { ($0, nearSub) })
                appendNearSkirtEdge((0..<nearVertsPerAxis).reversed().map { (0, $0) })

                let midY = 0.5 * ((minY - skirtDrop) + maxY)
                let halfH = 0.5 * (maxY - (minY - skirtDrop)) + 1.0
                let center = SIMD3<Float>(xOrigin + chunkSize * 0.5, midY, zOrigin + chunkSize * 0.5)
                let radius = hypot(chunkSize * 0.7072, halfH)
                nearChunks.append(KelpMeshChunk(
                    chunkX: cx,
                    chunkZ: cz,
                    center: center,
                    boundingRadius: radius,
                    surfaceVertexStart: nearSurfaceStart,
                    indexStart: nearIdxStart,
                    indexCount: nearIndices.count - nearIdxStart,
                    maxBorderDiscrepancy: maxBorderDiff,
                    skirtDropDepth: skirtDrop
                ))

                // 4. Emit Far-LOD chunk surface + error-bounded downward skirts (seals concave coarse > fine LOD valleys!)
                let farSurfaceStart = farVertices.count
                let farBaseVert = UInt32(farSurfaceStart)
                let farIdxStart = farIndices.count
                for fz in 0..<farVertsPerAxis {
                    let iz = fz * ratio
                    let wz = zOrigin + Float(fz) * farStep
                    for fx in 0..<farVertsPerAxis {
                        let ix = fx * ratio
                        let wx = xOrigin + Float(fx) * farStep
                        let samp = sampleGrid[iz * nearVertsPerAxis + ix]
                        let n = vertexNormal(ix: ix, iz: iz)
                        farVertices.append(makeVertex(wx: wx, wz: wz, samp: samp, normal: n))
                    }
                }
                for fz in 0..<farSub {
                    for fx in 0..<farSub {
                        let i00 = farBaseVert + UInt32(fz * farVertsPerAxis + fx)
                        let i10 = i00 + 1
                        let i01 = i00 + UInt32(farVertsPerAxis)
                        let i11 = i01 + 1
                        farIndices.append(contentsOf: [i00, i10, i11, i00, i11, i01])
                    }
                }

                func appendFarSkirtEdge(_ indicesOnSurface: [(fx: Int, fz: Int)]) {
                    let skirtBase = UInt32(farVertices.count)
                    for (fx, fz) in indicesOnSurface {
                        let iz = fz * ratio
                        let ix = fx * ratio
                        let wx = xOrigin + Float(fx) * farStep
                        let wz = zOrigin + Float(fz) * farStep
                        let samp = sampleGrid[iz * nearVertsPerAxis + ix]
                        let n = vertexNormal(ix: ix, iz: iz)
                        farVertices.append(makeVertex(
                            wx: wx,
                            wz: wz,
                            samp: samp,
                            normal: n,
                            yOverride: samp.y - skirtDrop,
                            isSkirt: true
                        ))
                    }
                    for k in 0..<(indicesOnSurface.count - 1) {
                        let (fx0, fz0) = indicesOnSurface[k]
                        let (fx1, fz1) = indicesOnSurface[k + 1]
                        let top0 = farBaseVert + UInt32(fz0 * farVertsPerAxis + fx0)
                        let top1 = farBaseVert + UInt32(fz1 * farVertsPerAxis + fx1)
                        let bot0 = skirtBase + UInt32(k)
                        let bot1 = skirtBase + UInt32(k + 1)
                        farIndices.append(contentsOf: [top0, top1, bot1, top0, bot1, bot0])
                    }
                }

                appendFarSkirtEdge((0..<farVertsPerAxis).map { ($0, 0) })
                appendFarSkirtEdge((0..<farVertsPerAxis).map { (farSub, $0) })
                appendFarSkirtEdge((0..<farVertsPerAxis).reversed().map { ($0, farSub) })
                appendFarSkirtEdge((0..<farVertsPerAxis).reversed().map { (0, $0) })

                farChunks.append(KelpMeshChunk(
                    chunkX: cx,
                    chunkZ: cz,
                    center: center,
                    boundingRadius: radius,
                    surfaceVertexStart: farSurfaceStart,
                    indexStart: farIdxStart,
                    indexCount: farIndices.count - farIdxStart,
                    maxBorderDiscrepancy: maxBorderDiff,
                    skirtDropDepth: skirtDrop
                ))
            }
        }

        return KelpTerrainBuild(
            field: field,
            nearVertices: nearVertices,
            nearIndices: nearIndices,
            nearChunks: nearChunks,
            farVertices: farVertices,
            farIndices: farIndices,
            farChunks: farChunks
        )
    }
}
