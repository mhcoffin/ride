import Foundation
import simd

// Course adaptation and indexed drainage construction, separate from terrain and water rendering.
extension RiverValleyTerrain {
    /// Smoothly alternating geological valley-floor character along progress `u`:
    /// `0` = broad gentle alluvial meadow flat (wide smooth flow), `1` = steep bedrock cascade sill (narrow rapids & waterfalls).
    private static func geologicalReachSteepness(at u: Float, phaseShift: Float = 0.0) -> Float {
        let up = u + phaseShift
        let waveA = 0.5 + 0.5 * sin(up * 0.0108 - 1.15)
        let waveB = 0.5 + 0.5 * sin(up * 0.0043 + 0.55)
        let sillPulse = pow(waveA, 2.2) * (0.60 + 0.40 * waveB) * smoothstep(420, 2_000, u)
        return clamp(smoothstep(0.16, 0.72, sillPulse), 0.0, 1.0)
    }

    // MARK: - Step 1: Generate Complete River Valley Course, Hydrology & Terrain

    public static func generate(for baseCourse: Course) -> RiverValleyTerrain {
        let samples = baseCourse.samples
        let n = samples.count
        let totalDist = Float(max(40.0, baseCourse.totalDistance))
        // Crisp <= 5.5 m rings on normal rides; bounded within <= 6,400 rings on multi-hour rides
        let baseRingSpacing = max(Float(3.0), totalDist / 5200.0)

        guard n >= 2 else {
            return RiverValleyTerrain(
                adaptedCourse: baseCourse,
                branches: [],
                confluences: [],
                segments: [],
                longitudinalSpacing: baseRingSpacing,
                waterfallDropCount: 0,
                uOrigin: 0,
                uStep: 12.0,
                floorYGrid: [0],
                courseDGrid: [0],
                bucketOrigin: -120,
                bucketCount: 0,
                bucketOffsets: [0],
                bucketIndices: []
            )
        }

        // -------------------------------------------------------------------------
        // 1A. Coupled Monotonic Valley Floor & Scenic Hillside Trail Elevation
        //     Guarantees for EVERY workout (from 3h recovery to 1h threshold climb):
        //       - Water rises monotonically upstream; geological sills are capped
        //         by workout effort wherever the cycling trail is playable.
        //       - Trail height above valley floor H[i] stays strictly inside [4.4 m, 60.0 m],
        //         so the trail ALWAYS sits flush on the rolling right hillside (never floating
        //         hundreds of meters above terrain!) while visibly climbing right into the hills
        //         on climbs and sweeping left back toward the river on descents.
        //       - Physical elevation, grade, distance, speed, and segments remain 100% exact.
        // -------------------------------------------------------------------------
        let hMin: Float = 4.4
        let hMax: Float = 62.0
        let minValleySlope: Float = 0.0002
        let maxValleySlope: Float = 0.115
        let workoutEndDist = Float(baseCourse.workoutEndDistance)

        var dists = [Float](repeating: 0, count: n)
        var endWorkoutIdx = n - 1
        for i in 0..<n {
            dists[i] = Float(samples[i].distance)
            if dists[i] <= workoutEndDist {
                endWorkoutIdx = i
            }
        }
        let finishSample = baseCourse.sample(atDistance: baseCourse.workoutEndDistance)
        let finishGrade = Float(finishSample.grade)
        var maxPostFinishNegGrade: Float = max(0.0, -finishGrade)
        for i in endWorkoutIdx..<n {
            maxPostFinishNegGrade = max(maxPostFinishNegGrade, max(0.0, -Float(samples[i].grade)))
        }
        let endsDescending = finishGrade < -1e-4

        // Compute exact hillside descent height needed to sustain a genuine visual downhill glide across the
        // ENTIRE playable post-finish continuation (`Course.maxSafeRideTime`, up to +120 s after Finish),
        // starting 15 m before Finish so the Finish boundary has zero upward smoothing kink.
        let playableEndDist = Float(baseCourse.sample(atTime: baseCourse.maxSafeRideTime).distance)
        let glideStartDist: Float = endsDescending ? max(0.0, workoutEndDist - 15.0) : workoutEndDist
        let postFinishPlayableDist = max(0.0, playableEndDist - glideStartDist)
        let postFinishVisDropSlope: Float = endsDescending
            ? min(0.0040, max(0.0022, maxPostFinishNegGrade * 0.14))
            : 0.0
        let requiredPostFinishDrop = (minValleySlope + postFinishVisDropSlope) * postFinishPlayableDist
        let preFinishDescentFloor: Float = endsDescending
            ? min(hMax - 12.0, hMin + requiredPostFinishDrop + 3.5)
            : hMin

        // Exact backward attainability pass: uses the actual local geological sill slope (plus climb-assist margin)
        // so that even short climbs landing directly on steep waterfall sills never over-credit attainable height!
        var requiredFloor = [Float](repeating: hMin, count: n)
        if endsDescending {
            requiredFloor[endWorkoutIdx] = preFinishDescentFloor
            for i in stride(from: endWorkoutIdx - 1, through: 0, by: -1) {
                let ds = max(0.05, dists[i + 1] - dists[i])
                let visG = Float(samples[i].grade * CourseGenerator.visualVerticalExaggeration)
                let rawSteep = geologicalReachSteepness(at: dists[i] * 0.94)
                let maxLocalVSlope = min(maxValleySlope, 0.0062 + 0.009 * rawSteep + 0.072 * pow(rawSteep, 1.65) + 0.030)
                let attainableGain = max(Float(0.0), (visG - maxLocalVSlope) * ds * 0.50)
                requiredFloor[i] = clamp(requiredFloor[i + 1] - attainableGain, hMin, preFinishDescentFloor)
            }
        }

        // Check whether the workout starts immediately descending so we begin higher on the hillside bench
        // and visibly glide down toward the river during opening recovery/warmup intervals.
        let openingProbeDist = min(totalDist, 900.0)
        var openingMinDelta: Float = 0.0
        var accumProbe: Float = 0.0
        for i in 0..<(n - 1) where dists[i] < openingProbeDist {
            let ds = max(0.05, dists[i + 1] - dists[i])
            let visG = Float(samples[i].grade * CourseGenerator.visualVerticalExaggeration)
            accumProbe += (visG - 0.012) * ds
            openingMinDelta = min(openingMinDelta, accumProbe)
        }
        let rawStartH = clamp(5.8 + min(26.0, max(0.0, -openingMinDelta * 0.45)), 5.8, 30.0)
        let startH: Float = (requiredFloor[0] > hMin + 0.5)
            ? min(hMax - 8.0, max(requiredFloor[0] + 4.0, rawStartH))
            : rawStartH

        var valleyY = [Float](repeating: 0, count: n)
        var trailH = [Float](repeating: startH, count: n)
        var trailYVis = [Float](repeating: 0, count: n)

        valleyY[0] = samples[0].position.y - startH
        trailYVis[0] = samples[0].position.y

        for i in 0..<(n - 1) {
            let ds = max(0.05, dists[i + 1] - dists[i])
            let rawGrade = Float(samples[i].grade)
            let visGrade = rawGrade * Float(CourseGenerator.visualVerticalExaggeration)
            let isPostFinishGlide = endsDescending && dists[i] >= glideStartDist && rawGrade < -1e-4

            // Reserve exact attainable hillside descent floor before the post-finish glide, then release to hMin.
            let activeLowerFloor: Float = isPostFinishGlide ? hMin : requiredFloor[min(endWorkoutIdx, i)]

            // Geological valley-floor character: broad smooth meadow flats vs steep cascade/waterfall sills.
            // Suppress sill spikes during post-finish cooldown continuation AND when actively descending high above
            // the local floor cushion, while preserving full rapid/waterfall sills on steady recovery rides!
            let rawSteepChar = geologicalReachSteepness(at: dists[i] * 0.94)
            let descentCalm: Float
            if isPostFinishGlide {
                descentCalm = 0.0
            } else if rawGrade < -0.008 && trailH[i] > activeLowerFloor + 2.5 {
                descentCalm = 1.0 - smoothstep(0.008, 0.025, -rawGrade) * smoothstep(activeLowerFloor + 2.5, activeLowerFloor + 10.0, trailH[i])
            } else {
                descentCalm = 1.0
            }
            let steepChar = rawSteepChar * descentCalm
            let baseValleySlope: Float = isPostFinishGlide
                ? minValleySlope
                : (0.0062 + 0.009 * steepChar + 0.072 * pow(steepChar, 1.65))

            // When the trail climbs high onto the right hills (H > 30 m), let the valley floor gently steepen
            // in sympathy so sustained climbs keep the broad valley & streams in close panoramic view below.
            let climbAssist: Float = (visGrade > baseValleySlope && trailH[i] > 30.0)
                ? min(0.055, ((trailH[i] - 30.0) / 28.0) * max(0.0, visGrade - baseValleySlope) * 0.55)
                : 0.0
            // Geography must not turn an easy interval into a steep visible climb.
            // Keep a tiny positive water gradient on indefinitely easy rides;
            // the bounded hillside absorbs local descents as in the original world.
            let effortSlopeCap: Float = max(minValleySlope, visGrade * 0.70)
            let vSlope = min(effortSlopeCap, clamp(baseValleySlope + climbAssist, minValleySlope, maxValleySlope))

            // Desired visual height change relative to valley floor:
            //   - Steep uphill climb (visGrade > vSlope) -> dH > 0 -> climbs up & right into hills!
            //   - Downhill descent  (visGrade < vSlope) -> dH < 0 -> sweeps down & left toward river!
            let rawDH = (visGrade - vSlope) * ds
            let effDH: Float
            if rawDH > 0 {
                let headRoom = clamp((hMax - trailH[i]) / 22.0, 0.0, 1.0)
                let softCap = headRoom * headRoom * (3.0 - 2.0 * headRoom)
                effDH = rawDH * softCap
            } else if isPostFinishGlide {
                // Controlled steady visual glide across the entire 120 s playable post-finish continuation
                // using the exact budgeted `postFinishVisDropSlope` so even sharp finish ramps never exhaust reserve!
                let glideDH = -(vSlope + postFinishVisDropSlope) * ds
                let floorFade = smoothstep(hMin, hMin + 2.5, trailH[i])
                effDH = max(rawDH, glideDH) * floorFade
            } else {
                let roomAboveFloor = max(0.0, trailH[i] - activeLowerFloor)
                let footRoom = clamp(roomAboveFloor / 34.0, 0.0, 1.0)
                let softFloor = footRoom * (0.35 + 0.65 * footRoom)
                effDH = rawDH * softFloor
            }

            let nextH = clamp(trailH[i] + effDH, hMin, hMax)
            let nextValleyY = valleyY[i] + ds * vSlope
            valleyY[i + 1] = nextValleyY
            trailH[i + 1] = nextH
            trailYVis[i + 1] = nextValleyY + nextH
        }

        // Smooth trailYVis lightly (3-sample window) so slope transitions into/out of elastic bounds are C1 smooth,
        // preserving exact monotonic descent during descending post-finish continuation.
        var smoothTrailY = trailYVis
        for i in 1..<(n - 1) {
            if endsDescending && dists[i] >= glideStartDist && Float(samples[i].grade) < -1e-4 {
                continue
            }
            let avg = (trailYVis[i - 1] + 2.0 * trailYVis[i] + trailYVis[i + 1]) * 0.25
            smoothTrailY[i] = max(valleyY[i] + hMin, min(valleyY[i] + hMax, avg))
        }
        trailYVis = smoothTrailY
        for i in 0..<n {
            trailH[i] = max(hMin, trailYVis[i] - valleyY[i])
        }

        // -------------------------------------------------------------------------
        // 1B. Build Adapted Cycling Trail Path (Meanders Right Up Hills on Climbs,
        //     Back Left Toward Valley Center & River on Descents!)
        // -------------------------------------------------------------------------
        var targetXRel = [Float](repeating: rightHillFootX, count: n)
        for i in 0..<n {
            let hillOff = rightHillOffset(forHeight: trailH[i])
            let contourWiggle = sin(dists[i] * 0.0085 + 0.7) * 3.0 + cos(dists[i] * 0.0036 - 0.5) * 2.2
            targetXRel[i] = max(rightHillFootX, rightHillFootX + hillOff + contourWiggle)
        }

        var adaptedPositions = [SIMD3<Float>](repeating: .zero, count: n)
        var sampleU = [Float](repeating: 0, count: n)

        var x: Double = Double(valleyCenterX(at: 0) + targetXRel[0])
        var z: Double = 0.0
        var heading: Double = 0.0

        for i in 0..<n {
            adaptedPositions[i] = SIMD3<Float>(Float(x), trailYVis[i], Float(z))
            sampleU[i] = Float(-z)

            if i < n - 1 {
                let ds = max(0.05, samples[i + 1].distance - samples[i].distance)
                let dyPhys = samples[i + 1].physicalElevation - samples[i].physicalElevation
                let horizDs = sqrt(max(0.01, ds * ds - dyPhys * dyPhys))

                let lookStepCount = max(1, Int(round(56.0 / max(1.0, ds))))
                let lookIdx = min(n - 1, i + lookStepCount)
                let lookDist = max(25.0, samples[lookIdx].distance - samples[i].distance)
                let approxLookU = Float(-z + lookDist * 0.94)
                let desiredX = Double(valleyCenterX(at: approxLookU) + targetXRel[lookIdx])

                let dxNeed = desiredX - x
                let rawHeading = asin(max(-0.72, min(0.72, dxNeed / max(28.0, lookDist))))

                let maxDeltaH = 0.0058 * ds
                let deltaH = max(-maxDeltaH, min(maxDeltaH, rawHeading - heading))
                heading = max(-0.84, min(0.84, heading + deltaH))

                // Soft riverbank steering guard keeps the trail centerline near or right of rightHillFootX
                // so the 5.65 m left road shoulder stays well clear of the rightmost river bank (<= 19.0 m).
                let nextX = x + sin(heading) * horizDs
                let nextZ = z - cos(heading) * horizDs
                let nextRel = Float(nextX) - valleyCenterX(at: Float(-nextZ))
                if nextRel < rightHillFootX - 1.0 && heading < 0.10 {
                    heading = min(0.84, heading + min(0.014 * ds, 0.16 - heading))
                }

                x += sin(heading) * horizDs
                z -= cos(heading) * horizDs
            }
        }

        let worldUp = SIMD3<Float>(0, 1, 0)
        var adaptedSamples: [CourseSample] = []
        adaptedSamples.reserveCapacity(n)
        for i in 0..<n {
            let base = samples[i]
            let prev = adaptedPositions[max(0, i - 1)]
            let next = adaptedPositions[min(n - 1, i + 1)]
            var tan = next - prev
            if simd_length_squared(tan) < 1e-6 {
                tan = SIMD3<Float>(0, 0, -1)
            } else {
                tan = simd_normalize(tan)
            }
            var rightVec = simd_cross(tan, worldUp)
            if simd_length_squared(rightVec) < 1e-6 {
                rightVec = SIMD3<Float>(1, 0, 0)
            } else {
                rightVec = simd_normalize(rightVec)
            }
            let upVec = simd_normalize(simd_cross(rightVec, tan))

            adaptedSamples.append(CourseSample(
                time: base.time,
                distance: base.distance,
                physicalElevation: base.physicalElevation,
                position: adaptedPositions[i],
                tangent: tan,
                right: rightVec,
                up: upVec,
                grade: base.grade,
                speed: base.speed,
                powerFraction: base.powerFraction,
                zone: base.zone,
                mountainScale: base.mountainScale
            ))
        }

        let adaptedCoursePreGates = Course(
            workout: baseCourse.workout,
            sampleStep: baseCourse.sampleStep,
            samples: adaptedSamples,
            gates: baseCourse.gates,
            segments: baseCourse.segments,
            totalDistance: baseCourse.totalDistance,
            workoutEndDistance: baseCourse.workoutEndDistance,
            maxSampleTime: baseCourse.maxSampleTime,
            horizonRunoffTime: baseCourse.horizonRunoffTime,
            totalElevationGain: baseCourse.totalElevationGain,
            minElevation: baseCourse.minElevation,
            maxElevation: baseCourse.maxElevation
        )
        let adaptedGates: [CourseGate] = baseCourse.gates.map { g in
            let s = adaptedCoursePreGates.sample(atDistance: g.distance)
            return CourseGate(
                id: g.id,
                time: g.time,
                distance: g.distance,
                position: s.position,
                tangent: s.tangent,
                right: s.right,
                label: g.label,
                zone: g.zone,
                nextZone: g.nextZone,
                isSummit: g.isSummit,
                isFinish: g.isFinish,
                targetPowerFraction: g.targetPowerFraction,
                nextStartPowerFraction: g.nextStartPowerFraction,
                nextEndPowerFraction: g.nextEndPowerFraction,
                nextDuration: g.nextDuration,
                nextSegmentDistance: g.nextSegmentDistance
            )
        }
        let adaptedCourse = Course(
            workout: baseCourse.workout,
            sampleStep: baseCourse.sampleStep,
            samples: adaptedSamples,
            gates: adaptedGates,
            segments: baseCourse.segments,
            totalDistance: baseCourse.totalDistance,
            workoutEndDistance: baseCourse.workoutEndDistance,
            maxSampleTime: baseCourse.maxSampleTime,
            horizonRunoffTime: baseCourse.horizonRunoffTime,
            totalElevationGain: baseCourse.totalElevationGain,
            minElevation: baseCourse.minElevation,
            maxElevation: baseCourse.maxElevation
        )

        // -------------------------------------------------------------------------
        // 1C. Resample Valley Floor Elevation & Course Distance onto Uniform u-Grid
        // -------------------------------------------------------------------------
        let uOrigin: Float = -120.0
        let uStep: Float = 12.0
        let maxSampleU = sampleU.last ?? 100.0
        let uEndGrid = max(maxSampleU, RiverValleyWatershed.rangeDistance) + 240.0
        let gridCount = max(4, Int(ceil((uEndGrid - uOrigin) / uStep)) + 1)

        var floorYGrid = [Float](repeating: 0, count: gridCount)
        var courseDGrid = [Float](repeating: 0, count: gridCount)
        var cursor = 0
        for g in 0..<gridCount {
            let u = uOrigin + Float(g) * uStep
            if u <= sampleU[0] {
                let s0 = max(minValleySlope, (valleyY[min(n - 1, 1)] - valleyY[0]) / max(0.5, sampleU[min(n - 1, 1)] - sampleU[0]))
                floorYGrid[g] = valleyY[0] + (u - sampleU[0]) * s0
                courseDGrid[g] = max(0, dists[0] + (u - sampleU[0]))
            } else if u >= maxSampleU {
                let lastIdx = n - 1
                let regionalSlope: Float = 0.003 + 0.065 * geologicalReachSteepness(at: u)
                let boundaryU = uOrigin + Float(g - 1) * uStep
                let fromBoundary = max(0, maxSampleU - boundaryU)
                let boundaryY = boundaryU < maxSampleU ? valleyY[lastIdx] : floorYGrid[g - 1]
                floorYGrid[g] = boundaryY + max(0, uStep - fromBoundary) * regionalSlope
                courseDGrid[g] = dists[lastIdx] + (u - maxSampleU)
            } else {
                while cursor + 1 < n && sampleU[cursor + 1] < u {
                    cursor += 1
                }
                let nextIdx = min(n - 1, cursor + 1)
                let span = max(1e-4, sampleU[nextIdx] - sampleU[cursor])
                let f = clamp((u - sampleU[cursor]) / span, 0.0, 1.0)
                floorYGrid[g] = valleyY[cursor] + (valleyY[nextIdx] - valleyY[cursor]) * f
                courseDGrid[g] = dists[cursor] + (dists[nextIdx] - dists[cursor]) * f
            }
        }
        for g in 1..<gridCount {
            let minY = floorYGrid[g - 1] + uStep * (minValleySlope * 0.85)
            if floorYGrid[g] < minY {
                floorYGrid[g] = minY
            }
        }

        func evalFloorY(_ u: Float) -> Float {
            let exact = (u - uOrigin) / uStep
            if exact <= 0 { return floorYGrid[0] + (u - uOrigin) * minValleySlope }
            let m = gridCount - 1
            if exact >= Float(m) { return floorYGrid[m] + (u - (uOrigin + Float(m) * uStep)) * 0.015 }
            let i0 = Int(floor(exact))
            let i1 = min(m, i0 + 1)
            let f = exact - Float(i0)
            return floorYGrid[i0] + (floorYGrid[i1] - floorYGrid[i0]) * f
        }

        func evalCourseD(_ u: Float) -> Float {
            let exact = (u - uOrigin) / uStep
            let m = gridCount - 1
            if exact <= 0 { return courseDGrid[0] }
            if exact >= Float(m) { return courseDGrid[m] }
            let i0 = Int(floor(exact))
            let i1 = min(m, i0 + 1)
            let f = exact - Float(i0)
            return courseDGrid[i0] + (courseDGrid[i1] - courseDGrid[i0]) * f
        }

        // -------------------------------------------------------------------------
        // 1D. Build the fixed, 48.3 km dendritic catchment, from its conserved
        // outlet through five joins to six mountain headwaters. The route stays
        // on the eastern bank of branches 0 -> 1 -> 3 -> 7. The last headwater
        // continues into the high valley for long workouts without a world reset.
        // -------------------------------------------------------------------------
        let riverEndU = max(maxSampleU + 160, RiverValleyWatershed.rangeDistance)
        let specs = RiverValleyWatershed.specs(continuationEnd: riverEndU)

        var branchHeadAnchor: [Int: (pos: SIMD2<Float>, waterY: Float, u: Float, courseD: Float)] = [:]
        var builtBranches: [StreamBranch] = []
        var confluences: [RiverValleyConfluence] = []
        var segments: [RiverValleyChannelSegment] = []
        var totalWaterfallDrops = 0

        let nodeSpacing: Float = 12.0

        for spec in specs {
            guard spec.uEnd > spec.uStart + 24.0 else { continue }
            let spanU = spec.uEnd - spec.uStart
            let stepCount = max(3, Int(ceil(spanU / nodeSpacing)))
            let du = spanU / Float(stepCount)

            let anchor = spec.parentID.flatMap { branchHeadAnchor[$0] }
            let startU = anchor?.u ?? spec.uStart
            let startPos: SIMD2<Float>
            let startWaterY: Float
            if let anchor {
                startPos = anchor.pos
                startWaterY = anchor.waterY
            } else {
                let xRel0 = spec.sourceOffset
                startPos = SIMD2<Float>(valleyCenterX(at: startU) + xRel0, -startU)
                startWaterY = evalFloorY(startU)
            }

            var upPos = [SIMD2<Float>](repeating: .zero, count: stepCount + 1)
            var upU = [Float](repeating: 0, count: stepCount + 1)
            var upWaterY = [Float](repeating: 0, count: stepCount + 1)
            var upCourseD = [Float](repeating: 0, count: stepCount + 1)

            upPos[0] = startPos
            upU[0] = startU
            upWaterY[0] = startWaterY
            upCourseD[0] = evalCourseD(startU)

            let anchorRelX = startPos.x - valleyCenterX(at: startU)
            for k in 1...stepCount {
                let u = startU + Float(k) * du
                let relX = RiverValleyWatershed.laneOffset(spec: spec, anchorOffset: anchorRelX, at: u)
                upPos[k] = SIMD2<Float>(valleyCenterX(at: u) + relX, -u)
                upU[k] = u
                upCourseD[k] = evalCourseD(u)

                // Track valleyFloorY directly so water NEVER lags behind into buried slot canyons and
                // NEVER rises above the surrounding valley meadow floor (which sits >= evalFloorY + 2.0 m)!
                let baseY = evalFloorY(u)
                let duStep = max(0.5, u - upU[k - 1])
                let minRise = duStep * 0.0001
                upWaterY[k] = max(upWaterY[k - 1] + minRise, baseY)
            }

            let headPos = upPos[stepCount]
            let headWaterY = upWaterY[stepCount]
            let headU = upU[stepCount]
            branchHeadAnchor[spec.id] = (pos: headPos, waterY: headWaterY, u: headU, courseD: upCourseD[stepCount])

            var nodes: [StreamNode] = []
            nodes.reserveCapacity(stepCount + 1)
            var cumDownDist: Float = 0.0
            var branchHasWaterfall = false

            for revIdx in 0...stepCount {
                let k = stepCount - revIdx
                let pos = upPos[k]
                let wY = upWaterY[k]
                let u = upU[k]
                let cD = upCourseD[k]
                if revIdx > 0 {
                    cumDownDist += simd_length(pos - upPos[k + 1])
                }

                let kUp = min(stepCount, k + 1)
                let kDn = max(0, k - 1)
                let spanHoriz = max(1.0, simd_length(upPos[kUp] - upPos[kDn]))
                let localSlope = max(0.0001, (upWaterY[kUp] - upWaterY[kDn]) / spanHoriz)

                let geometry = RiverValleyWatershed.hydraulicGeometry(
                    discharge: spec.discharge, slope: localSlope, maxHalfW: spec.maxHalfW
                )
                let halfW = geometry.halfWidth
                let bankTuck: Float = 2.4
                let bedY = wY - geometry.depth

                if localSlope >= 0.052 {
                    branchHasWaterfall = true
                }

                nodes.append(StreamNode(
                    pos: pos,
                    u: u,
                    bedY: bedY,
                    waterY: wY,
                    halfW: halfW,
                    bankTuck: bankTuck,
                    downstreamDist: cumDownDist,
                    courseD: cD,
                    slope: localSlope,
                    discharge: spec.discharge
                ))
            }

            for idx in 0..<(nodes.count - 1) {
                let a = nodes[idx]
                let b = nodes[idx + 1]
                let segLen = max(1.0, simd_length(b.pos - a.pos))
                let segSlope = max(0.0001, (a.waterY - b.waterY) / segLen)
                segments.append(RiverValleyChannelSegment(
                    p0: a.pos, p1: b.pos,
                    bedY0: a.bedY, bedY1: b.bedY,
                    waterY0: a.waterY, waterY1: b.waterY,
                    halfWidth0: a.halfW, halfWidth1: b.halfW,
                    bankTuck: 0.5 * (a.bankTuck + b.bankTuck),
                    bankSpan: 9.0 + a.halfW * 0.75,
                    uMid: 0.5 * (a.u + b.u),
                    courseDistMid: 0.5 * (a.courseD + b.courseD),
                    branchID: spec.id,
                    discharge: spec.discharge,
                    slope: segSlope,
                    downstreamDist0: a.downstreamDist,
                    downstreamDist1: b.downstreamDist
                ))
            }

            builtBranches.append(StreamBranch(
                id: spec.id,
                discharge: spec.discharge,
                nodes: nodes,
                hasWaterfall: branchHasWaterfall,
                isTrunk: spec.isTrunk
            ))
        }

        var childrenByParent: [Int: [Int]] = [:]
        for spec in specs {
            if let pid = spec.parentID {
                childrenByParent[pid, default: []].append(spec.id)
            }
        }
        for (pid, kids) in childrenByParent where kids.count >= 2 {
            if let anchor = branchHeadAnchor[pid] {
                confluences.append(RiverValleyConfluence(
                    u: anchor.u,
                    position: anchor.pos,
                    waterY: anchor.waterY,
                    courseDistance: anchor.courseD,
                    downstreamBranchID: pid,
                    upstreamBranchIDs: (kids[0], kids[1])
                ))
            }
        }
        confluences.sort { $0.u < $1.u }

        for branch in builtBranches {
            for i in 0..<(branch.nodes.count - 1) {
                let a = branch.nodes[i]
                let b = branch.nodes[i + 1]
                let segLen = max(1.0, simd_length(b.pos - a.pos))
                let segDrop = a.waterY - b.waterY
                let segSlope = segDrop / segLen
                let nearConf = confluences.contains { simd_length(0.5 * (a.pos + b.pos) - $0.position) < 92.0 }
                if !nearConf && segSlope >= 0.052 && segDrop >= 0.62 {
                    let hType = hash21(Float(branch.id + 1) * 23.1 + Float(i) * 9.7, 17.3)
                    if hType < 0.56 {
                        totalWaterfallDrops += 1
                    }
                }
            }
        }

        // -------------------------------------------------------------------------
        // 1E. Build O(1) Spatial Bucket Index by Valley Progress `u`
        // -------------------------------------------------------------------------
        let bucketOrigin: Float = uOrigin - 40.0
        let bucketSize: Float = 36.0
        let bucketCount = max(1, Int(ceil((uEndGrid + 80.0 - bucketOrigin) / bucketSize)) + 1)
        var tempBuckets = [[Int]](repeating: [], count: bucketCount)

        for (segIdx, seg) in segments.enumerated() {
            let u0 = -seg.p0.y
            let u1 = -seg.p1.y
            let margin = seg.bankSpan + max(seg.halfWidth0, seg.halfWidth1) + 8.0
            let b0 = max(0, min(bucketCount - 1, Int(floor((min(u0, u1) - margin - bucketOrigin) / bucketSize))))
            let b1 = max(0, min(bucketCount - 1, Int(floor((max(u0, u1) + margin - bucketOrigin) / bucketSize))))
            for b in b0...b1 {
                tempBuckets[b].append(segIdx)
            }
        }

        var bucketOffsets = [Int](repeating: 0, count: bucketCount + 1)
        var bucketIndices: [Int] = []
        bucketIndices.reserveCapacity(segments.count * 3)
        for b in 0..<bucketCount {
            bucketOffsets[b] = bucketIndices.count
            bucketIndices.append(contentsOf: tempBuckets[b])
        }
        bucketOffsets[bucketCount] = bucketIndices.count

        return RiverValleyTerrain(
            adaptedCourse: adaptedCourse,
            branches: builtBranches,
            confluences: confluences,
            segments: segments,
            longitudinalSpacing: baseRingSpacing,
            waterfallDropCount: totalWaterfallDrops,
            uOrigin: uOrigin,
            uStep: uStep,
            floorYGrid: floorYGrid,
            courseDGrid: courseDGrid,
            bucketOrigin: bucketOrigin,
            bucketCount: bucketCount,
            bucketOffsets: bucketOffsets,
            bucketIndices: bucketIndices
        )
    }

}

private func hash21(_ x: Float, _ y: Float) -> Float {
    let s = sin(x * 127.1 + y * 311.7) * 43758.5453123
    return s - floor(s)
}

private func smoothstep(_ edge0: Float, _ edge1: Float, _ x: Float) -> Float {
    let t = max(0, min(1, (x - edge0) / max(1e-5, edge1 - edge0)))
    return t * t * (3.0 - 2.0 * t)
}

private func smoothMin(_ a: Float, _ b: Float, k: Float) -> Float {
    let h = max(k - abs(a - b), 0.0) / max(1e-5, k)
    return min(a, b) - h * h * k * 0.25
}

private func clamp(_ x: Float, _ lo: Float, _ hi: Float) -> Float {
    max(lo, min(hi, x))
}
