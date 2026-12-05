import XCTest
@testable import Ride

final class RideTests: XCTestCase {
    func testPowerToGradeMonotonicity() {
        let recoveryGrade = CourseGenerator.grade(forFTPFraction: 0.45)
        let enduranceGrade = CourseGenerator.grade(forFTPFraction: 0.68)
        let sweetSpotGrade = CourseGenerator.grade(forFTPFraction: 0.90)
        let thresholdGrade = CourseGenerator.grade(forFTPFraction: 1.00)
        let vo2Grade = CourseGenerator.grade(forFTPFraction: 1.18)

        XCTAssertLessThan(recoveryGrade, 0, "Recovery intervals should descend")
        XCTAssertLessThan(recoveryGrade, enduranceGrade)
        XCTAssertLessThan(enduranceGrade, sweetSpotGrade)
        XCTAssertLessThan(sweetSpotGrade, thresholdGrade)
        XCTAssertLessThan(thresholdGrade, vo2Grade)
        XCTAssertGreaterThan(vo2Grade, 0.10, "VO2max should generate a steep climb >10%")
    }

    func testCourseGenerationMatchesWorkoutTimeline() {
        let workout = Workout.arcadeShowcase
        let course = CourseGenerator.generate(from: workout)

        XCTAssertGreaterThan(course.totalDistance, 1000)
        XCTAssertGreaterThan(course.totalElevationGain, 50)
        XCTAssertEqual(course.gates.count, workout.intervals.count)

        let mid = course.sample(atTime: workout.totalDuration * 0.5)
        XCTAssertEqual(mid.time, workout.totalDuration * 0.5, accuracy: 0.01)
    }

    func testZWOParser() throws {
        let zwo = """
        <workout_file>
            <name>Test VO2 Climb</name>
            <description>Structured climbs</description>
            <workout>
                <Warmup Duration="120" PowerLow="0.45" PowerHigh="0.70"/>
                <IntervalsT Repeat="2" OnDuration="60" OffDuration="60" OnPower="1.15" OffPower="0.45"/>
                <Cooldown Duration="120" PowerLow="0.55" PowerHigh="0.40"/>
            </workout>
        </workout_file>
        """
        let workout = try WorkoutParser.parseZWO(data: Data(zwo.utf8), defaultName: "Fallback")
        XCTAssertEqual(workout.name, "Test VO2 Climb")
        XCTAssertEqual(workout.intervals.count, 6)
        XCTAssertEqual(workout.totalDuration, 480, accuracy: 0.1)
    }

    func testMRCParser() throws {
        let mrc = """
        [COURSE HEADER]
        FILE NAME = Sweet Spot Test
        DESCRIPTION = 2x5m
        [END COURSE HEADER]
        [COURSE DATA]
        0.0\t50
        5.0\t50
        5.0\t90
        10.0\t90
        10.0\t45
        12.0\t45
        [END COURSE DATA]
        """
        let workout = try WorkoutParser.parseMRCorERG(text: mrc, isERG: false, defaultName: "Fallback")
        XCTAssertEqual(workout.name, "Sweet Spot Test")
        XCTAssertEqual(workout.intervals.count, 3)
        XCTAssertEqual(workout.totalDuration, 720, accuracy: 0.1)
        XCTAssertEqual(workout.intervals[1].startPowerFraction, 0.90, accuracy: 0.001)
    }

    func testQuickTextShorthandParser() throws {
        let shorthand = """
        # Sweet Spot workout
        Warmup: 10m 50-75%
        3x (10m 90% @92rpm, 3m 45%)
        2:30 260w
        Cooldown: 5m 55-40%
        """
        let workout = try WorkoutShorthandParser.parseShorthand(shorthand, name: "My TR Ride", ftp: 260)
        XCTAssertEqual(workout.name, "My TR Ride")
        // 1 warmup + 3*2 repeats + 1 watts step + 1 cooldown = 9
        XCTAssertEqual(workout.intervals.count, 9)
        XCTAssertEqual(workout.intervals[0].startPowerFraction, 0.50, accuracy: 0.001)
        XCTAssertEqual(workout.intervals[0].endPowerFraction, 0.75, accuracy: 0.001)
        XCTAssertEqual(workout.intervals[1].targetCadence, 92)
        XCTAssertEqual(workout.intervals[7].duration, 150, accuracy: 0.1)
        XCTAssertEqual(workout.intervals[7].startPowerFraction, 1.0, accuracy: 0.001)
    }

    func testTrainerRoadJSONParser() throws {
        let trJSON = """
        {
          "Workout": {
            "Details": {
              "WorkoutName": "Mount Goode",
              "WorkoutDescription": "<p>3x15 min Sweet Spot</p>"
            },
            "IntervalData": [
              { "Start": 0, "End": 1800, "Name": "Workout", "StartTargetPowerPercent": 75 },
              { "Start": 0, "End": 300, "Name": "Warmup", "StartTargetPowerPercent": 50, "EndTargetPowerPercent": 75 },
              { "Start": 300, "End": 1200, "Name": "Sweet Spot 1", "StartTargetPowerPercent": 90 },
              { "Start": 1200, "End": 1500, "Name": "Fake", "StartTargetPowerPercent": 45 },
              { "Start": 1500, "End": 1800, "Name": "Cooldown", "StartTargetPowerPercent": 55, "EndTargetPowerPercent": 40 }
            ]
          }
        }
        """
        let workout = try WorkoutShorthandParser.parseTrainerRoadJSON(Data(trJSON.utf8))
        XCTAssertEqual(workout.name, "Mount Goode")
        XCTAssertEqual(workout.subtitle, "3x15 min Sweet Spot")
        XCTAssertEqual(workout.intervals.count, 4, "Wrapper 'Workout' interval should be skipped")
        XCTAssertEqual(workout.totalDuration, 1800, accuracy: 0.1)
        XCTAssertEqual(workout.intervals[1].startPowerFraction, 0.90, accuracy: 0.001)
        XCTAssertEqual(workout.intervals[2].name, "Recovery", "'Fake' should map cleanly to zone label")
    }

