import Foundation
import simd

/// A bounded strip grid across the catchment. Each source reserves seven columns
/// around its channel, collapsing onto its parent below a fork. Thus distant
/// tributaries get real connected terrain without a uniform 48 km dense grid.
enum RiverValleyTerrainLayout {
    static func bankSamples(samples: [CourseSample], terrain: RiverValleyTerrain) -> [[SIMD2<Float>]] {
        var result: [[SIMD2<Float>]] = []
        for branch in terrain.branches {
            var row: [SIMD2<Float>] = []
            row.reserveCapacity(samples.count)
            for sample in samples {
                let u = -sample.position.z
                if u >= branch.nodes.last!.u && u <= branch.nodes.first!.u,
                   let point = channel(at: u, branch: branch) { row.append(SIMD2<Float>(point.x, point.width)) }
                else { row.append(SIMD2<Float>(.nan, 0)) }
            }
            result.append(row)
        }
        return result
    }

    static func leftRows(samples: [CourseSample], terrain: RiverValleyTerrain) -> [Double: [SIMD2<Float>]] {
        let byID = Dictionary(uniqueKeysWithValues: terrain.branches.map { ($0.id, $0) })
        let specs = RiverValleyWatershed.specs(continuationEnd: RiverValleyWatershed.rangeDistance)
        let parents = Dictionary(uniqueKeysWithValues: specs.compactMap { spec -> (Int, Int)? in
            guard let parent = spec.parentID else { return nil }
            return (spec.id, parent)
        })
        let leaves: [Int] = [7, 8, 4, 9, 10, 6]
        var rows: [Double: [SIMD2<Float>]] = [:]
        rows.reserveCapacity(samples.count)
        for sample in samples {
            let u = -sample.position.z
            let axis = RiverValleyTerrain.valleyCenterX(at: u)
            let shoulder = sample.position - sample.right * RiverValleyTerrain.terrainLateralOffsets[3]
            let anchor = min(shoulder.x - 1.5, axis + 21.5)
            var columns: [Float] = []
            columns.reserveCapacity(90)
            // The local meadow and wooded hills retain useful resolution for flora
            // and land wildlife, in addition to the exact channel cross-sections.
            for i in 0..<33 {
                let offset: Float = i <= 22 ? Float(i) * 8 : 176 + pow(Float(i - 22) / 10, 1.4) * 1_324
                columns.append(anchor - offset)
            }
            var channelXs: [Float] = []
            for leaf in leaves {
                var id = leaf
                while let branch = byID[id], let mouth = branch.nodes.last, u < mouth.u, let parent = parents[id] {
                    id = parent
                }
                guard let branch = byID[id], let node = channel(at: u, branch: branch) else { continue }
                channelXs.append(node.x)
                let w = node.width
                let offsets: [Float] = [-w - 6, -w - 2.4, -w * 0.78, 0, w * 0.78, w + 2.4, w + 6]
                for offset in offsets { columns.append(min(anchor, node.x + offset)) }
            }
            channelXs.sort(by: >)
            for pair in zip(channelXs, channelXs.dropFirst()) {
                for fraction: Float in [0.25, 0.5, 0.75] {
                    columns.append(min(anchor, pair.0 + (pair.1 - pair.0) * fraction))
                }
            }
            columns.sort(by: >)
            while columns.count < 90 { columns.append(columns.last ?? anchor) }
            // Preserve each source's band correspondence through a fork. Global
            // deduplication/repacking can move a strip across a river between
            // rings. Spread coincident columns by small sub-metre intervals instead, giving
            // central-difference bank normals a nonzero lateral baseline.
            var nextMaximum = anchor - max(Float(0.01), anchor.ulp * 2)
            var first = 0
            while first < columns.count {
                let x = columns[first]
                var end = first + 1
                while end < columns.count && columns[end] == x { end += 1 }
                let spacing = max(Float(0.01), x.ulp * 2)
                let halfSpan = Float(end - first - 1) * spacing * 0.5
                let leading = min(nextMaximum, x + halfSpan)
                for index in first..<end { columns[index] = leading - Float(index - first) * spacing }
                nextMaximum = columns[end - 1] - spacing
                first = end
            }
            var row: [SIMD2<Float>] = []
            row.reserveCapacity(99)
            for band in 0..<4 {
                let p = sample.position - sample.right * RiverValleyTerrain.terrainLateralOffsets[band]
                row.append(SIMD2<Float>(p.x, p.z))
            }
            for band in 1...5 {
                let t = Float(band) / 5
                let x = band == 5 ? anchor : shoulder.x + (anchor - shoulder.x) * t
                let z = band == 5 ? sample.position.z : shoulder.z + (sample.position.z - shoulder.z) * t
                row.append(SIMD2<Float>(x, z))
            }
            row.append(contentsOf: columns.prefix(90).map { SIMD2<Float>($0, sample.position.z) })
            rows[sample.distance] = row
        }
        return rows
    }

    private static func channel(at u: Float, branch: RiverValleyTerrain.StreamBranch) -> (x: Float, width: Float)? {
        let nodes = branch.nodes
        guard let head = nodes.first, let mouth = nodes.last else { return nil }
        if u >= head.u {
            let shift = RiverValleyTerrain.valleyCenterX(at: u) - RiverValleyTerrain.valleyCenterX(at: head.u)
            return (head.pos.x + shift, head.halfW)
        }
        if u <= mouth.u { return (mouth.pos.x, mouth.halfW) }
        var lo = 0, hi = nodes.count - 1
        while hi - lo > 1 {
            let mid = (lo + hi) / 2
            if nodes[mid].u > u { lo = mid } else { hi = mid }
        }
        let a = nodes[lo], b = nodes[hi]
        let t = (a.u - u) / max(0.001, a.u - b.u)
        let delta = b.pos - a.pos
        let projection = simd_length(delta) / max(0.001, abs(delta.y))
        return (a.pos.x + (b.pos.x - a.pos.x) * t, (a.halfW + (b.halfW - a.halfW) * t) * projection)
    }
}

// Protect the common source line as well as junctions. Without exact endpoint
// rings, long-course interpolation can close the last few metres of a stream.
extension RiverValleyTerrain {
    public func terrainRingDistances(for course: Course) -> [Double] {
        var distances = baseTerrainRingDistances(for: course)
        let samples = course.samples
        let headU = RiverValleyWatershed.rangeDistance
        guard let last = samples.last, -last.position.z > headU - 40 else { return distances }
        for offset: Float in [-36, -24, -12, -6, -3, 0, 3, 6, 12, 24, 36] {
            let u = headU + offset
            var lo = 0, hi = samples.count - 1
            while hi - lo > 1 {
                let mid = (lo + hi) / 2
                if -samples[mid].position.z < u { lo = mid } else { hi = mid }
            }
            let a = samples[lo], b = samples[hi]
            let t = Double((u + a.position.z) / max(0.001, a.position.z - b.position.z))
            if t >= 0 && t <= 1 { distances.append(a.distance + (b.distance - a.distance) * t) }
        }
        distances.sort()
        var unique: [Double] = []
        for distance in distances where unique.last.map({ distance - $0 > 0.01 }) ?? true { unique.append(distance) }
        return unique
    }
}