    func testRideImportURLScheme() throws {
        let payload = #"{"name":"Palisade","intervals":[{"name":"Over","duration":60,"startPower":105,"endPower":105},{"name":"Under","duration":120,"startPower":95,"endPower":95}]}"#
        let b64 = Data(payload.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
        let url = URL(string: "ride://import?data=\(b64)")!
        let workout = try WorkoutShorthandParser.parseRideImportURL(url)
        XCTAssertEqual(workout.name, "Palisade")
        XCTAssertEqual(workout.intervals.count, 2)
        XCTAssertEqual(workout.totalDuration, 180, accuracy: 0.1)
    }

    func testTrainerRoadWorkoutDataMilliseconds() throws {
        // Simulates live TR /api/workoutdetails JSON where IntervalData has no power fields,
        // and WorkoutData stores per-second FtpPercent with Seconds in milliseconds!
        var points: [[String: Any]] = []
        // 0..59s: steady 50%
        for s in 0..<60 {
            points.append(["Seconds": s * 1000, "FtpPercent": 50.0])
        }
        // 60..119s: steady 95%
        for s in 60..<120 {
            points.append(["Seconds": s * 1000, "FtpPercent": 95.0])
        }
        // 120..180s: ramp 95% -> 45%
        for s in 120...180 {
            let frac = Double(s - 120) / 60.0
            points.append(["Seconds": s * 1000, "FtpPercent": 95.0 - frac * 50.0])
        }

        let payload: [String: Any] = [
            "Workout": [
                "Details": ["WorkoutName": "Baxter"],
                "IntervalData": [
                    ["Start": 0, "End": 180, "Name": "Workout"],
                    ["Start": 0, "End": 60, "Name": "Warmup"],
                    ["Start": 60, "End": 120, "Name": "Threshold"],
                    ["Start": 120, "End": 180, "Name": "Cooldown"]
                ],
                "WorkoutData": points
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let workout = try WorkoutShorthandParser.parseTrainerRoadJSON(data)

        XCTAssertEqual(workout.name, "Baxter")
        XCTAssertEqual(workout.intervals.count, 3)
        XCTAssertEqual(workout.intervals[0].name, "Warmup")
        XCTAssertEqual(workout.intervals[0].startPowerFraction, 0.50, accuracy: 0.01)
        XCTAssertEqual(workout.intervals[1].name, "Threshold")
        XCTAssertEqual(workout.intervals[1].startPowerFraction, 0.95, accuracy: 0.01)
        XCTAssertEqual(workout.intervals[2].name, "Cooldown")
        XCTAssertEqual(workout.intervals[2].startPowerFraction, 0.95, accuracy: 0.01)
        XCTAssertEqual(workout.intervals[2].endPowerFraction, 0.45, accuracy: 0.01)
    }

    func testTrainerRoadLiveTickFormat() throws {
        // Matches live 2026 TrainerRoad /api/workoutdetails JSON (Tick in seconds + StartTarget array)
        var points: [[String: Any]] = []
        for s in 0..<240 { points.append(["Tick": s, "FtpPercent": 50.0]) }
        for s in 240..<420 { points.append(["Tick": s, "FtpPercent": 57.0]) }
        for s in 420..<480 {
            let p = 57.0 + (Double(s - 420) / 60.0) * 13.0
            points.append(["Tick": s, "FtpPercent": p])
        }
        for s in 480...600 { points.append(["Tick": s, "FtpPercent": 70.0]) }

        let payload: [String: Any] = [
            "Workout": [
                "Details": ["WorkoutName": "Beech", "MemberFtp": 129],
                "IntervalData": [
                    ["Start": 0, "End": 240, "Name": "Fake", "StartTarget": [50, 50]],
                    ["Start": 240, "End": 420, "Name": "Endurance 1", "StartTarget": [57, 57]],
                    ["Start": 420, "End": 480, "Name": "Endurance 2", "StartTarget": [57, 57]],
                    ["Start": 480, "End": 600, "Name": "Endurance 3", "StartTarget": [70, 70]]
                ],
                "WorkoutData": points
            ]
        ]
        let data = try JSONSerialization.data(withJSONObject: payload)
        let capture = try WorkoutShorthandParser.parseTrainerRoadCapture(data)
        let workout = capture.workout

        XCTAssertEqual(capture.memberFTP, 129)
        XCTAssertEqual(workout.name, "Beech")
        XCTAssertEqual(workout.intervals.count, 4)
        XCTAssertEqual(workout.intervals[0].startPowerFraction, 0.50, accuracy: 0.01)
        XCTAssertEqual(workout.intervals[1].name, "Endurance 1")
        XCTAssertEqual(workout.intervals[1].startPowerFraction, 0.57, accuracy: 0.01)
        XCTAssertEqual(workout.intervals[2].startPowerFraction, 0.57, accuracy: 0.01)
        XCTAssertEqual(workout.intervals[2].endPowerFraction, 0.70, accuracy: 0.01)
        XCTAssertEqual(workout.intervals[3].name, "Endurance 3")
        XCTAssertEqual(workout.intervals[3].startPowerFraction, 0.70, accuracy: 0.01)
    }

    func testRiderAnimatorKinematicsAndStanding() {
        let animator = RiderAnimator()

        // 1. Crank angle integrates accurately at 60 RPM (1 rev/sec = 2*pi rad/sec)
        let startCrank = animator.crankAngle
        var pose = RiderPoseState()
        for _ in 0..<10 {
            pose = animator.step(dt: 0.05, cadenceRPM: 60.0, speedMS: 10.0, curvature: 0.0, powerFraction: 0.85, isPaused: false)
        }
        // 0.5 seconds at 60 RPM => exactly half revolution (pi radians)
        var delta = pose.crankAngle - startCrank
        if delta < 0 { delta += .pi * 2.0 }
        XCTAssertEqual(delta, .pi, accuracy: 0.02)
        // Seated above 50 RPM
        XCTAssertLessThan(pose.standAmount, 0.05)

        // 2. Slow grinding cadence (< 50 RPM) smoothly transitions to standing out of saddle
        //    and curve lean follows physics: atan(v^2 * curvature / g)
        let curveR150: Float = 1.0 / 150.0 // R = 150m right-hand curve
        for _ in 0..<40 {
            pose = animator.step(dt: 0.05, cadenceRPM: 42.0, speedMS: 14.0, curvature: curveR150, powerFraction: 1.05, isPaused: false)
        }
        XCTAssertGreaterThan(pose.standAmount, 0.95)
        // Positive curvature (right curve) produces positive curveLean (lean INTO right curve)
        XCTAssertGreaterThan(pose.curveLean, 0.12)

        // Left curve produces negative curveLean (lean INTO left curve)
        let leftLean = RiderAnimator.computeCurveLean(curvature: -curveR150, speedMS: 14.0)
        XCTAssertLessThan(leftLean, -0.12)

        // Low speed produces very little lean even on a tight curve; higher speed & tighter radius increase lean!
        let lowSpeedLean = RiderAnimator.computeCurveLean(curvature: 1.0 / 120.0, speedMS: 3.0)
        let highSpeedLean = RiderAnimator.computeCurveLean(curvature: 1.0 / 120.0, speedMS: 15.0)
        let wideRadiusLean = RiderAnimator.computeCurveLean(curvature: 1.0 / 400.0, speedMS: 15.0)
        XCTAssertLessThan(lowSpeedLean, 0.02, "At low speed (3 m/s), lean should be barely perceptible (< ~1 deg)")
        XCTAssertGreaterThan(highSpeedLean, lowSpeedLean * 12.0, "Lean should scale strongly (~v^2) with speed")
        XCTAssertGreaterThan(highSpeedLean, wideRadiusLean * 2.5, "Tighter curve radius should produce more lean than wide radius")

        // 3. Cadence lean opposes right pedal downstroke (sin(pi/2) = +1 => bike tilts left < 0) and grows when standing
        let seatedRock = RiderAnimator.computeCadenceLean(crankAngle: .pi * 0.5, cadenceRPM: 90, standAmount: 0, powerFraction: 0.9)
        let standingRock = RiderAnimator.computeCadenceLean(crankAngle: .pi * 0.5, cadenceRPM: 42, standAmount: 1, powerFraction: 0.9)
        XCTAssertLessThan(seatedRock, 0)
        XCTAssertLessThan(standingRock, seatedRock)

        // 4. Spinning back up >= 50 RPM returns to seated
        for _ in 0..<40 {
            pose = animator.step(dt: 0.05, cadenceRPM: 82.0, speedMS: 10.0, curvature: 0.0, powerFraction: 0.80, isPaused: false)
        }
        XCTAssertLessThan(pose.standAmount, 0.05)
    }

    func testRiderMeshBuilderSeatedVsStandingHeight() {
        var seatedVerts: [RideVertex] = []
        var standingVerts: [RideVertex] = []

        let seatedPose = RiderAnimator.snapPose(cadenceRPM: 90, speedMS: 10, curvature: 0, powerFraction: 0.85, crankAngle: 1.1)
        let standingPose = RiderAnimator.snapPose(cadenceRPM: 40, speedMS: 8, curvature: 0.005, powerFraction: 1.05, crankAngle: 1.1)

        RiderMeshBuilder.build(pose: seatedPose, into: &seatedVerts)
        RiderMeshBuilder.build(pose: standingPose, into: &standingVerts)

        XCTAssertGreaterThan(seatedVerts.count, 3000)
        XCTAssertEqual(seatedVerts.count % 3, 0)
        XCTAssertEqual(standingVerts.count % 3, 0)

        let seatedMaxY = seatedVerts.map(\.position.y).max() ?? 0
        let standingMaxY = standingVerts.map(\.position.y).max() ?? 0
        // Standing cyclist's helmet should rise noticeably higher (~0.18–0.24m) than seated
        XCTAssertGreaterThan(standingMaxY, seatedMaxY + 0.14)

        // Verify all vertex positions and normals are finite
        for v in standingVerts {
            XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
            XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
        }
    }

    func testHydrologyFirstRiverNetworkAndTerrain() {
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let hydrology = HydrologyTerrain.generate(for: course)

        // 1. River & dendritic tributary network generated
        XCTAssertGreaterThan(hydrology.mainRiverSegmentCount, 20)
        XCTAssertGreaterThan(hydrology.tributaryCount, 10)
        let order3 = hydrology.segments.filter { $0.order == 3 }
        let order2 = hydrology.segments.filter { $0.order == 2 }
        let order1 = hydrology.segments.filter { $0.order == 1 }
        XCTAssertEqual(order3.count, hydrology.mainRiverSegmentCount)
        XCTAssertGreaterThan(order2.count, 20, "Should generate Order-2 tributary creek segments")
        XCTAssertGreaterThan(order1.count, 10, "Should generate Order-1 upland rill/gully segments")

        // 2. Road shoulder joins flush at -0.32m and stays dry
        let midSample = course.sample(atDistance: course.totalDistance * 0.35)
        for side: Float in [-1, 1] {
            let shoulder = hydrology.evaluate(sample: midSample, side: side, lateralDist: 5.5)
            XCTAssertEqual(shoulder.relH, -0.32, accuracy: 0.08)
            XCTAssertFalse(shoulder.isUnderwater)
            XCTAssertTrue(shoulder.position.y.isFinite)
        }

        // 3. Scanning left valley floor (side = -1, lat 18..68m) encounters the carved underwater river channel
        var foundUnderwaterRiver = false
        var maxMountainRelH: Float = -1000
        for lat in stride(from: Float(16.0), through: Float(72.0), by: 2.0) {
            let pt = hydrology.evaluate(sample: midSample, side: -1, lateralDist: lat)
            XCTAssertTrue(pt.position.x.isFinite && pt.position.y.isFinite && pt.position.z.isFinite)
            if pt.isUnderwater && pt.wetness > 0.7 && pt.relH < -2.0 {
                foundUnderwaterRiver = true
            }
        }
        XCTAssertTrue(foundUnderwaterRiver, "Left valley floor should contain a carved underwater river channel")

        // Far mountain slopes rise high above the valley
        for lat in [Float(140.0), 210.0, 275.0] {
            let ptL = hydrology.evaluate(sample: midSample, side: -1, lateralDist: lat)
            let ptR = hydrology.evaluate(sample: midSample, side: 1, lateralDist: lat)
            maxMountainRelH = max(maxMountainRelH, max(ptL.relH, ptR.relH))
        }
        XCTAssertGreaterThan(maxMountainRelH, 30.0, "Flanking mountains should rise high above the carved river valley")

        // 4. Water ribbons emit valid triangle geometry tagged with RideMaterialID.water
        var waterVerts: [RideVertex] = []
        hydrology.buildWaterMeshes(into: &waterVerts)
        XCTAssertGreaterThan(waterVerts.count, 300)
        XCTAssertEqual(waterVerts.count % 3, 0)
        for v in waterVerts {
            XCTAssertEqual(v.extra.x, RideMaterialID.water.rawValue, accuracy: 0.01)
            XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
        }
    }

    func testNatureCourseDataIncludesWaterAndKeepsRiverClear() {
        let shortWorkout = Workout(
            name: "Hydrology Test Loop",
            subtitle: "Short",
            intervals: [
                WorkoutInterval(name: "Warmup", duration: 40, startPowerFraction: 0.65, endPowerFraction: 0.80),
                WorkoutInterval(name: "Climb", duration: 60, startPowerFraction: 1.00, endPowerFraction: 1.05)
            ]
        )
        let course = CourseGenerator.generate(from: shortWorkout)
        let data = NatureMeshBuilder.buildCourseData(course: course)

        let waterCount = data.worldVertices.filter { abs($0.extra.x - RideMaterialID.water.rawValue) < 0.1 }.count
        XCTAssertGreaterThan(waterCount, 120, "NatureCourseData world mesh should include river & creek water ribbons")
        XCTAssertGreaterThan(data.coniferInstances.count + data.broadleafInstances.count + data.birchInstances.count, 20)
        XCTAssertGreaterThan(data.grassInstances.count, 50)
    }

    func testWaterAlwaysFlowsStrictlyDownhillAndSplitsAtPasses() {
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let hydrology = HydrologyTerrain.generate(for: course)

        // 1. Multi-pass workout should partition into distinct watershed reaches (never a single river cresting a summit!)
        XCTAssertGreaterThanOrEqual(hydrology.watershedReachCount, 3, "River should split at mountain passes into separate downhill watersheds")

        // 2. Every wet river & tributary segment must drop strictly downhill along its flow direction (p0 -> p1)
        let wetSegments = hydrology.segments.filter(\.isWet)
        XCTAssertGreaterThan(wetSegments.count, 40)
        for seg in wetSegments {
            XCTAssertLessThan(seg.waterY1, seg.waterY0, "Wet channel segment must flow strictly downhill (waterY1 < waterY0)")
            XCTAssertGreaterThan(seg.downstreamDist1, seg.downstreamDist0, "downstreamDist must increase strictly in the downhill direction")
        }

        // 3. Every emitted water ribbon quad (6 vertices: v0,v1,v2, v0,v2,v3) must animate strictly downhill
        // (increasing uv.y must correspond to strictly decreasing world position.y!)
        var waterVerts: [RideVertex] = []
        hydrology.buildWaterMeshes(into: &waterVerts)
        XCTAssertEqual(waterVerts.count % 6, 0)
        var quadCount = 0
        for q in stride(from: 0, to: waterVerts.count, by: 6) {
            let upstreamV = waterVerts[q]       // v0 (upstream edge)
            let downstreamV = waterVerts[q + 2] // v2 (downstream edge)
            XCTAssertGreaterThan(downstreamV.uv.y, upstreamV.uv.y, "Water UV stream coordinate must increase downstream")
            XCTAssertLessThan(downstreamV.position.y, upstreamV.position.y, "Water surface elevation must drop strictly downhill along flow direction")
            quadCount += 1
        }
        XCTAssertGreaterThan(quadCount, 50)
    }

    func testAlpineHighTerrainBridgesTarnsAndDownhillStreams() {
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let terrain = AlpineHighTerrain.generate(for: course)

        // 1. Should detect natural road-crossing streams with stone bridges and alpine tarns
        XCTAssertGreaterThanOrEqual(terrain.bridgeCrossings.count, 3, "Alpine High should place stone bridges where terrain streams cross the pass")
        XCTAssertGreaterThanOrEqual(terrain.tarns.count, 2, "Alpine High should form glacial alpine tarns in natural lower basins")

        // 2. Every stream segment flows strictly downhill (waterY1 < waterY0, downstreamDist1 > downstreamDist0)
        XCTAssertGreaterThan(terrain.streamSegments.count, 40)
        for seg in terrain.streamSegments {
            XCTAssertLessThan(seg.waterY1, seg.waterY0, "Alpine High stream segments must flow strictly downhill")
            XCTAssertGreaterThan(seg.downstreamDist1, seg.downstreamDist0)
        }

        // 3. Under every bridge crossing, the creek gorge is carved cleanly below the bridge deck
        for crossing in terrain.bridgeCrossings {
            XCTAssertLessThan(crossing.underWaterY, crossing.bridgeDeckY - 3.0)
            let s = course.sample(atDistance: Double(crossing.courseDist))
            let underBed = terrain.evaluate(sample: s, side: 1.0, lateralDist: 0.0, lateralDir: s.right, allowUnderBridge: true)
            XCTAssertLessThan(underBed.position.y, crossing.underWaterY, "Creek bed under bridge should be carved below water level")
        }

        // 4. Full mesh build emits road, terrain, water, bridge stone masonry, and rich alpine foliage
        let data = AlpineHighMeshBuilder.buildCourseData(course: course)
        let bridgeCount = data.worldVertices.filter { abs($0.extra.x - RideMaterialID.bridge.rawValue) < 0.1 }.count
        let waterCount = data.worldVertices.filter { abs($0.extra.x - RideMaterialID.water.rawValue) < 0.1 }.count
        let bollardCount = data.worldVertices.filter { abs($0.extra.x - RideMaterialID.propBollard.rawValue) < 0.1 }.count
        XCTAssertGreaterThan(bridgeCount, 400, "Should emit stone-arch bridge masonry geometry")
        XCTAssertGreaterThan(waterCount, 400, "Should emit crossing meltwater streams and glacial tarns")
        XCTAssertEqual(bollardCount, 0, "Alpine High road should have no border blocks or bollards")
        XCTAssertGreaterThan(data.coniferInstances.count, 80)
        XCTAssertGreaterThan(data.grassInstances.count, 500)
        XCTAssertGreaterThan(data.lupineInstances.count, 80, "Alpine High should feature sweeping lupine patches")
        XCTAssertGreaterThan(data.wildflowerInstances.count, 80, "Alpine High should feature sweeping mixed wildflower patches")

        // Verify lupine & wildflower archetypes build valid triangle meshes and instances stay sorted by courseDistance
        let arch = NatureMeshBuilder.buildArchetypes()
        XCTAssertGreaterThan(arch.lupineVertices.count, 600)
        XCTAssertEqual(arch.lupineVertices.count % 3, 0)
        XCTAssertGreaterThan(arch.wildflowerVertices.count, 400)
        XCTAssertEqual(arch.wildflowerVertices.count % 3, 0)
        for pair in zip(data.lupineInstances, data.lupineInstances.dropFirst()) {
            XCTAssertLessThanOrEqual(pair.0.params.w, pair.1.params.w)
        }
        for pair in zip(data.wildflowerInstances, data.wildflowerInstances.dropFirst()) {
            XCTAssertLessThanOrEqual(pair.0.params.w, pair.1.params.w)
        }
    }

    func testWildlifeArchetypesAndTerrainAwarePlacement() {
        // 1. All 9 wildlife & prehistoric species produce valid, finite, triangle meshes tagged with RideMaterialID.wildlife
        let arch = WildlifeSystem.buildArchetypes()
        for species in WildlifeSpecies.allCases {
            guard let verts = arch.meshes[species] else {
                XCTFail("Missing archetype mesh for \(species)")
                continue
            }
            XCTAssertGreaterThan(verts.count, 120, "Species \(species) should have rich sculpted geometry")
            XCTAssertEqual(verts.count % 3, 0, "Species \(species) mesh must be triangle-aligned")
            for v in verts {
                XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
                XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
                XCTAssertEqual(v.extra.x, RideMaterialID.wildlife.rawValue, accuracy: 0.01)
            }
        }

        // 2. Alpine High and Forest Valley populate diverse wildlife with sorted distances & valid density thresholds
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        let forestData = NatureMeshBuilder.buildCourseData(course: course)

        for (label, wildlife) in [("Alpine High", alpineData.wildlife), ("Forest Valley", forestData.wildlife)] {
            XCTAssertGreaterThan(wildlife.totalCount, 40, "\(label) should populate abundant wildlife encounters")
            // Should include mammals, flying birds, walking birds, and prehistoric creatures
            let mammalCount = (wildlife.instances[.stag]?.count ?? 0)
                + (wildlife.instances[.ibex]?.count ?? 0)
                + (wildlife.instances[.bear]?.count ?? 0)
            let birdCount = (wildlife.instances[.eagle]?.count ?? 0)
                + (wildlife.instances[.roostedBird]?.count ?? 0)
                + (wildlife.instances[.walkingBird]?.count ?? 0)
            let prehistoricCount = (wildlife.instances[.brachiosaurus]?.count ?? 0)
                + (wildlife.instances[.triceratops]?.count ?? 0)
                + (wildlife.instances[.pterodactyl]?.count ?? 0)
            XCTAssertGreaterThan(mammalCount, 10, "\(label) should include wild mammals")
            XCTAssertGreaterThan(birdCount, 15, "\(label) should include flying, roosted, and walking birds")
            XCTAssertGreaterThan(prehistoricCount, 8, "\(label) should include dinosaurs and pterodactyls")

            for species in WildlifeSpecies.allCases {
                let list = wildlife.instances[species] ?? []
                var prevDist: Float = -Float.greatestFiniteMagnitude
                for inst in list {
                    let d = inst.motionParams.w
                    XCTAssertGreaterThanOrEqual(d, prevDist, "\(label) \(species) instances must be sorted by courseDistance")
                    prevDist = d
                    XCTAssertGreaterThan(inst.behaviorParams.x, 0.0, "densityThreshold must be > 0 so density=0 hides all wildlife")
                    XCTAssertLessThanOrEqual(inst.behaviorParams.x, 1.0, "densityThreshold must be <= 1")
                    XCTAssertEqual(inst.behaviorParams.w > 0.5, species.isPrehistoric)
                }
            }
        }

        // Alpine High bridges should host roosted mountain ravens on stone piers!
        XCTAssertGreaterThanOrEqual(alpineData.wildlife.instances[.roostedBird]?.count ?? 0, 4)
        // Alpine High tarns & meadows should host towering Brachiosaurus encounters
        XCTAssertGreaterThanOrEqual(alpineData.wildlife.instances[.brachiosaurus]?.count ?? 0, 2)
    }

    @MainActor
    func testAutoPauseCoastToStopUnclipAndWorldStaysAlive() {
        // 1. Live Bluetooth auto-pause when pedaling stops + auto-resume on pedaling + visualClock keeps ticking!
        let engine = RideEngine(workout: .arcadeShowcase)
        engine.trainerMode = .bluetooth
        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 185, cadenceRPM: 88, heartRateBPM: 140, timestamp: Date()))
        engine.advanceClock(dt: 1.0)
        XCTAssertFalse(engine.isAutoPaused)
        let elapsedBeforeStop = engine.elapsed
        XCTAssertGreaterThan(elapsedBeforeStop, 0.5)

        // Rider stops pedaling -> coasts smoothly, then auto-pauses after ~2.2s
        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 0, cadenceRPM: 0, heartRateBPM: 132, timestamp: Date()))
        for _ in 0..<25 {
            engine.advanceClock(dt: 0.1)
        }
        XCTAssertTrue(engine.isAutoPaused, "Bluetooth ride should auto-pause after stopping pedaling")
        XCTAssertTrue(engine.isEffectivelyPaused)
        XCTAssertEqual(engine.currentSpeedKmh, 0.0, accuracy: 0.01)

        // While paused, elapsed freezes, speed is 0, AND visualTime keeps advancing so the world stays alive!
        let frozenElapsed = engine.elapsed
        let snap1 = engine.makeRenderSnapshot(frameDelta: 0.05)
        engine.advanceClock(dt: 0.25)
        let snap2 = engine.makeRenderSnapshot(frameDelta: 0.05)
        XCTAssertEqual(engine.elapsed, frozenElapsed, accuracy: 1e-6)
        XCTAssertTrue(snap2.isPaused)
        XCTAssertEqual(snap2.speedMS, 0.0, accuracy: 1e-6)
        XCTAssertGreaterThan(snap2.visualTime, snap1.visualTime, "World visualTime must keep advancing while paused")

        // Rider resumes pedaling -> auto-resumes immediately!
        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 170, cadenceRPM: 82, heartRateBPM: 135, timestamp: Date()))
        engine.advanceClock(dt: 0.25)
        XCTAssertFalse(engine.isAutoPaused, "Resuming pedaling should clear auto-pause immediately")
        XCTAssertGreaterThan(engine.elapsed, frozenElapsed)

        // 2. RiderAnimator smoothly unclips right foot, straightens curve lean, tilts gently onto foot, and re-clips!
        let animator = RiderAnimator()
        var pose = RiderPoseState()
        for _ in 0..<30 {
            pose = animator.step(dt: 0.05, cadenceRPM: 88, speedMS: 12.0, curvature: 1.0 / 120.0, powerFraction: 0.85, isPaused: false, visualTime: 1.0)
        }
        XCTAssertLessThan(pose.unclipAmount, 0.02)
        XCTAssertGreaterThan(pose.curveLean, 0.08)

        // Pause -> smoothly unclips (unclipAmount -> 1), curveLean straightens to 0, resting unclipLean engages!
        for i in 0..<45 {
            pose = animator.step(dt: 0.05, cadenceRPM: 0, speedMS: 0.0, curvature: 1.0 / 120.0, powerFraction: 0.0, isPaused: true, visualTime: 2.0 + Float(i) * 0.05)
        }
        XCTAssertGreaterThan(pose.unclipAmount, 0.98)
        XCTAssertEqual(pose.curveLean, 0.0, accuracy: 0.005)
        XCTAssertGreaterThan(pose.unclipLean, 0.08)

        // Verify unclipped rider mesh builds finite geometry and reaches road contact cleanly
        var unclippedVerts: [RideVertex] = []
        RiderMeshBuilder.build(pose: pose, into: &unclippedVerts)
        XCTAssertGreaterThan(unclippedVerts.count, 5000)
        let minY = unclippedVerts.map(\.position.y).min() ?? 99
        XCTAssertGreaterThan(minY, -0.05)
        XCTAssertLessThan(minY, 0.05)
    }

    func testSectionRoadSignMetadataFormattingAndMesh() {
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        XCTAssertGreaterThanOrEqual(course.gates.count, 5)

        // Verify steady interval gate formats single wattage & clean mm:ss duration
        guard let steadyGate = course.gates.first(where: { !$0.isFinish && !$0.isRamp }) else {
            return XCTFail("Expected a steady section gate in arcadeShowcase")
        }
        XCTAssertFalse(steadyGate.isRamp)
        XCTAssertEqual(steadyGate.formattedSignPower(ftp: 260, intensityBias: 1.0), "\(steadyGate.nextPowerWatts(ftp: 260).start)W")
        XCTAssertTrue(steadyGate.formattedSignDuration.contains(":"))

        // Verify power ramp gate formats start->end wattage + time
        guard let rampGate = course.gates.first(where: { $0.isRamp }) else {
            return XCTFail("Expected a power ramp gate in arcadeShowcase (Cooldown Glide)")
        }
        XCTAssertTrue(rampGate.isRamp)
        let rampText = rampGate.formattedSignPower(ftp: 260, intensityBias: 1.0)
        XCTAssertTrue(rampText.contains("→"), "Ramp sign should display start→end wattage, got \(rampText)")
        XCTAssertEqual(rampGate.formattedSignDuration, "1:15")

        // Verify Finish gate
        guard let finishGate = course.gates.last else {
            return XCTFail("Expected finish gate")
        }
        XCTAssertTrue(finishGate.isFinish)
        XCTAssertEqual(finishGate.formattedSignPower(ftp: 260), "FINISH")

        // Verify 3D sign mesh builds valid finite geometry with both metallic frame & textured sign face quads
        let mesh = SectionSignBuilder.buildMesh(gates: course.gates)
        XCTAssertEqual(mesh.gateCount, course.gates.count)
        XCTAssertEqual(mesh.vertices.count % 3, 0)
        XCTAssertGreaterThan(mesh.vertices.count, course.gates.count * 100)
        let faceVerts = mesh.vertices.filter { $0.extra.y > 0.5 }
        XCTAssertEqual(faceVerts.count, course.gates.count * 6, "Each gate should emit one 6-vertex textured front sign face")
        for v in mesh.vertices {
            XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
            XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
        }
    }

    @MainActor
    func testContinuedRidingPastWorkoutFinishAtFinalERGTarget() {
        let shortWorkout = Workout(
            name: "Short Finish Test",
            intervals: [
                WorkoutInterval(name: "Effort", duration: 15, startPowerFraction: 0.90),
                WorkoutInterval(name: "Cooldown", duration: 15, startPowerFraction: 0.55, endPowerFraction: 0.40)
            ]
        )
        let engine = RideEngine(workout: shortWorkout)
        engine.ftp = 250
        engine.intensityBias = 1.0
        engine.continueAfterWorkout = true

        // Ride right up to and well past the 30-second finish line!
        let expectedFinalWatts = (0.40 * 250.0).rounded() // 100 W
        for _ in 0..<250 { // 50 seconds total (20 seconds past finish!)
            engine.advanceClock(dt: 0.2)
        }

        XCTAssertTrue(engine.isPlaying, "Ride should keep playing past workout end when continueAfterWorkout is enabled")
        XCTAssertTrue(engine.isExtendedRide)
        XCTAssertEqual(engine.elapsed, 50.0, accuracy: 0.25)
        XCTAssertEqual(engine.extendedRideDuration, 20.0, accuracy: 0.25)
        XCTAssertEqual(engine.targetWatts, expectedFinalWatts, accuracy: 0.5, "Should hold exact final ERG target (100W)")
        XCTAssertEqual(engine.currentIntervalName, "Extended Ride")
        XCTAssertGreaterThan(engine.currentSpeedKmh, 15.0)
        XCTAssertGreaterThan(engine.currentDistanceMeters, engine.course.workoutEndDistance)

        // Adjusting ERG intensity bias during extended ride still scales the held final ERG target live!
        engine.adjustIntensity(delta: 0.10)
        XCTAssertEqual(engine.targetWatts, (expectedFinalWatts * 1.10).rounded(), accuracy: 0.5)

        // Verify course sampling continues smoothly even far past the post-finish extension (endless loop safety!)
        let farSample = engine.course.sampleForRide(atElapsed: shortWorkout.totalDuration + 900.0)
        XCTAssertTrue(farSample.position.x.isFinite && farSample.position.y.isFinite && farSample.position.z.isFinite)

        // When continueAfterWorkout is turned off, crossing finish stops the workout cleanly
        let stopEngine = RideEngine(workout: shortWorkout)
        stopEngine.continueAfterWorkout = false
        for _ in 0..<180 { // 36 seconds
            stopEngine.advanceClock(dt: 0.2)
        }
        XCTAssertFalse(stopEngine.isPlaying)
        XCTAssertEqual(stopEngine.elapsed, shortWorkout.totalDuration, accuracy: 0.01)
    }

    @MainActor
    func testPerSpeciesWildlifeDensitySettingsAndCategoryControls() throws {
        var settings = WildlifeDensitySettings.default
        settings[.stag] = 0.80
        settings[.bear] = 0.80
        settings[.pterodactyl] = 0.10
        settings[.triceratops] = 0.0

        XCTAssertEqual(settings[.stag], 0.80, accuracy: 1e-6)
        XCTAssertEqual(settings[.bear], 0.80, accuracy: 1e-6)
        XCTAssertEqual(settings[.pterodactyl], 0.10, accuracy: 1e-6)
        XCTAssertEqual(settings[.triceratops], 0.0, accuracy: 1e-6)
        XCTAssertTrue(settings.isCategoryEnabled(.prehistoric))

        // Category toggle disables all prehistoric without affecting mammals or birds
        settings.setCategory(.prehistoric, to: 0.0)
        XCTAssertFalse(settings.isCategoryEnabled(.prehistoric))
        XCTAssertEqual(settings[.brachiosaurus], 0.0, accuracy: 1e-6)
        XCTAssertEqual(settings[.pterodactyl], 0.0, accuracy: 1e-6)
        XCTAssertEqual(settings[.stag], 0.80, accuracy: 1e-6)
        XCTAssertEqual(settings[.bear], 0.80, accuracy: 1e-6)

        // JSON persistence round-trip preserves exact per-species values
        let encoded = try JSONEncoder().encode(settings)
        let decoded = try JSONDecoder().decode(WildlifeDensitySettings.self, from: encoded)
        XCTAssertEqual(decoded, settings)

        // Engine snapshot forwards exact per-species map
        let engine = RideEngine(workout: .arcadeShowcase)
        engine.wildlifeDensities = settings
        let snap = engine.makeRenderSnapshot(frameDelta: 0.016)
        XCTAssertEqual(snap.wildlifeDensities[.stag], 0.80, accuracy: 1e-6)
        XCTAssertEqual(snap.wildlifeDensities[.pterodactyl], 0.0, accuracy: 1e-6)
    }

    @MainActor
    func testSoftERGLocationProgressionSpeedAndGuardrail() {
        let savedMode = UserDefaults.standard.object(forKey: "ride.ergControlMode")
        defer {
            if let savedMode {
                UserDefaults.standard.set(savedMode, forKey: "ride.ergControlMode")
            } else {
                UserDefaults.standard.removeObject(forKey: "ride.ergControlMode")
            }
        }

        // 1. Speed physics: punching on a steep climb scales faster than flat; soft-pedaling slows honestly
        let climbNominal = 6.2
        let climbPunch = RideEngine.computeSoftErgSpeedMS(nominalSpeed: climbNominal, grade: 0.08, actualWatts: 351, targetWatts: 260)
        let climbSoft = RideEngine.computeSoftErgSpeedMS(nominalSpeed: climbNominal, grade: 0.08, actualWatts: 182, targetWatts: 260)
        let flatPunch = RideEngine.computeSoftErgSpeedMS(nominalSpeed: 10.0, grade: 0.0, actualWatts: 351, targetWatts: 260)
        XCTAssertGreaterThan(climbPunch / climbNominal, 1.25, "Punching +35% on an 8% climb should markedly increase speed")
        XCTAssertLessThan(climbSoft / climbNominal, 0.78, "Soft-pedaling -30% on an 8% climb should slow climbing speed")
        XCTAssertGreaterThan(climbPunch / climbNominal, flatPunch / 10.0, "Gravity-dominated climb should reward power surges more linearly than aero-limited flat")

        // 2. Location-based intervals: punching reaches the crest & next interval SOONER; soft-pedaling takes LONGER!
        let hillWorkout = Workout(
            name: "Soft-ERG Hill Test",
            intervals: [
                WorkoutInterval(name: "Threshold Climb", duration: 30, startPowerFraction: 1.00),
                WorkoutInterval(name: "Summit Recovery", duration: 30, startPowerFraction: 0.50)
            ]
        )

        func timeToReachSecondInterval(effortMultiplier: Double) -> TimeInterval {
            let eng = RideEngine(workout: hillWorkout)
            eng.ftp = 260
            eng.intensityBias = 1.0
            eng.ergControlMode = .softERG
            eng.simulatedEffortMultiplier = effortMultiplier
            // Feed live telemetry matching the desired rider effort
            let targetW = eng.targetWatts
            for _ in 0..<600 { // up to 60s
                eng.injectTelemetryForTesting(TrainerTelemetry(watts: targetW * effortMultiplier, cadenceRPM: 90, heartRateBPM: 155, timestamp: Date()))
                eng.advanceClock(dt: 0.1)
                if eng.currentIntervalIndex >= 1 {
                    return eng.elapsed
                }
            }
            return eng.elapsed
        }

        let tPunch = timeToReachSecondInterval(effortMultiplier: 1.45)
        let tSteady = timeToReachSecondInterval(effortMultiplier: 1.00)
        let tSoft = timeToReachSecondInterval(effortMultiplier: 0.65)
        XCTAssertLessThan(tPunch, tSteady - 4.0, "Punching +45% should crest the climb significantly sooner (\(tPunch)s vs \(tSteady)s)")
        XCTAssertGreaterThan(tSoft, tSteady + 5.0, "Soft-pedaling -35% should take longer to reach the crest (\(tSoft)s vs \(tSteady)s)")

        // 3. Slow outer-loop Soft-ERG guardrail: quiet inside ±5% deadband, gently nudges outside
        let guardEngine = RideEngine(workout: hillWorkout)
        guardEngine.ftp = 260
        guardEngine.ergControlMode = .softERG
        for _ in 0..<80 {
            guardEngine.injectTelemetryForTesting(TrainerTelemetry(watts: 266, cadenceRPM: 90, heartRateBPM: 150, timestamp: Date()))
            guardEngine.advanceClock(dt: 0.25)
        }
        XCTAssertEqual(guardEngine.softErgGradeOffsetPercent, 0.0, accuracy: 0.05, "Within ±5% deadband guardrail should stay neutral")

        let underEngine = RideEngine(workout: hillWorkout)
        underEngine.ftp = 260
        underEngine.ergControlMode = .softERG
        for _ in 0..<80 {
            underEngine.injectTelemetryForTesting(TrainerTelemetry(watts: 195, cadenceRPM: 82, heartRateBPM: 138, timestamp: Date()))
            underEngine.advanceClock(dt: 0.25)
        }
        XCTAssertGreaterThan(underEngine.softErgGradeOffsetPercent, 0.4, "Sustained under-target riding should gently add resistance nudge")
        XCTAssertLessThanOrEqual(underEngine.softErgGradeOffsetPercent, 3.5, "Guardrail nudge must remain bounded")

        // 4. CourseSegment distance-based ramp interpolation & sign distance formatting
        let rampWorkout = Workout(
            name: "Ramp Segment",
            intervals: [WorkoutInterval(name: "Ramp", duration: 60, startPowerFraction: 0.60, endPowerFraction: 1.00)]
        )
        let rampCourse = CourseGenerator.generate(from: rampWorkout)
        XCTAssertEqual(rampCourse.segments.count, 1)
        let seg = rampCourse.segments[0]
        XCTAssertEqual(seg.targetPowerFraction(atDistance: seg.startDistance), 0.60, accuracy: 0.01)
        XCTAssertEqual(seg.targetPowerFraction(atDistance: (seg.startDistance + seg.endDistance) * 0.5), 0.80, accuracy: 0.02)
        XCTAssertEqual(seg.targetPowerFraction(atDistance: seg.endDistance), 1.00, accuracy: 0.01)
        XCTAssertFalse(rampCourse.gates.isEmpty)
        XCTAssertEqual(rampCourse.gates[0].formattedSignDistance, "WORKOUT COMPLETE")

        let showcaseCourse = CourseGenerator.generate(from: Workout.arcadeShowcase)
        guard let firstIntervalGate = showcaseCourse.gates.first(where: { !$0.isFinish }) else {
            return XCTFail("Expected non-finish gate in arcadeShowcase")
        }
        XCTAssertGreaterThan(firstIntervalGate.nextSegmentDistance, 50.0)
        XCTAssertTrue(firstIntervalGate.formattedSignDistance.contains("m") || firstIntervalGate.formattedSignDistance.contains("km"))
    }

    func testAutoGearSoftErgSingleSpeedShiftCalibrationAndPunchImmunity() {
        // 1. Feed-forward auto-gearing shifts resistance immediately across intervals without physical shifting
        let gradeRecovery = AutoGearSoftErgController.solveBaseGradePercent(
            targetWatts: 130, preferredCadenceRPM: 88, drivetrainScale: 1.0
        )
        let gradeThreshold = AutoGearSoftErgController.solveBaseGradePercent(
            targetWatts: 260, preferredCadenceRPM: 88, drivetrainScale: 1.0
        )
        let gradeAnaerobic = AutoGearSoftErgController.solveBaseGradePercent(
            targetWatts: 340, preferredCadenceRPM: 88, drivetrainScale: 1.0
        )
        XCTAssertLessThan(gradeRecovery, gradeThreshold - 4.0)
        XCTAssertLessThan(gradeThreshold, gradeAnaerobic - 2.5)

        // Higher preferred cadence requests a lighter simulated grade for the same target watts
        let gradeHighCad = AutoGearSoftErgController.solveBaseGradePercent(
            targetWatts: 260, preferredCadenceRPM: 96, drivetrainScale: 1.0
        )
        let gradeLowCad = AutoGearSoftErgController.solveBaseGradePercent(
            targetWatts: 260, preferredCadenceRPM: 78, drivetrainScale: 1.0
        )
        XCTAssertLessThan(gradeHighCad, gradeThreshold)
        XCTAssertGreaterThan(gradeLowCad, gradeThreshold)

        // 2. Chainring auto-calibration: simulate a smaller 34T chainring on a Zwift Cog (trueScale = 0.70)
        //    riding steadily at 88 RPM -> controller learns 0.70 automatically and lands right on 260 W!
        var controller = AutoGearSoftErgController(preferredCadenceRPM: 88.0, drivetrainScale: 1.0)
        controller.resetForSegment(targetWatts: 260.0)
        let trueBikeScale = 0.70
        for _ in 0..<120 { // 30 seconds
            let simulatedBikeWatts = AutoGearSoftErgController.predictedWatts(
                gradePercent: controller.commandedGradePercent,
                cadenceRPM: 88.0,
                drivetrainScale: trueBikeScale
            )
            controller.step(
                targetWatts: 260.0,
                actualWatts: simulatedBikeWatts,
                actualCadenceRPM: 88.0,
                dt: 0.25,
                allowDrivetrainLearning: true
            )
        }
        XCTAssertEqual(controller.drivetrainScale, trueBikeScale, accuracy: 0.04, "Should auto-learn smaller Zwift Cog chainring")
        let settledWatts = AutoGearSoftErgController.predictedWatts(
            gradePercent: controller.commandedGradePercent,
            cadenceRPM: 88.0,
            drivetrainScale: trueBikeScale
        )
        XCTAssertEqual(settledWatts, 260.0, accuracy: 8.0, "Auto-geared grade should converge to target watts at 88 RPM")

        // 3. Punch immunity: rider spins up from 88 -> 104 RPM for a 6-second summit attack!
        //    Power surges well above 320W, AND drivetrainScale does NOT get fooled or fight the punch!
        let scaleBeforePunch = controller.drivetrainScale
        let gradeBeforePunch = controller.commandedGradePercent
        var peakPunchWatts = 0.0
        for _ in 0..<24 { // 6 seconds at 104 RPM
            let punchWatts = AutoGearSoftErgController.predictedWatts(
                gradePercent: controller.commandedGradePercent,
                cadenceRPM: 104.0,
                drivetrainScale: trueBikeScale
            )
            peakPunchWatts = max(peakPunchWatts, punchWatts)
            controller.step(
                targetWatts: 260.0,
                actualWatts: punchWatts,
                actualCadenceRPM: 104.0,
                dt: 0.25,
                allowDrivetrainLearning: true
            )
        }
        XCTAssertGreaterThan(peakPunchWatts, 325.0, "Spinning up to 104 RPM should produce an immediate power surge")
        XCTAssertEqual(controller.drivetrainScale, scaleBeforePunch, accuracy: 0.02, "Cadence surge must NOT corrupt drivetrain calibration")
        XCTAssertGreaterThan(controller.commandedGradePercent, gradeBeforePunch - 0.6, "Controller must not yank resistance away during a 6s summit punch")
    }
}
