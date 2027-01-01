import XCTest
import Metal
import MetalKit
import ModelIO
import ImageIO
import UniformTypeIdentifiers
import simd
@testable import Ride
@testable import RideWorld

final class RideTests: XCTestCase {
    private func makeIsolatedDefaults() -> UserDefaults {
        let suite = "com.ride.tests.ride.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
        }
        return defaults
    }

    private func makeIsolatedTempDirectory(_ label: String = "ride-tests") -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(label)-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: dir)
        }
        return dir
    }

    @MainActor
    private func makeIsolatedEngine(
        workout: Workout = .arcadeShowcase,
        loadPersistedCustomJersey: Bool = false,
        activityRecorder: ActivityRecorder? = nil,
        bluetoothTrainer: BluetoothFTMSTrainer? = nil,
        startPlaying: Bool = true,
        persistTrainerMode: Bool = false,
        userDefaults: UserDefaults? = nil,
        appSupportDirectory: URL? = nil,
        audioCueHandler: ((IntervalAudioCue) -> Void)? = nil
    ) -> RideEngine {
        let defaults = userDefaults ?? makeIsolatedDefaults()
        let tempRoot = makeIsolatedTempDirectory("ride-engine-test")
        let recorder = activityRecorder ?? ActivityRecorder(
            activitiesDirectory: tempRoot.appendingPathComponent("Activities", isDirectory: true),
            iCloudMirrorDirectory: nil
        )
        let appSupport = appSupportDirectory ?? tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        return RideEngine(
            workout: workout,
            loadPersistedCustomJersey: loadPersistedCustomJersey,
            activityRecorder: recorder,
            bluetoothTrainer: bluetoothTrainer,
            startPlaying: startPlaying,
            persistTrainerMode: persistTrainerMode,
            userDefaults: defaults,
            appSupportDirectory: appSupport,
            audioCueHandler: audioCueHandler
        )
    }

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
        // Seated at or above default standing threshold (60 RPM)
        XCTAssertLessThan(pose.standAmount, 0.05)

        // 2. Slow grinding cadence (< threshold) smoothly transitions to standing out of saddle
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

        // 4. Spinning back up >= threshold returns to seated
        for _ in 0..<40 {
            pose = animator.step(dt: 0.05, cadenceRPM: 82.0, speedMS: 10.0, curvature: 0.0, powerFraction: 0.80, isPaused: false)
        }
        XCTAssertLessThan(pose.standAmount, 0.05)

        // 5. Configurable standing cadence threshold controls both step() and snapPose()
        let customAnimator = RiderAnimator()
        var customPose = RiderPoseState()
        for _ in 0..<40 {
            customPose = customAnimator.step(
                dt: 0.05,
                cadenceRPM: 55.0,
                speedMS: 9.0,
                curvature: 0.0,
                powerFraction: 0.95,
                isPaused: false,
                standingCadenceThresholdRPM: 60.0
            )
        }
        XCTAssertGreaterThan(customPose.standAmount, 0.95, "55 RPM should stand when threshold is 60 RPM")
        for _ in 0..<40 {
            customPose = customAnimator.step(
                dt: 0.05,
                cadenceRPM: 55.0,
                speedMS: 9.0,
                curvature: 0.0,
                powerFraction: 0.95,
                isPaused: false,
                standingCadenceThresholdRPM: 50.0
            )
        }
        XCTAssertLessThan(customPose.standAmount, 0.05, "55 RPM should remain seated when threshold is lowered to 50 RPM")
        XCTAssertEqual(
            RiderAnimator.snapPose(cadenceRPM: 65.0, speedMS: 9.0, curvature: 0.0, powerFraction: 1.0, standingCadenceThresholdRPM: 70.0).standAmount,
            1.0,
            accuracy: 0.001
        )
        XCTAssertEqual(
            RiderAnimator.snapPose(cadenceRPM: 65.0, speedMS: 9.0, curvature: 0.0, powerFraction: 1.0, standingCadenceThresholdRPM: 60.0).standAmount,
            0.0,
            accuracy: 0.001
        )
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

        let worldWaterCount = data.worldVertices.filter { abs($0.extra.x - RideMaterialID.water.rawValue) < 0.1 }.count
        XCTAssertEqual(worldWaterCount, 0, "Water should live in dedicated indexed waterMesh (skipped by shadow pass)")
        XCTAssertGreaterThan(data.waterMesh.vertices.count, 40, "NatureCourseData waterMesh should include river & creek water ribbons")
        XCTAssertGreaterThan(data.waterMesh.indices.count, 120)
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
        let worldWaterCount = data.worldVertices.filter { abs($0.extra.x - RideMaterialID.water.rawValue) < 0.1 }.count
        let bollardCount = data.worldVertices.filter { abs($0.extra.x - RideMaterialID.propBollard.rawValue) < 0.1 }.count
        XCTAssertGreaterThan(bridgeCount, 400, "Should emit stone-arch bridge masonry geometry")
        XCTAssertEqual(worldWaterCount, 0, "Alpine High water should live in dedicated indexed waterMesh")
        XCTAssertGreaterThan(data.waterMesh.vertices.count, 400, "Should emit indexed crossing meltwater streams and glacial tarns")
        XCTAssertGreaterThan(data.waterMesh.indices.count, 1200)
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

        // 1b. Brachiosaurus archetype must have articulated walking front (±1) & rear (±3) legs with sculpted mid-leg knee rings
        if let brachVerts = arch.meshes[.brachiosaurus] {
            let frontLeft  = brachVerts.filter { abs($0.uv.x - 1.0) < 0.05 && $0.uv.y > 0.8 }.count
            let frontRight = brachVerts.filter { abs($0.uv.x + 1.0) < 0.05 && $0.uv.y > 0.8 }.count
            let rearLeft   = brachVerts.filter { abs($0.uv.x - 3.0) < 0.05 && $0.uv.y > 0.8 }.count
            let rearRight  = brachVerts.filter { abs($0.uv.x + 3.0) < 0.05 && $0.uv.y > 0.8 }.count
            let frontKnees = brachVerts.filter { abs(abs($0.uv.x) - 1.0) < 0.05 && $0.uv.y >= 0.38 && $0.uv.y <= 0.62 }.count
            let rearKnees  = brachVerts.filter { abs(abs($0.uv.x) - 3.0) < 0.05 && $0.uv.y >= 0.38 && $0.uv.y <= 0.62 }.count
            XCTAssertGreaterThan(frontLeft, 15, "Brachiosaurus left front leg must be rigged for walking")
            XCTAssertGreaterThan(frontRight, 15, "Brachiosaurus right front leg must be rigged for walking")
            XCTAssertGreaterThan(rearLeft, 15, "Brachiosaurus left rear leg must be rigged for walking")
            XCTAssertGreaterThan(rearRight, 15, "Brachiosaurus right rear leg must be rigged for walking")
            XCTAssertGreaterThan(frontKnees, 40, "Brachiosaurus front legs must include dense knee rings for 2-bone elephant IK")
            XCTAssertGreaterThan(rearKnees, 40, "Brachiosaurus rear legs must include dense knee rings for 2-bone elephant IK")
        }
        XCTAssertTrue(RideShaders.source.contains("applyTwoBoneLegIK"), "Wildlife shader must implement 2-bone analytical leg IK")
        XCTAssertTrue(RideShaders.source.contains("evalElephantStepCycle"), "Wildlife shader must implement elephantine duty-factored step cycle")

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
                    XCTAssertTrue(inst.motionParams.x.isFinite && inst.motionParams.y.isFinite && inst.motionParams.z.isFinite && d.isFinite)
                    XCTAssertGreaterThanOrEqual(inst.motionParams.y, 0.0)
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
        // Alpine High & Forest Valley should host towering Brachiosaurus encounters including walking individuals!
        let alpineBrachs = alpineData.wildlife.instances[.brachiosaurus] ?? []
        let forestBrachs = forestData.wildlife.instances[.brachiosaurus] ?? []
        XCTAssertGreaterThanOrEqual(alpineBrachs.count, 2)
        XCTAssertGreaterThanOrEqual(alpineBrachs.filter { $0.motionParams.y > 1.0 }.count, 1, "Alpine High should include contour-walking Brachiosaurus")
        XCTAssertGreaterThanOrEqual(forestBrachs.filter { $0.motionParams.y > 1.0 }.count, 1, "Forest Valley should include contour-walking Brachiosaurus")

        // 3. Walking ground wildlife terrain-following circuit waypoints must stay safely clear of the road centerline!
        let groundWalkSpecies: [WildlifeSpecies] = [.stag, .ibex, .bear, .walkingBird, .triceratops, .brachiosaurus]
        for species in groundWalkSpecies {
            let minRoadClearance: Float = (species == .brachiosaurus) ? 10.0 : ((species == .triceratops) ? 7.5 : 4.5)
            let plans = alpineData.wildlife.walkerPlans[species] ?? []
            var prevPlanDist: Float = -Float.greatestFiniteMagnitude
            for plan in plans {
                XCTAssertGreaterThanOrEqual(plan.courseDistance, prevPlanDist, "\(species) walkerPlans must be sorted by courseDistance")
                prevPlanDist = plan.courseDistance
                guard plan.isWalking else { continue }
                for wp in plan.waypoints {
                    let sRoad = course.sample(atDistance: Double(wp.courseDistance))
                    let roadXZ = SIMD2<Float>(sRoad.position.x, sRoad.position.z)
                    let wpXZ = SIMD2<Float>(wp.position.x, wp.position.z)
                    let roadDist = simd_distance(wpXZ, roadXZ)
                    XCTAssertGreaterThan(roadDist, minRoadClearance, "\(species) walking waypoint came within \(roadDist)m of road centerline")
                }
            }
        }

        // 4. Shader channel-dispatch safety: standing neck/tail branches must bound |chan| < 2.5 so rear legs (±3) stay planted!
        XCTAssertTrue(RideShaders.source.contains("chan > 1.5 && chan < 2.5"), "Neck animation must exclude rear leg channel +3")
        XCTAssertTrue(RideShaders.source.contains("chan < -1.5 && chan > -2.5"), "Tail animation must exclude rear leg channel -3")
    }

    func testShaderFilesAllLoadAndAMissingOneIsNamed() throws {
        let bundled = RideShaders.bundledDirectory()
        let onDisk = try FileManager.default.contentsOfDirectory(atPath: bundled.path).filter { $0.hasSuffix(".metal") }
        XCTAssertEqual(onDisk.sorted(), RideShaders.fileNames.sorted(), "Every shader file must be listed in RideShaders.fileNames, and vice versa")
        XCTAssertEqual(try RideShaders.load(from: bundled), RideShaders.source)

        let incomplete = makeIsolatedTempDirectory("ride-shaders")
        try FileManager.default.copyItem(at: bundled, to: incomplete)
        try FileManager.default.removeItem(at: incomplete.appendingPathComponent("Water.metal"))
        XCTAssertThrowsError(try RideShaders.load(from: incomplete)) { error in
            XCTAssertTrue(error.localizedDescription.contains("Water.metal"), error.localizedDescription)
            XCTAssertTrue(error.localizedDescription.contains(incomplete.path), error.localizedDescription)
        }
    }

    func testMetalShadersCompileCleanly() throws {
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let library = try device.makeLibrary(source: RideShaders.source, options: nil)
        XCTAssertNotNil(library.makeFunction(name: "skyVertex"))
        XCTAssertNotNil(library.makeFunction(name: "skyFragment"))
        XCTAssertNotNil(library.makeFunction(name: "worldVertex"))
        XCTAssertNotNil(library.makeFunction(name: "worldFragment"))
        XCTAssertNotNil(library.makeFunction(name: "natureVertex"))
        XCTAssertNotNil(library.makeFunction(name: "natureFragment"))
        XCTAssertNotNil(library.makeFunction(name: "wildlifeVertex"))
        XCTAssertNotNil(library.makeFunction(name: "wildlifeFragment"))
        XCTAssertNotNil(library.makeFunction(name: "shadowWildlifeVertex"))
        XCTAssertNotNil(library.makeFunction(name: "sectionSignVertex"))
        XCTAssertNotNil(library.makeFunction(name: "sectionSignFragment"))
        XCTAssertNotNil(library.makeFunction(name: "postProcessVertex"))
        XCTAssertNotNil(library.makeFunction(name: "bloomPrefilterFragment"))
        XCTAssertNotNil(library.makeFunction(name: "bloomDownsampleFragment"))
        XCTAssertNotNil(library.makeFunction(name: "bloomUpsampleFragment"))
        XCTAssertNotNil(library.makeFunction(name: "tonemapFragment"))
        XCTAssertNotNil(library.makeFunction(name: "pbrStaticVertex"))
        XCTAssertNotNil(library.makeFunction(name: "pbrNatureVertex"))
        XCTAssertNotNil(library.makeFunction(name: "pbrWildlifeVertex"))
        XCTAssertNotNil(library.makeFunction(name: "pbrAssetFragment"))
        XCTAssertNotNil(library.makeFunction(name: "shadowPBRStaticVertex"))
        XCTAssertNotNil(library.makeFunction(name: "shadowPBRNatureVertex"))
        XCTAssertNotNil(library.makeFunction(name: "shadowPBRWildlifeVertex"))
        XCTAssertNotNil(library.makeFunction(name: "shadowPBRAssetMaskFragment"))
    }

    @MainActor
    func testHDRBloomTonemapRendererProducesValidSnapshot() throws {
        // Verify exact 16-byte Swift <-> MSL uniform struct layout contract
        XCTAssertEqual(MemoryLayout<BloomParams>.stride, 16)
        XCTAssertEqual(MemoryLayout<TonemapParams>.stride, 16)

        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        guard let renderer = MetalRideRenderer(loadCustomAssets: false) else {
            XCTFail("MetalRideRenderer failed to initialize HDR + Bloom + ACES pipelines")
            return
        }
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        for style in [VisualStyle.alpineHigh, VisualStyle.forestValley] {
            let snap = RideRenderSnapshot(
                elapsed: 120.0,
                distance: 450.0,
                physicalElevation: 12.0,
                grade: 0.04,
                speedMS: 9.5,
                targetWatts: 200.0,
                actualWatts: 200.0,
                ftp: 250.0,
                cadenceRPM: 86.0,
                zone: .tempo,
                style: style,
                isPaused: false,
                visualTime: 120.0,
                wildlifeDensities: .default,
                sectionMarkerStyle: .roadSign,
                ergControlMode: .strictERG,
                intensityBias: 1.0
            )
            let image = renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180)
            XCTAssertNotNil(image, "HDR snapshot should render cleanly for \(style.title)")
            guard let tiff = image?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else {
                XCTFail("Failed to decode rendered snapshot bitmap for \(style.title)")
                continue
            }
            // Verify non-blank scene with real tonal range (sky + ground + midtones)
            var sumLuma = 0.0
            var minLuma = 1.0
            var maxLuma = 0.0
            let sampleStep = 8
            var samples = 0
            for y in stride(from: 0, to: rep.pixelsHigh, by: sampleStep) {
                for x in stride(from: 0, to: rep.pixelsWide, by: sampleStep) {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                        let l = 0.2126 * Double(c.redComponent) + 0.7152 * Double(c.greenComponent) + 0.0722 * Double(c.blueComponent)
                        sumLuma += l
                        minLuma = min(minLuma, l)
                        maxLuma = max(maxLuma, l)
                        samples += 1
                    }
                }
            }
            let avgLuma = sumLuma / Double(max(1, samples))
            XCTAssertGreaterThan(avgLuma, 0.12, "\(style.title) HDR render should not be underexposed/black")
            XCTAssertLessThan(avgLuma, 0.90, "\(style.title) HDR render should not be blown out white")
            XCTAssertGreaterThan(maxLuma - minLuma, 0.35, "\(style.title) HDR render should exhibit healthy contrast")
        }

        // Measure full-res 1440x860 GPU frame time (warmed cache) and exercise tiny/odd resize dimensions
        let resizeSnap = RideRenderSnapshot(
            elapsed: 120.0, distance: 450.0, physicalElevation: 12.0, grade: 0.04, speedMS: 9.5,
            targetWatts: 200.0, actualWatts: 200.0, ftp: 250.0, cadenceRPM: 86.0, zone: .tempo,
            style: .alpineHigh, isPaused: false, visualTime: 120.0
        )
        _ = renderer.renderSnapshot(course: course, snapshot: resizeSnap, width: 1440, height: 860)
        _ = renderer.renderSnapshot(course: course, snapshot: resizeSnap, width: 1440, height: 860)
        let alpineMS = renderer.lastSnapshotGPUTimeMS
        let forestSnap = RideRenderSnapshot(
            elapsed: 120.0, distance: 450.0, physicalElevation: 12.0, grade: 0.04, speedMS: 9.5,
            targetWatts: 200.0, actualWatts: 200.0, ftp: 250.0, cadenceRPM: 86.0, zone: .tempo,
            style: .forestValley, isPaused: false, visualTime: 120.0
        )
        _ = renderer.renderSnapshot(course: course, snapshot: forestSnap, width: 1440, height: 860)
        _ = renderer.renderSnapshot(course: course, snapshot: forestSnap, width: 1440, height: 860)
        let forestMS = renderer.lastSnapshotGPUTimeMS
        print(String(format: "[GPU Benchmark 1440x860 3-Cascade CSM + HDR + Bloom] Alpine High: %.2f ms, Forest Valley: %.2f ms", alpineMS, forestMS))

        for (w, h) in [(1, 1), (2, 2), (321, 181)] {
            let resized = renderer.renderSnapshot(course: course, snapshot: resizeSnap, width: w, height: h)
            XCTAssertNotNil(resized, "HDR pipeline should handle \(w)x\(h) resize cleanly without crashing")
        }
    }

    func testCascadedShadowMapSpecsAndTexelSnapping() {
        // 1. Verify Swift <-> MSL layout: original 640B plus 272B river floor profile.
        XCTAssertEqual(MemoryLayout<RideUniforms>.stride, 912)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.shadowCascadeParams), 448)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.cameraPos), 464)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.wildlifeLegIK), 576)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.wildlifeGaitParams), 592)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.skyWorkoutParams), 608)
        XCTAssertEqual(MemoryLayout<RideUniforms>.offset(of: \.skyWeatherFront), 624)
        XCTAssertTrue(ShadowCascadeBuilder.usesDepthClamp, "Shadow passes must enable hardware depth clamping for tall up-sun peaks")

        // 2. Verify 3 cascades with strictly increasing extents, split distances, and caster reach covering full shadow throw!
        let specs = ShadowCascadeBuilder.specs
        XCTAssertEqual(specs.count, ShadowCascadeBuilder.cascadeCount)
        XCTAssertEqual(specs.count, 3)
        XCTAssertLessThan(specs[0].halfExtent, specs[1].halfExtent)
        XCTAssertLessThan(specs[1].halfExtent, specs[2].halfExtent)
        XCTAssertLessThan(specs[0].splitDist, specs[1].splitDist)
        XCTAssertLessThan(specs[1].splitDist, specs[2].splitDist)
        XCTAssertGreaterThanOrEqual(specs[2].splitDist, 400.0, "Far cascade should cover mountain & valley shadows beyond 400m")
        XCTAssertTrue(specs[0].includeFineCasters && specs[0].includeMediumCasters && specs[0].useAlphaCutoutTrees)
        XCTAssertFalse(specs[1].includeFineCasters)
        XCTAssertTrue(specs[1].includeMediumCasters && specs[1].useAlphaCutoutTrees)
        XCTAssertFalse(specs[2].includeFineCasters || specs[2].includeMediumCasters || specs[2].useAlphaCutoutTrees)

        // Worst-case horizontal shadow throw at lowest sun elevation (Forest Valley sunDir.y = 0.44 => cot ~ 2.04)
        let forestSun = simd_normalize(SIMD3<Float>(0.62, 0.44, -0.65))
        let alpineSun = simd_normalize(SIMD3<Float>(0.54, 0.56, -0.63))
        let maxCotElev = max(
            sqrt(1.0 - forestSun.y * forestSun.y) / forestSun.y,
            sqrt(1.0 - alpineSun.y * alpineSun.y) / alpineSun.y
        )
        let wallThrow100m = 100.0 * maxCotElev // ~204m
        let treeThrow30m  = 30.0  * maxCotElev // ~61m
        for (idx, spec) in specs.enumerated() {
            let receiverBehind = max(0.0, spec.halfExtent - spec.forwardOffset)
            let receiverAhead  = spec.forwardOffset + spec.halfExtent
            XCTAssertGreaterThanOrEqual(spec.terrainBehind, receiverBehind + wallThrow100m,
                "Cascade \(idx) terrainBehind must cover receiver range + 100m mountain shadow throw")
            XCTAssertGreaterThanOrEqual(spec.terrainAhead, receiverAhead + wallThrow100m,
                "Cascade \(idx) terrainAhead must cover receiver range + 100m mountain shadow throw")
            XCTAssertGreaterThanOrEqual(spec.treeBehind, receiverBehind + treeThrow30m,
                "Cascade \(idx) treeBehind must cover receiver range + 30m tree shadow throw")
            XCTAssertGreaterThanOrEqual(spec.treeAhead, receiverAhead + treeThrow30m,
                "Cascade \(idx) treeAhead must cover receiver range + 30m tree shadow throw")
        }

        // 3. Verify texel-snapping locks every fixed world point to an integer texel lattice near origin AND 10km out!
        let shadowMapSize = 2048
        let horizFwd = simd_normalize(SIMD3<Float>(0.2, 0.0, -0.98))
        for (label, riderBase, maxFracTol) in [
            ("near origin", SIMD3<Float>(0.0, 2.0, -10.0), Float(1e-3)),
            ("10km down course", SIMD3<Float>(1800.0, 120.0, -9800.0), Float(0.05))
        ] {
            let fixedWorldPt = SIMD4<Float>(riderBase + SIMD3<Float>(12.5, 2.2, -28.0), 1.0)
            for (idx, spec) in specs.enumerated() {
                let vpA = ShadowCascadeBuilder.buildLightVP(
                    spec: spec,
                    riderPosition: riderBase,
                    horizForward: horizFwd,
                    sunDir: alpineSun,
                    shadowMapSize: shadowMapSize
                )
                let focus = riderBase + horizFwd * spec.forwardOffset
                let focusClip = vpA * SIMD4<Float>(focus, 1.0)
                let focusNDC = SIMD3<Float>(focusClip.x, focusClip.y, focusClip.z) / focusClip.w
                XCTAssertLessThan(abs(focusNDC.x), 0.01, "Cascade \(idx) (\(label)) focus X should sit near center")
                XCTAssertLessThan(abs(focusNDC.y), 0.01, "Cascade \(idx) (\(label)) focus Y should sit near center")
                XCTAssertGreaterThan(focusNDC.z, 0.15)
                XCTAssertLessThan(focusNDC.z, 0.85)

                if idx == 0 {
                    let riderClip = vpA * SIMD4<Float>(riderBase, 1.0)
                    let riderNDC = SIMD3<Float>(riderClip.x, riderClip.y, riderClip.z) / riderClip.w
                    XCTAssertLessThan(abs(riderNDC.x), 0.90)
                    XCTAssertLessThan(abs(riderNDC.y), 0.90)
                    XCTAssertGreaterThan(riderNDC.z, 0.05)
                    XCTAssertLessThan(riderNDC.z, 0.95)
                }

                let clipA = vpA * fixedWorldPt
                let texCoordA = SIMD2<Float>(clipA.x * 0.5 + 0.5, 0.5 - clipA.y * 0.5) * Float(shadowMapSize)
                for delta: Float in [0.37, 1.83, 7.19] {
                    let vpB = ShadowCascadeBuilder.buildLightVP(
                        spec: spec,
                        riderPosition: riderBase + horizFwd * delta + SIMD3<Float>(delta * 0.4, delta * 0.1, 0),
                        horizForward: horizFwd,
                        sunDir: alpineSun,
                        shadowMapSize: shadowMapSize
                    )
                    let clipB = vpB * fixedWorldPt
                    let texCoordB = SIMD2<Float>(clipB.x * 0.5 + 0.5, 0.5 - clipB.y * 0.5) * Float(shadowMapSize)
                    let shift = texCoordB - texCoordA
                    let fracX = abs(shift.x - shift.x.rounded())
                    let fracY = abs(shift.y - shift.y.rounded())
                    XCTAssertLessThan(fracX, maxFracTol, "Cascade \(idx) (\(label)) X shift should stay texel-locked")
                    XCTAssertLessThan(fracY, maxFracTol, "Cascade \(idx) (\(label)) Y shift should stay texel-locked")
                }
            }
        }
    }

    @MainActor
    func testAutoPauseCoastToStopUnclipAndWorldStaysAlive() {
        // 1. Live Bluetooth auto-pause when pedaling stops + auto-resume on pedaling + visualClock keeps ticking!
        let engine = makeIsolatedEngine(workout: .arcadeShowcase)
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
        let engine = makeIsolatedEngine(workout: shortWorkout)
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
        let stopEngine = makeIsolatedEngine(workout: shortWorkout)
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
        let engine = makeIsolatedEngine(workout: .arcadeShowcase)
        engine.wildlifeDensities = settings
        let snap = engine.makeRenderSnapshot(frameDelta: 0.016)
        XCTAssertEqual(snap.wildlifeDensities[.stag], 0.80, accuracy: 1e-6)
        XCTAssertEqual(snap.wildlifeDensities[.pterodactyl], 0.0, accuracy: 1e-6)
    }

    @MainActor
    func testSoftERGLocationProgressionSpeedAndGuardrail() {
        // 1. Speed physics: punching on a steep climb scales faster than flat; soft-pedaling slows honestly
        let climbNominal = RideEngine.computeSoftErgSpeedMS(grade: 0.08, actualWatts: 260)
        let climbPunch = RideEngine.computeSoftErgSpeedMS(grade: 0.08, actualWatts: 351)
        let climbSoft = RideEngine.computeSoftErgSpeedMS(grade: 0.08, actualWatts: 182)
        let flatNominal = RideEngine.computeSoftErgSpeedMS(grade: 0.0, actualWatts: 260)
        let flatPunch = RideEngine.computeSoftErgSpeedMS(grade: 0.0, actualWatts: 351)
        XCTAssertGreaterThan(climbPunch / climbNominal, 1.25, "Punching +35% on an 8% climb should markedly increase speed")
        XCTAssertLessThan(climbSoft / climbNominal, 0.78, "Soft-pedaling -30% on an 8% climb should slow climbing speed")
        XCTAssertGreaterThan(climbPunch / climbNominal, flatPunch / flatNominal, "Gravity-dominated climb should reward power surges more linearly than aero-limited flat")

        // 2. Location-based intervals: punching reaches the crest & next interval SOONER; soft-pedaling takes LONGER!
        let hillWorkout = Workout(
            name: "Soft-ERG Hill Test",
            intervals: [
                WorkoutInterval(name: "Threshold Climb", duration: 30, startPowerFraction: 1.00),
                WorkoutInterval(name: "Summit Recovery", duration: 30, startPowerFraction: 0.50)
            ]
        )

        func timeToReachSecondInterval(effortMultiplier: Double) -> TimeInterval {
            let eng = makeIsolatedEngine(workout: hillWorkout)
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
        let guardEngine = makeIsolatedEngine(workout: hillWorkout)
        guardEngine.ftp = 260
        guardEngine.ergControlMode = .softERG
        for _ in 0..<80 {
            guardEngine.injectTelemetryForTesting(TrainerTelemetry(watts: 266, cadenceRPM: 90, heartRateBPM: 150, timestamp: Date()))
            guardEngine.advanceClock(dt: 0.25)
        }
        XCTAssertEqual(guardEngine.softErgGradeOffsetPercent, 0.0, accuracy: 0.05, "Within ±5% deadband guardrail should stay neutral")

        let underEngine = makeIsolatedEngine(workout: hillWorkout)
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

    func testHighResolutionIndexedTerrainMeshAndMultiScaleSlopeDetail() {
        let shortWorkout = Workout(
            name: "Terrain Detail Verification",
            intervals: [
                WorkoutInterval(name: "Roll", duration: 30, startPowerFraction: 0.65),
                WorkoutInterval(name: "Pass Climb", duration: 60, startPowerFraction: 1.05),
                WorkoutInterval(name: "Descent", duration: 30, startPowerFraction: 0.45)
            ]
        )
        let course = CourseGenerator.generate(from: shortWorkout)
        let alpineTerrain = AlpineHighTerrain.generate(for: course)
        let hydrology = HydrologyTerrain.generate(for: course)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        let forestData = NatureMeshBuilder.buildCourseData(course: course)

        for (label, mesh, minBands) in [
            ("Alpine High", alpineData.terrainMesh, 50),
            ("Forest Valley", forestData.terrainMesh, 50)
        ] {
            // 1. High-resolution indexed grid invariants
            XCTAssertGreaterThanOrEqual(mesh.bandCount, minBands, "\(label) should have dense lateral bands across near-field and distant peaks")
            XCTAssertGreaterThan(mesh.ringCount, 500, "\(label) should resample at crisp physical longitudinal spacing")
            XCTAssertEqual(mesh.vertices.count, mesh.ringCount * mesh.bandCount * 2)
            XCTAssertEqual(mesh.indices.count, (mesh.ringCount - 1) * mesh.indicesPerRingStrip)
            XCTAssertEqual(mesh.indices.count % 3, 0)

            // 2. Ring distances strictly monotonic for binary-search distance-windowed drawing
            for pair in zip(mesh.ringDistances, mesh.ringDistances.dropFirst()) {
                XCTAssertLessThan(pair.0, pair.1, "\(label) terrain ring distances must be strictly increasing")
            }

            // 3. Verify EVERY index is in bounds and sampled vertices have finite upward-oriented normals
            let vertCount = UInt32(mesh.vertices.count)
            for idx in mesh.indices {
                XCTAssertLessThan(idx, vertCount)
            }
            for i in stride(from: 0, to: mesh.vertices.count, by: 41) {
                let v = mesh.vertices[i]
                XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
                XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
                XCTAssertGreaterThanOrEqual(v.normal.y, 0.0, "\(label) terrain vertex normals should point upward")
                XCTAssertEqual(v.extra.x, RideMaterialID.terrain.rawValue, accuracy: 0.01)
            }
        }

        // 4. Pure stripRange window search edge cases (empty, before-start, past-end, partial & interior overlap)
        XCTAssertTrue(IndexedTerrainMesh.stripRange(ringDistances: [], minDist: 0, maxDist: 100).isEmpty)
        XCTAssertTrue(IndexedTerrainMesh.stripRange(ringDistances: [10], minDist: 0, maxDist: 100).isEmpty)
        let sampleDists: [Float] = [0, 10, 20, 30, 40, 50]
        XCTAssertTrue(IndexedTerrainMesh.stripRange(ringDistances: sampleDists, minDist: -20, maxDist: -1).isEmpty)
        XCTAssertTrue(IndexedTerrainMesh.stripRange(ringDistances: sampleDists, minDist: 51, maxDist: 100).isEmpty)
        XCTAssertTrue(IndexedTerrainMesh.stripRange(ringDistances: sampleDists, minDist: 30, maxDist: 10).isEmpty)
        XCTAssertEqual(IndexedTerrainMesh.stripRange(ringDistances: sampleDists, minDist: -5, maxDist: 100), 0..<5)
        XCTAssertEqual(IndexedTerrainMesh.stripRange(ringDistances: sampleDists, minDist: 15, maxDist: 25), 1..<3)
        XCTAssertEqual(IndexedTerrainMesh.stripRange(ringDistances: sampleDists, minDist: 0, maxDist: 0), 0..<1)
        XCTAssertEqual(IndexedTerrainMesh.stripRange(ringDistances: sampleDists, minDist: 50, maxDist: 50), 4..<5)

        // 5. Real terrain evaluators keep non-bridge road seams flush and wet channels/tarns cleanly carved below water
        let nonBridgeSample = course.samples.first {
            $0.distance > 40.0 && alpineTerrain.bridgeCrossing(at: Float($0.distance), extraMargin: 6.0) == nil
        } ?? course.sample(atDistance: 40.0)
        for side: Float in [-1, 1] {
            let alpineEdge = alpineTerrain.evaluate(sample: nonBridgeSample, side: side, lateralDist: 4.9)
            XCTAssertEqual(alpineEdge.relH, -0.26, accuracy: 0.02, "Alpine High road edge should stay flush")
            let forestEdge = hydrology.evaluate(sample: nonBridgeSample, side: side, lateralDist: 5.5)
            XCTAssertEqual(forestEdge.relH, -0.32, accuracy: 0.02, "Forest Valley road edge should stay flush")
        }
        for crossing in alpineTerrain.bridgeCrossings {
            let s = course.sample(atDistance: Double(crossing.courseDist))
            let underBed = alpineTerrain.evaluate(sample: s, side: 1.0, lateralDist: 0.0, lateralDir: s.right, allowUnderBridge: true)
            XCTAssertLessThan(underBed.position.y, crossing.underWaterY - 0.2, "Bridge creek bed must stay cleanly below water")
        }
        for tarn in alpineTerrain.tarns {
            let s = course.sample(atDistance: Double(tarn.courseDist))
            let centerLat = abs(simd_dot(tarn.center - SIMD2<Float>(s.position.x, s.position.z), tarn.right))
            let lakePt = alpineTerrain.evaluate(sample: s, side: tarn.side, lateralDist: centerLat)
            XCTAssertLessThan(lakePt.position.y, tarn.waterY - 0.5, "Tarn center must remain cleanly submerged below water surface")
        }

        // 6. Non-finite coordinates never trap in TerrainDetailNoise.gradNoise
        XCTAssertEqual(TerrainDetailNoise.gradNoise(.nan, 10.0), 0.0)
        XCTAssertEqual(TerrainDetailNoise.gradNoise(.infinity, -.infinity), 0.0)
        XCTAssertTrue(TerrainDetailNoise.gradNoise(1e12, -1e12).isFinite)

        // 7. Near-field meadow undulation and stronger distant-peak crag/arête variance
        var nearMin: Float = 1e9, nearMax: Float = -1e9
        var peakMin: Float = 1e9, peakMax: Float = -1e9
        var maxPeakRidge: Float = 0, maxPeakCouloir: Float = 0
        for step in 0..<40 {
            let z = -Float(step) * 5.0
            let near = TerrainDetailNoise.evaluateSlopeDetail(
                worldXZ: SIMD2<Float>(16.0, z),
                baseRelH: 2.0,
                absLat: 16.0,
                drama: 1.1,
                dryChannelMask: 1.0,
                roadBlendMask: 1.0
            )
            nearMin = min(nearMin, near.heightOffset)
            nearMax = max(nearMax, near.heightOffset)

            let peak = TerrainDetailNoise.evaluateSlopeDetail(
                worldXZ: SIMD2<Float>(145.0, z),
                baseRelH: 48.0,
                absLat: 145.0,
                drama: 1.1,
                dryChannelMask: 1.0,
                roadBlendMask: 1.0
            )
            peakMin = min(peakMin, peak.heightOffset)
            peakMax = max(peakMax, peak.heightOffset)
            maxPeakRidge = max(maxPeakRidge, peak.ridgeBoost)
            maxPeakCouloir = max(maxPeakCouloir, peak.couloirBoost)
        }
        XCTAssertGreaterThan(nearMax - nearMin, 0.6, "Near-field slopes should exhibit organic medium/small undulations")
        XCTAssertLessThan(nearMax - nearMin, 6.0, "Near-field undulations should stay gentle and natural")
        XCTAssertGreaterThan(peakMax - peakMin, 5.0, "Distant bare peaks should exhibit pronounced crags, arêtes, and couloirs")
        XCTAssertGreaterThan(maxPeakRidge, 0.4, "Distant peaks should expose crisp convex ridge ribs")
        XCTAssertGreaterThan(maxPeakCouloir, 0.4, "Distant peaks should carve concave erosion couloirs")

        // 8. Long multi-hour workout (3 hours / ~115 km) stays within ring/memory budget AND keeps
        //    near-field evaluate() heights flush with the linearly interpolated terrain mesh (zero floating trees/wildlife!)
        let longWorkout = Workout(
            name: "3-Hour Endurance",
            intervals: [
                WorkoutInterval(name: "Endurance", duration: 10800, startPowerFraction: 0.72)
            ]
        )
        let longCourse = CourseGenerator.generate(from: longWorkout, sampleStep: 1.0)
        let longAlpineTerrain = AlpineHighTerrain.generate(for: longCourse)
        let longHydrology = HydrologyTerrain.generate(for: longCourse)
        let longAlpineMesh = AlpineHighMeshBuilder.buildSmoothAlpineTerrain(course: longCourse, terrain: longAlpineTerrain)
        let longForestMesh = NatureMeshBuilder.buildSmoothTerrain(course: longCourse, hydrology: longHydrology)
        XCTAssertLessThanOrEqual(longAlpineMesh.ringCount, 6600, "3-hour Alpine High terrain must stay bounded in ring/memory budget")
        XCTAssertLessThanOrEqual(longForestMesh.ringCount, 6400, "3-hour Forest Valley terrain must stay bounded in ring/memory budget")
        XCTAssertLessThan(longAlpineMesh.vertices.count, 800_000, "3-hour Alpine High terrain vertex buffer should stay under ~64 MB (plus ~16 MB indices)")
        XCTAssertLessThan(longForestMesh.vertices.count, 800_000, "3-hour Forest Valley terrain vertex buffer should stay under ~64 MB (plus ~18 MB indices)")

        for (label, mesh) in [("3h Alpine High", longAlpineMesh), ("3h Forest Valley", longForestMesh)] {
            for pair in zip(mesh.ringDistances, mesh.ringDistances.dropFirst()) {
                XCTAssertLessThan(pair.0, pair.1, "\(label) ring distances must be strictly increasing")
            }
            for i in stride(from: 0, to: mesh.vertices.count, by: 251) {
                let n = mesh.vertices[i].normal
                XCTAssertTrue(n.x.isFinite && n.y.isFinite && n.z.isFinite && n.y >= 0.0, "\(label) normals must stay finite and upward")
            }
        }

        // Verify Nyquist band-limiting on multi-hour spacing:
        // - At 19m ring spacing (3h ride), sub-ring near-field swells & hummocks fade to zero so instances stay flush
        // - At 6.4m ring spacing (1h ride), 9.5m/11m octaves fade while 22.7m swells remain smooth and bounded
        for step in 0..<20 {
            let z = -Float(step) * 7.0
            let threeHourNear = TerrainDetailNoise.evaluateSlopeDetail(
                worldXZ: SIMD2<Float>(16.0, z),
                baseRelH: 2.0,
                absLat: 16.0,
                drama: 1.1,
                dryChannelMask: 1.0,
                roadBlendMask: 1.0,
                longitudinalSpacing: 19.0
            )
            XCTAssertEqual(threeHourNear.heightOffset, 0.0, accuracy: 1e-5, "Sub-ring near-field detail must fade out at 19m ring spacing")
        }

        // Compare exact evaluate() against midpoint linear mesh interpolation between adjacent rings on the 3-hour course
        // on open near-field slopes (excluding carved stream gorges/tarns)
        let testBand = 10
        let alpineSideCount = longAlpineMesh.ringCount * longAlpineMesh.bandCount
        let forestSideCount = longForestMesh.ringCount * longForestMesh.bandCount
        var maxAlpineMidErr: Float = 0
        var maxForestMidErr: Float = 0
        for r in stride(from: 200, to: 1800, by: 80) {
            // Alpine High right side (sideIdx = 1)
            let dA = longAlpineMesh.ringDistances[r]
            let dB = longAlpineMesh.ringDistances[r + 1]
            let dMid = 0.5 * (dA + dB)
            if longAlpineTerrain.bridgeCrossing(at: dMid, extraMargin: 60.0) == nil {
                let v0 = longAlpineMesh.vertices[alpineSideCount + r * longAlpineMesh.bandCount + testBand]
                let v1 = longAlpineMesh.vertices[alpineSideCount + (r + 1) * longAlpineMesh.bandCount + testBand]
                let meshMidY = 0.5 * (v0.position.y + v1.position.y)
                let lat = abs(v0.uv.x)
                let sMid = longCourse.sample(atDistance: Double(dMid))
                let evalMid = longAlpineTerrain.evaluate(sample: sMid, side: 1.0, lateralDist: lat)
                if !evalMid.isUnderwater && evalMid.wetness < 0.05 && evalMid.gullyConcavity < 0.05 {
                    maxAlpineMidErr = max(maxAlpineMidErr, abs(evalMid.position.y - meshMidY))
                }
            }

            // Forest Valley right side (sideIdx = 1)
            let fdA = longForestMesh.ringDistances[r]
            let fdB = longForestMesh.ringDistances[r + 1]
            let fdMid = 0.5 * (fdA + fdB)
            let fv0 = longForestMesh.vertices[forestSideCount + r * longForestMesh.bandCount + testBand]
            let fv1 = longForestMesh.vertices[forestSideCount + (r + 1) * longForestMesh.bandCount + testBand]
            let fMeshMidY = 0.5 * (fv0.position.y + fv1.position.y)
            let fLat = abs(fv0.uv.x)
            let fsMid = longCourse.sample(atDistance: Double(fdMid))
            let fEvalMid = longHydrology.evaluate(sample: fsMid, side: 1.0, lateralDist: fLat)
            if !fEvalMid.isUnderwater && fEvalMid.wetness < 0.05 && fEvalMid.gullyConcavity < 0.05 {
                maxForestMidErr = max(maxForestMidErr, abs(fEvalMid.position.y - fMeshMidY))
            }
        }
        XCTAssertLessThan(maxAlpineMidErr, 0.35, "3-hour Alpine High near-field evaluate() must track interpolated mesh closely (no floating trees/wildlife)")
        XCTAssertLessThan(maxForestMidErr, 0.35, "3-hour Forest Valley near-field evaluate() must track interpolated mesh closely (no floating trees/wildlife)")
    }

    func testAlpineHighCrownedAsphaltRoadGeometry() {
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let terrain = AlpineHighTerrain.generate(for: course)
        let data = AlpineHighMeshBuilder.buildCourseData(course: course)
        let road = data.roadMesh

        // 1. Exact indexed road geometry invariants (7 shared vertices/ring, 36 indices/strip)
        XCTAssertEqual(road.ringCount, course.samples.count)
        XCTAssertEqual(road.bandCount, 7)
        XCTAssertEqual(road.vertices.count, course.samples.count * 7)
        XCTAssertEqual(road.indicesPerRingStrip, 36)
        XCTAssertEqual(road.indices.count, (course.samples.count - 1) * 36)
        for pair in zip(road.ringDistances, road.ringDistances.dropFirst()) {
            XCTAssertLessThan(pair.0, pair.1, "Road ring distances must be strictly increasing")
        }
        let vertLimit = UInt32(road.vertices.count)
        for idx in road.indices {
            XCTAssertLessThan(idx, vertLimit)
        }

        // 2. Verify parabolic drainage crown, flush centerline, shared shoulder-edge seams, and bridge parapet clearance
        var checkedBridgeRings = 0
        for r in stride(from: 0, to: road.ringCount, by: 5) {
            let base = r * 7
            let s = course.samples[r]
            let vSL = road.vertices[base + 0]
            let vL  = road.vertices[base + 1]
            let vML = road.vertices[base + 2]
            let vC  = road.vertices[base + 3]
            let vMR = road.vertices[base + 4]
            let vR  = road.vertices[base + 5]
            let vSR = road.vertices[base + 6]

            for v in [vSL, vL, vML, vC, vMR, vR, vSR] {
                XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
                XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
                XCTAssertGreaterThan(v.normal.y, 0.9, "Road deck and shoulder normals must point strongly upward")
                XCTAssertEqual(v.extra.x, RideMaterialID.road.rawValue, accuracy: 0.01)
            }

            // Centerline flush at sample elevation for tire contact; outer edges cambered -0.055m (above bridge parapet base -0.08m)
            XCTAssertEqual(vC.position.y - s.position.y, 0.0, accuracy: 0.005)
            XCTAssertEqual(vML.position.y - s.position.y, -0.01375, accuracy: 0.005)
            XCTAssertEqual(vMR.position.y - s.position.y, -0.01375, accuracy: 0.005)
            XCTAssertEqual(vL.position.y - s.position.y, -0.055, accuracy: 0.005)
            XCTAssertEqual(vR.position.y - s.position.y, -0.055, accuracy: 0.005)

            // Verify bridge rings explicitly stay above the -0.08m stone parapet base and carry bridge flag == 1.0
            if terrain.bridgeCrossing(at: Float(s.distance), extraMargin: 0.4) != nil {
                checkedBridgeRings += 1
                XCTAssertEqual(vC.extra.w, 1.0, accuracy: 0.01)
                XCTAssertGreaterThan(vL.position.y - s.position.y, -0.08, "Bridge road edge must stay above stone parapet base (-0.08m)")
                XCTAssertGreaterThan(vR.position.y - s.position.y, -0.08, "Bridge road edge must stay above stone parapet base (-0.08m)")
            }
        }
        XCTAssertGreaterThan(checkedBridgeRings, 0, "Should verify bridge road deck rings directly")

        // 2b. Verify bridge strips emit 12 degenerate shoulder placeholders while non-bridge strips emit non-degenerate quads
        var bridgeStripCount = 0
        var openStripCount = 0
        for i in 0..<(road.ringCount - 1) {
            let midD = 0.5 * (road.ringDistances[i] + road.ringDistances[i + 1])
            let onBridge = terrain.bridgeCrossing(at: midD, extraMargin: 0.4) != nil
            let stripStart = i * 36
            let r0 = UInt32(i * 7)
            if onBridge {
                bridgeStripCount += 1
                for k in 24..<36 {
                    XCTAssertEqual(road.indices[stripStart + k], r0 + 1, "Bridge strip shoulder placeholders must collapse to r0 + 1")
                }
            } else {
                openStripCount += 1
                for tri in 0..<12 {
                    let i0 = road.indices[stripStart + tri * 3 + 0]
                    let i1 = road.indices[stripStart + tri * 3 + 1]
                    let i2 = road.indices[stripStart + tri * 3 + 2]
                    XCTAssertTrue(i0 != i1 && i1 != i2 && i0 != i2, "Non-bridge road strip must not emit degenerate triangles")
                }
            }
        }
        XCTAssertGreaterThan(bridgeStripCount, 0)
        XCTAssertGreaterThan(openStripCount, 0)

        // 3. Verify 3-hour endurance workout road memory & windowed draw cost stay compact (~14.4 MB verts + ~3.7 MB indices)
        let longWorkout = Workout(
            name: "3-Hour Road Budget",
            intervals: [WorkoutInterval(name: "Endurance", duration: 10800, startPowerFraction: 0.72)]
        )
        let longCourse = CourseGenerator.generate(from: longWorkout, sampleStep: 0.5)
        let longTerrain = AlpineHighTerrain.generate(for: longCourse)
        let longRoad = AlpineHighMeshBuilder.buildAlpineRoad(samples: longCourse.samples, terrain: longTerrain)
        XCTAssertEqual(longRoad.vertices.count, longCourse.samples.count * 7)
        XCTAssertLessThan(longRoad.vertices.count, 180_000, "3-hour indexed crowned road should stay under ~14.4 MB vertex memory")

        // Verify main-pass distance windowing on the 3-hour road bounds per-frame active rings/vertices tightly
        let midRideDist = Float(longCourse.totalDistance * 0.5)
        let win = IndexedTerrainMesh.stripRange(
            ringDistances: longRoad.ringDistances,
            minDist: midRideDist - 140.0,
            maxDist: midRideDist + 1240.0
        )
        XCTAssertFalse(win.isEmpty)
        let activeVerts = (win.count + 1) * longRoad.bandCount
        XCTAssertLessThan(activeVerts, 4_000, "Windowed main-pass road draw should touch only ~1.5k-2.5k vertices even on a 3-hour ride")
    }

    func testLayeredGroundCoverMeshesAndCoursePlacement() {
        let arch = NatureMeshBuilder.buildArchetypes()

        // 1. Fine grass clump: rich multi-tuft blade count + golden seed-head plumes (extra.w == 2.0), compact vertex budget
        XCTAssertGreaterThan(arch.grassClumpVertices.count, 600)
        XCTAssertLessThan(arch.grassClumpVertices.count, 1100)
        let seedPlumeVerts = arch.grassClumpVertices.filter { abs($0.extra.w - 2.0) < 0.01 }
        XCTAssertGreaterThan(seedPlumeVerts.count, 60, "Grass clump should include waving seed-head plumes")

        // 2. Woody shrub: gnarled woody stems (matID == 6, extra.w == 2.0) + fine shrub foliage sprays (matID == 14)
        let shrubBarkVerts = arch.shrubVertices.filter {
            abs($0.extra.x - NatureMaterialID.barkDark.rawValue) < 0.01 && abs($0.extra.w - 2.0) < 0.01
        }
        let shrubLeafVerts = arch.shrubVertices.filter {
            abs($0.extra.x - NatureMaterialID.shrubFoliage.rawValue) < 0.01
        }
        XCTAssertGreaterThan(shrubBarkVerts.count, 100, "Woody shrub must include tagged woody stems")
        XCTAssertGreaterThan(shrubLeafVerts.count, 200, "Woody shrub must include dense small-leaf twig sprays")

        // 3. Low ground cover: spreading heath/juniper fans (matID == 15) interlocked with fine sedge blades (matID == 11)
        let heathVerts = arch.groundCoverVertices.filter {
            abs($0.extra.x - NatureMaterialID.groundCover.rawValue) < 0.01
        }
        let sedgeVerts = arch.groundCoverVertices.filter {
            abs($0.extra.x - NatureMaterialID.grassBlade.rawValue) < 0.01
        }
        XCTAssertGreaterThan(heathVerts.count, 80)
        XCTAssertGreaterThan(sedgeVerts.count, 120)

        for v in arch.grassClumpVertices + arch.shrubVertices + arch.groundCoverVertices {
            XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
            XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
        }

        // 4. Both Alpine High and Forest Valley populate sorted, grounded layered ground cover
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        let forestData = NatureMeshBuilder.buildCourseData(course: course)

        for (label, data) in [("Alpine High", alpineData), ("Forest Valley", forestData)] {
            XCTAssertGreaterThan(data.grassInstances.count, 1000, "\(label) should have dense fine grass carpet")
            XCTAssertGreaterThan(data.groundCoverInstances.count, 300, "\(label) should populate low heath/sedge ground cover")
            XCTAssertGreaterThan(data.shrubInstances.count, 200, "\(label) should populate clustered woody shrubs")

            for list in [data.grassInstances, data.groundCoverInstances, data.shrubInstances] {
                for pair in zip(list, list.dropFirst()) {
                    XCTAssertLessThanOrEqual(pair.0.params.w, pair.1.params.w, "\(label) instances must be sorted by courseDistance for binary search")
                }
            }
        }

        // 4b. Verify grounding against actual terrain mesh triangles on both Alpine High AND Forest Valley
        //     (catches any lateralDir mismatch that would cause floating or buried bushes on curved sections!)
        func maxTerrainClearanceError(instances: [NatureInstance], mesh: IndexedTerrainMesh) -> Float {
            var maxAbsErr: Float = 0
            let sideStride = mesh.ringCount * mesh.bandCount
            func triHeightAt(_ px: Float, _ pz: Float, _ a: SIMD3<Float>, _ b: SIMD3<Float>, _ c: SIMD3<Float>) -> Float? {
                let v0x = c.x - a.x, v0z = c.z - a.z
                let v1x = b.x - a.x, v1z = b.z - a.z
                let v2x = px - a.x,  v2z = pz - a.z
                let det = v0x * v1z - v1x * v0z
                guard abs(det) > 1e-6 else { return nil }
                let u = (v2x * v1z - v1x * v2z) / det
                let v = (v0x * v2z - v2x * v0z) / det
                if u >= -0.02 && v >= -0.02 && (u + v) <= 1.02 {
                    return a.y + u * (c.y - a.y) + v * (b.y - a.y)
                }
                return nil
            }
            for idx in stride(from: 0, to: instances.count, by: max(1, instances.count / 120)) {
                let inst = instances[idx]
                let p = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                let d = inst.params.w
                let strips = IndexedTerrainMesh.stripRange(ringDistances: mesh.ringDistances, minDist: d - 12, maxDist: d + 12)
                var exactTriY: Float? = nil
                var bestDistSq: Float = .greatestFiniteMagnitude
                var fallbackY: Float = p.y
                outer: for sideIdx in 0..<2 {
                    let sBase = sideIdx * sideStride
                    for r in strips {
                        let r0 = sBase + r * mesh.bandCount
                        let r1 = sBase + (r + 1) * mesh.bandCount
                        for b in 0..<(mesh.bandCount - 1) {
                            let v00 = mesh.vertices[r0 + b].position
                            let v01 = mesh.vertices[r0 + b + 1].position
                            let v10 = mesh.vertices[r1 + b].position
                            let v11 = mesh.vertices[r1 + b + 1].position
                            // Match IndexedTerrainMesh's alternating checkerboard quad diagonal
                            let useAlt = ((r + b) & 1) == 1
                            let h: Float?
                            if useAlt {
                                h = triHeightAt(p.x, p.z, v00, v01, v10) ?? triHeightAt(p.x, p.z, v01, v11, v10)
                            } else {
                                h = triHeightAt(p.x, p.z, v00, v01, v11) ?? triHeightAt(p.x, p.z, v00, v11, v10)
                            }
                            if let hitY = h {
                                exactTriY = hitY
                                break outer
                            }
                            let cx = 0.25 * (v00.x + v01.x + v10.x + v11.x)
                            let cz = 0.25 * (v00.z + v01.z + v10.z + v11.z)
                            let dx = p.x - cx, dz = p.z - cz
                            let distSq = dx * dx + dz * dz
                            if distSq < bestDistSq {
                                bestDistSq = distSq
                                fallbackY = 0.25 * (v00.y + v01.y + v10.y + v11.y)
                            }
                        }
                    }
                }
                let meshY = exactTriY ?? fallbackY
                // Instances are intentionally sunk -0.07..-0.22m into slope; flag any floating (> +0.25m) or deep burial (< -0.62m)
                let err = p.y - meshY
                if err > 0.25 {
                    maxAbsErr = max(maxAbsErr, err)
                } else if err < -0.62 {
                    maxAbsErr = max(maxAbsErr, -err)
                }
            }
            return maxAbsErr
        }

        XCTAssertEqual(maxTerrainClearanceError(instances: forestData.shrubInstances, mesh: forestData.terrainMesh), 0.0, "Forest Valley shrubs must sit flush on the bent terrain mesh (no floating on curves)")
        XCTAssertEqual(maxTerrainClearanceError(instances: forestData.groundCoverInstances, mesh: forestData.terrainMesh), 0.0, "Forest Valley ground cover must sit flush on the bent terrain mesh")
        XCTAssertEqual(maxTerrainClearanceError(instances: alpineData.shrubInstances, mesh: alpineData.terrainMesh), 0.0, "Alpine High shrubs must sit flush on the terrain mesh")
        XCTAssertEqual(maxTerrainClearanceError(instances: alpineData.groundCoverInstances, mesh: alpineData.terrainMesh), 0.0, "Alpine High ground cover must sit flush on the terrain mesh")

        // 4c. Verify Alpine High bridge clearances in actual 3D world space (no shrubs or ground cover clipping stone parapets/wing-walls)
        let alpineTerrain = AlpineHighTerrain.generate(for: course)
        for crossing in alpineTerrain.bridgeCrossings {
            let bridgeSample = course.sample(atDistance: Double(crossing.courseDist))
            let searchMinD = crossing.courseDist - crossing.halfSpan - 8.0
            let searchMaxD = crossing.courseDist + crossing.halfSpan + 8.0
            for inst in alpineData.shrubInstances where inst.params.w >= searchMinD && inst.params.w <= searchMaxD {
                let p = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                let delta = p - bridgeSample.position
                let along = abs(simd_dot(delta, bridgeSample.tangent))
                if along <= crossing.halfSpan + 3.2 {
                    let lat = abs(simd_dot(delta, bridgeSample.right))
                    XCTAssertGreaterThan(lat, 8.8, "Shrubs must stay clear of stone bridge parapets and wing walls")
                }
            }
            for inst in alpineData.groundCoverInstances where inst.params.w >= searchMinD && inst.params.w <= searchMaxD {
                let p = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                let delta = p - bridgeSample.position
                let along = abs(simd_dot(delta, bridgeSample.tangent))
                if along <= crossing.halfSpan + 2.8 {
                    let lat = abs(simd_dot(delta, bridgeSample.right))
                    XCTAssertGreaterThan(lat, 7.8, "Ground cover must stay clear of stone bridge parapets and wing walls")
                }
            }
        }
    }

    func testThreeHourGroundCoverStaysLushAndMemoryBoundedAlpineHigh() {
        verifyThreeHourGroundCoverBudget(label: "Alpine High 3h", build: AlpineHighMeshBuilder.buildCourseData(course:))
    }

    func testThreeHourGroundCoverStaysLushAndMemoryBoundedForestValley() {
        verifyThreeHourGroundCoverBudget(label: "Forest Valley 3h", build: NatureMeshBuilder.buildCourseData(course:))
    }

    /// 3-hour endurance ground cover must stay lush (high min density) AND memory-bounded.
    private func verifyThreeHourGroundCoverBudget(label: String, build: (Course) -> NatureCourseData) {
        let longWorkout = Workout(
            name: "3-Hour Ground Cover Budget",
            intervals: [WorkoutInterval(name: "Endurance", duration: 10800, startPowerFraction: 0.72)]
        )
        let longCourse = CourseGenerator.generate(from: longWorkout, sampleStep: 2.0)
        let data = build(longCourse)
        let totalGroundInsts = data.grassInstances.count + data.groundCoverInstances.count + data.shrubInstances.count
        XCTAssertGreaterThan(Double(data.grassInstances.count) / longCourse.totalDistance, 7.5, "\(label) should stay lush even on a 3-hour ride")
        XCTAssertLessThan(totalGroundInsts, 1_950_000, "\(label) ground cover instance buffers must stay under ~62 MB total")
        // Dedicated indexed water mesh must stay compact even on a 3-hour (~119 km) endurance ride!
        XCTAssertGreaterThan(data.waterMesh.vertices.count, 10_000)
        XCTAssertLessThan(data.waterMesh.vertices.count, 360_000, "\(label) indexed water vertices must stay under ~29 MB")
        XCTAssertFalse(data.waterMesh.chunks.isEmpty)
        let strayWorldWater = data.worldVertices.filter { abs($0.extra.x - RideMaterialID.water.rawValue) < 0.01 }.count
        XCTAssertEqual(strayWorldWater, 0, "\(label) water should not duplicate into unindexed worldVertices")
    }

    func testEnhancedWaterStepPoolCascadesAndRiverBoulders() {
        let arch = NatureMeshBuilder.buildArchetypes()
        XCTAssertGreaterThan(arch.boulderVertices.count, 400, "River boulder cluster should include main sculpted rock + companion cobbles")
        XCTAssertLessThan(arch.boulderVertices.count, 900)
        for v in arch.boulderVertices {
            XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
            XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
            XCTAssertEqual(v.extra.x, NatureMaterialID.riverBoulder.rawValue, accuracy: 0.01)
        }

        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let alpineTerrain = AlpineHighTerrain.generate(for: course)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        let forestData = NatureMeshBuilder.buildCourseData(course: course)

        // 1. Verify subdivided Alpine High step-pool stream chains AND emitted stream water quads drop strictly downhill!
        XCTAssertFalse(alpineTerrain.streamChains.isEmpty)
        for chain in alpineTerrain.streamChains {
            XCTAssertGreaterThan(chain.count, 30, "Subdivided Alpine streams should have fine step-pool nodes")
            for i in 1..<chain.count {
                XCTAssertLessThan(chain[i].waterY, chain[i - 1].waterY, "Alpine stream step-pool nodes must remain strictly downhill")
                XCTAssertGreaterThan(chain[i].downstreamDist, chain[i - 1].downstreamDist)
            }
        }
        // 1B. Verify BOTH Alpine High AND Forest Valley indexed water quads drop strictly downhill vertex-by-vertex!
        for (label, data) in [("Alpine High", alpineData), ("Forest Valley", forestData)] {
            var streamQuadCount = 0
            for chunk in data.waterMesh.chunks {
                let endIdx = chunk.indexStart + chunk.indexCount
                guard chunk.indexCount % 6 == 0 else { continue }
                let firstVert = data.waterMesh.vertices[Int(data.waterMesh.indices[chunk.indexStart])]
                if firstVert.extra.w > 0.75 { continue } // skip flat glacial tarn chunks
                for q in stride(from: chunk.indexStart, to: endIdx, by: 6) {
                    let upstreamV = data.waterMesh.vertices[Int(data.waterMesh.indices[q])]
                    let downstreamV = data.waterMesh.vertices[Int(data.waterMesh.indices[q + 2])]
                    XCTAssertGreaterThan(downstreamV.uv.y, upstreamV.uv.y, "\(label) stream UV must increase downstream")
                    XCTAssertLessThan(downstreamV.position.y, upstreamV.position.y, "\(label) stream water surface must drop strictly downhill vertex-by-vertex")
                    streamQuadCount += 1
                }
            }
            XCTAssertGreaterThan(streamQuadCount, 200, "\(label) should validate indexed stream water quads")
        }

        // 1C. Verify Forest Valley steep tributary waterfall stations stay strictly above their carved riverbed (never buried!)
        let hydrology = HydrologyTerrain.generate(for: course)
        let wetTribSegments = hydrology.segments.filter { $0.isWet && $0.order == 2 }
        XCTAssertFalse(wetTribSegments.isEmpty)
        var checkedTribCenterVerts = 0
        for v in forestData.waterMesh.vertices where abs(v.extra.w - 0.5) < 0.05 && abs(v.uv.x) < 0.05 {
            let p2 = SIMD2<Float>(v.position.x, v.position.z)
            var bestDist: Float = 1e6
            var bestBedY: Float = -1e6
            for seg in wetTribSegments {
                let ab = seg.p1 - seg.p0
                let lenSq = max(1e-6, simd_length_squared(ab))
                let t = max(0, min(1, simd_dot(p2 - seg.p0, ab) / lenSq))
                let d = simd_length(p2 - (seg.p0 + ab * t))
                if d < bestDist {
                    bestDist = d
                    bestBedY = seg.y0 + (seg.y1 - seg.y0) * t
                }
            }
            if bestDist < 1.0 {
                XCTAssertGreaterThan(v.position.y, bestBedY, "Forest Valley tributary waterfall water must remain above carved riverbed")
                checkedTribCenterVerts += 1
            }
        }
        XCTAssertGreaterThan(checkedTribCenterVerts, 40)

        // 2. Verify indexed, distance-chunked water meshes encode visible-shoreline UVs, valid indices & sorted chunks
        for (label, data) in [("Alpine High", alpineData), ("Forest Valley", forestData)] {
            let mesh = data.waterMesh
            XCTAssertGreaterThan(mesh.vertices.count, 500, "\(label) should emit indexed water meshes")
            XCTAssertEqual(mesh.indices.count % 3, 0, "\(label) water index buffer must be triangle-aligned")
            XCTAssertFalse(mesh.chunks.isEmpty, "\(label) water mesh should be partitioned into distance chunks")

            for pair in zip(mesh.chunks, mesh.chunks.dropFirst()) {
                XCTAssertLessThanOrEqual(pair.0.minDist, pair.1.minDist, "\(label) water chunks must be sorted by minDist")
            }
            for chunk in mesh.chunks {
                XCTAssertGreaterThanOrEqual(chunk.indexStart, 0)
                XCTAssertEqual(chunk.indexCount % 3, 0)
                XCTAssertLessThanOrEqual(chunk.indexStart + chunk.indexCount, mesh.indices.count)
                XCTAssertGreaterThanOrEqual(chunk.maxDist, chunk.minDist)
                XCTAssertGreaterThanOrEqual(chunk.obstacleStart, 0)
                XCTAssertGreaterThanOrEqual(chunk.obstacleCount, 0)
                XCTAssertLessThanOrEqual(chunk.obstacleStart + chunk.obstacleCount, mesh.obstacles.count)
            }
            for idx in mesh.indices {
                XCTAssertLessThan(Int(idx), mesh.vertices.count, "\(label) water index out of bounds")
            }

            // Real 3D boulder obstacle buffer must populate valid positive-radius obstacles referenced by water chunks
            XCTAssertGreaterThan(mesh.obstacles.count, 20, "\(label) water chunks should reference real 3D boulder obstacles")
            for obs in mesh.obstacles {
                XCTAssertTrue(obs.x.isFinite && obs.y.isFinite && obs.z.isFinite && obs.w.isFinite)
                XCTAssertGreaterThan(obs.w, 0.25)
                XCTAssertLessThan(obs.w, 3.0)
            }

            // Steep mountain streams must emit orthogonal waterfall -> hydraulic boil -> calm plunge-pool sequences!
            var hasWaterfallFollowedByBoil = false
            var hasBoilFollowedByCalmPool = false
            for chunk in mesh.chunks {
                let endIdx = chunk.indexStart + chunk.indexCount
                guard chunk.indexCount % 6 == 0 else { continue }
                let firstVert = mesh.vertices[Int(mesh.indices[chunk.indexStart])]
                if firstVert.extra.w > 0.75 { continue } // skip flat tarns
                for q in stride(from: chunk.indexStart, to: endIdx, by: 6) {
                    let upV = mesh.vertices[Int(mesh.indices[q])]
                    let dnV = mesh.vertices[Int(mesh.indices[q + 2])]
                    if upV.color.x > 0.75 && upV.normal.y < 0.90 && dnV.color.y > 0.75 {
                        hasWaterfallFollowedByBoil = true
                    }
                    if upV.color.y > 0.75 && dnV.color.x < 0.15 && dnV.color.y < 0.15 && dnV.normal.y > 0.94 {
                        hasBoilFollowedByCalmPool = true
                    }
                }
            }
            XCTAssertTrue(hasWaterfallFollowedByBoil, "\(label) waterfall drop faces must transition directly into hydraulic plunge boils")
            XCTAssertTrue(hasBoilFollowedByCalmPool, "\(label) waterfall boils must transition directly into calm plunge pools")

            // Visible carved shoreline sits at |uv.x| == 1.0, while buried bank tuck reaches > 1.05
            let hasVisibleShorelineUV = mesh.vertices.contains { abs($0.uv.x) > 1.05 }
            let hasIntermediateStripUV = mesh.vertices.contains { abs($0.uv.x) > 0.25 && abs($0.uv.x) < 0.95 }
            XCTAssertTrue(hasVisibleShorelineUV, "\(label) water UVs should map |uv.x| == 1.0 to the visible shoreline with tuck > 1.0")
            XCTAssertTrue(hasIntermediateStripUV, "\(label) water ribbons should include intermediate lateral strip vertices")

            for v in mesh.vertices {
                XCTAssertEqual(v.extra.x, RideMaterialID.water.rawValue, accuracy: 0.01)
                XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
                XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
                XCTAssertGreaterThan(v.normal.y, 0.5, "\(label) water surface normals must point upward")
                XCTAssertGreaterThan(v.extra.z, 0.15, "\(label) water vertices must encode positive physical half-width/radius")
            }

            // 3. Verify sorted, radius-aware road-clear river & shoreline boulder placements
            XCTAssertGreaterThan(data.boulderInstances.count, 80, "\(label) should populate weathered river & shoreline boulders")
            for pair in zip(data.boulderInstances, data.boulderInstances.dropFirst()) {
                XCTAssertLessThanOrEqual(pair.0.params.w, pair.1.params.w, "\(label) boulder instances must be sorted by courseDistance")
            }
            for inst in data.boulderInstances {
                let d0 = Double(inst.params.w)
                let p2 = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
                let scale = inst.positionAndScale.w
                let hueShift = inst.params.y
                let boulderRadius = 1.21 * scale * (1.0 + abs(hueShift) * 0.24)

                // Check nearest road center across a ±16m window around courseDistance so curves can't hide encroachment
                var minRoadDist = Float.greatestFiniteMagnitude
                for offset in stride(from: -16.0, through: 16.0, by: 4.0) {
                    let s = course.sample(atDistance: max(0, min(course.totalDistance, d0 + offset)))
                    let r2 = SIMD2<Float>(s.position.x, s.position.z)
                    minRoadDist = min(minRoadDist, simd_length(p2 - r2))
                }
                XCTAssertGreaterThan(minRoadDist - boulderRadius, 4.6, "\(label) boulder outer surface must stay clear of road surface")
            }
        }
    }

    @MainActor
    func testGLBAndUSDZAssetLoadingPBRTexturesAndMetalRendering() throws {
        // 1. Verify exact 64-byte Swift <-> MSL PBRMaterialUniforms layout parity
        XCTAssertEqual(MemoryLayout<PBRMaterialUniforms>.stride, 64)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("RidePBRAssetTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        // Helper: encode a tiny 4x4 RGBA PNG in memory
        func makePNG(r: UInt8, g: UInt8, b: UInt8, a: UInt8) throws -> Data {
            let w = 4, h = 4
            var bytes = [UInt8](repeating: 0, count: w * h * 4)
            for i in 0..<(w * h) {
                bytes[i * 4 + 0] = r
                bytes[i * 4 + 1] = g
                bytes[i * 4 + 2] = b
                bytes[i * 4 + 3] = a
            }
            let cs = CGColorSpaceCreateDeviceRGB()
            let provider = try XCTUnwrap(CGDataProvider(data: Data(bytes) as CFData))
            let cg = try XCTUnwrap(CGImage(
                width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                space: cs, bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
                provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent
            ))
            let outData = NSMutableData()
            let dest = try XCTUnwrap(CGImageDestinationCreateWithData(outData, UTType.png.identifier as CFString, 1, nil))
            CGImageDestinationAddImage(dest, cg, nil)
            XCTAssertTrue(CGImageDestinationFinalize(dest))
            return outData as Data
        }

        // 2. Build a real binary GLB 2.0 file with indexed quad + embedded baseColor, normal & metallicRoughness PNGs
        //    plus a mirrored (-X scale) second node to test negative-determinant winding & tangent flip!
        let albedoPNG = try makePNG(r: 64, g: 160, b: 80, a: 255)
        let normalPNG = try makePNG(r: 128, g: 128, b: 255, a: 255)
        let mrPNG     = try makePNG(r: 255, g: 180, b: 30, a: 255) // G=roughness ~0.71, B=metallic ~0.12

        var bin = Data()
        func appendAligned(_ chunk: Data) -> (offset: Int, length: Int) {
            while bin.count % 4 != 0 { bin.append(0) }
            let start = bin.count
            bin.append(chunk)
            return (start, chunk.count)
        }
        func floatsData(_ vals: [Float]) -> Data {
            vals.withUnsafeBytes { Data($0) }
        }
        func u16Data(_ vals: [UInt16]) -> Data {
            vals.withUnsafeBytes { Data($0) }
        }

        let posSpan = appendAligned(floatsData([
            -0.5, 0.0, 0.0,
             0.5, 0.0, 0.0,
             0.5, 2.0, 0.0,
            -0.5, 2.0, 0.0
        ]))
        let uvSpan = appendAligned(floatsData([
            0, 1, 1, 1, 1, 0, 0, 0
        ]))
        let idxSpan = appendAligned(u16Data([0, 1, 2, 0, 2, 3]))
        let img0Span = appendAligned(albedoPNG)
        let img1Span = appendAligned(normalPNG)
        let img2Span = appendAligned(mrPNG)
        while bin.count % 4 != 0 { bin.append(0) }

        let gltfJSON: [String: Any] = [
            "asset": ["version": "2.0"],
            "scene": 0,
            "scenes": [["nodes": [0, 1]]],
            "nodes": [
                ["mesh": 0, "translation": [0.0, 0.5, 0.0]],
                ["mesh": 0, "scale": [-1.0, 1.0, 1.0], "translation": [0.2, 0.5, 0.1]]
            ],
            "meshes": [[
                "name": "TestGLBTree",
                "primitives": [[
                    "attributes": ["POSITION": 0, "TEXCOORD_0": 1],
                    "indices": 2,
                    "material": 0
                ]]
            ]],
            "materials": [[
                "name": "FoliagePBR",
                "alphaMode": "MASK",
                "alphaCutoff": 0.45,
                "doubleSided": true,
                "pbrMetallicRoughness": [
                    "baseColorFactor": [1.0, 1.0, 1.0, 1.0],
                    "baseColorTexture": ["index": 0],
                    "metallicFactor": 0.8,
                    "roughnessFactor": 0.9,
                    "metallicRoughnessTexture": ["index": 2]
                ],
                "normalTexture": ["index": 1, "scale": 1.0]
            ]],
            "textures": [["source": 0], ["source": 1], ["source": 2]],
            "images": [
                ["mimeType": "image/png", "bufferView": 3],
                ["mimeType": "image/png", "bufferView": 4],
                ["mimeType": "image/png", "bufferView": 5]
            ],
            "buffers": [["byteLength": bin.count]],
            "bufferViews": [
                ["buffer": 0, "byteOffset": posSpan.offset, "byteLength": posSpan.length],
                ["buffer": 0, "byteOffset": uvSpan.offset, "byteLength": uvSpan.length],
                ["buffer": 0, "byteOffset": idxSpan.offset, "byteLength": idxSpan.length],
                ["buffer": 0, "byteOffset": img0Span.offset, "byteLength": img0Span.length],
                ["buffer": 0, "byteOffset": img1Span.offset, "byteLength": img1Span.length],
                ["buffer": 0, "byteOffset": img2Span.offset, "byteLength": img2Span.length]
            ],
            "accessors": [
                ["bufferView": 0, "componentType": 5126, "count": 4, "type": "VEC3"],
                ["bufferView": 1, "componentType": 5126, "count": 4, "type": "VEC2"],
                ["bufferView": 2, "componentType": 5123, "count": 6, "type": "SCALAR"]
            ]
        ]

        var jsonBytes = try JSONSerialization.data(withJSONObject: gltfJSON, options: [])
        while jsonBytes.count % 4 != 0 { jsonBytes.append(0x20) } // space-pad JSON chunk per GLB spec

        var glb = Data()
        func appendU32(_ v: UInt32) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { glb.append(contentsOf: $0) }
        }
        let totalLen = UInt32(12 + 8 + jsonBytes.count + 8 + bin.count)
        appendU32(0x46546C67) // "glTF"
        appendU32(2)          // version 2
        appendU32(totalLen)
        appendU32(UInt32(jsonBytes.count))
        appendU32(0x4E4F534A) // "JSON"
        glb.append(jsonBytes)
        appendU32(UInt32(bin.count))
        appendU32(0x004E4942) // "BIN\0"
        glb.append(bin)

        let glbURL = tempDir.appendingPathComponent("conifer.glb")
        try glb.write(to: glbURL)

        let loadedGLB = try PBRAssetLoader.loadModel(from: glbURL)
        XCTAssertEqual(loadedGLB.submeshes.count, 2, "Both regular and mirrored glTF nodes should emit submeshes")
        XCTAssertEqual(loadedGLB.totalTriangleCount, 4)
        XCTAssertEqual(loadedGLB.submeshes[0].material.alphaMode, .mask)
        XCTAssertTrue(loadedGLB.submeshes[0].material.doubleSided)
        XCTAssertNotNil(loadedGLB.submeshes[0].material.baseColorTexture)
        XCTAssertNotNil(loadedGLB.submeshes[0].material.normalTexture)
        XCTAssertNotNil(loadedGLB.submeshes[0].material.metallicRoughnessTexture)

        let normGLB = loadedGLB.normalized(targetHeight: AssetSlot.conifer.defaultTargetHeight, groundAlign: true)
        XCTAssertEqual(normGLB.boundsMin.y, 0.0, accuracy: 1e-4, "Ground-aligned model must seat minY at 0")
        XCTAssertEqual(normGLB.size.y, AssetSlot.conifer.defaultTargetHeight, accuracy: 1e-3)
        // Verify P0-3 tangent handedness: unmirrored +Z quad with top-left UV must produce tangent (+1,0,0) with w == +1.0!
        XCTAssertEqual(loadedGLB.submeshes[0].vertices[0].normal.z, 1.0, accuracy: 1e-3)
        XCTAssertEqual(loadedGLB.submeshes[0].vertices[0].tangent.x, 1.0, accuracy: 1e-3)
        XCTAssertEqual(loadedGLB.submeshes[0].vertices[0].tangent.w, 1.0, accuracy: 1e-3, "glTF/OpenGL generated tangent handedness must be +1")
        // Verify mirrored (-X) node flipped winding so its geometric normal still points +Z AND flipped tangent handedness!
        let mSub = loadedGLB.submeshes[1]
        let mE1 = mSub.vertices[Int(mSub.indices[1])].position - mSub.vertices[Int(mSub.indices[0])].position
        let mE2 = mSub.vertices[Int(mSub.indices[2])].position - mSub.vertices[Int(mSub.indices[0])].position
        XCTAssertGreaterThan(simd_cross(mE1, mE2).z, 0.0, "Mirrored glTF node must flip triangle winding to preserve outward +Z front face")
        XCTAssertEqual(mSub.vertices[0].tangent.w, -1.0, accuracy: 1e-3, "Mirrored glTF node must flip tangent handedness")
        for sub in normGLB.submeshes {
            for v in sub.vertices {
                XCTAssertEqual(simd_length(v.normal), 1.0, accuracy: 1e-3)
                let t3 = SIMD3<Float>(v.tangent.x, v.tangent.y, v.tangent.z)
                XCTAssertEqual(simd_length(t3), 1.0, accuracy: 1e-3)
                XCTAssertLessThan(abs(simd_dot(v.normal, t3)), 1e-3, "Generated tangents must be orthogonal to normals")
            }
        }

        // Verify Data subslice safety (non-zero startIndex must not trap)
        var prefixedGLB = Data([0xAA, 0xBB, 0xCC, 0xDD])
        prefixedGLB.append(glb)
        let subsliceGLB = try GLTF2Parser.parseGLB(data: prefixedGLB.dropFirst(4), name: "SliceTest")
        XCTAssertEqual(subsliceGLB.totalTriangleCount, 4)

        // Verify P1-6 flat model normalization does not explode scale 10,000x
        let flatModel = PBRModelData(name: "FlatPlane", submeshes: [PBRSubmeshData(
            vertices: [
                PBRAssetVertex(position: SIMD3<Float>(-1, 0, -1), normal: SIMD3<Float>(0, 1, 0)),
                PBRAssetVertex(position: SIMD3<Float>( 1, 0, -1), normal: SIMD3<Float>(0, 1, 0)),
                PBRAssetVertex(position: SIMD3<Float>( 1, 0,  1), normal: SIMD3<Float>(0, 1, 0))
            ],
            indices: [0, 1, 2],
            material: PBRMaterialData()
        )])
        let normFlat = flatModel.normalized(targetHeight: 2.0, groundAlign: true)
        XCTAssertEqual(normFlat.size.x, 2.0, accuracy: 1e-3, "Flat model should normalize using max horizontal extent")

        // 3. Build a real USDA 1.0 UsdPreviewSurface + UsdUVTexture asset with real texture-backed PBR maps
        //    (exercises MDLTexture.imageFromTexture() + takeUnretainedValue() across repeated autoreleasepools -> P0-1!)
        let basePNGURL = tempDir.appendingPathComponent("bear_base.png")
        let roughPNGURL = tempDir.appendingPathComponent("bear_rough.png")
        let metalPNGURL = tempDir.appendingPathComponent("bear_metal.png")
        try albedoPNG.write(to: basePNGURL)
        try makePNG(r: 80, g: 80, b: 80, a: 255).write(to: roughPNGURL)
        try makePNG(r: 200, g: 200, b: 200, a: 255).write(to: metalPNGURL)

        let usdaText = """
        #usda 1.0
        (
            defaultPrim = "BearRoot"
            upAxis = "Y"
        )

        def Xform "BearRoot"
        {
            def Mesh "BearBox" (
                prepend apiSchemas = ["MaterialBindingAPI"]
            )
            {
                rel material:binding = </BearRoot/Materials/BearPBR>
                int[] faceVertexCounts = [3, 3]
                int[] faceVertexIndices = [0, 1, 2, 0, 2, 3]
                point3f[] points = [(-0.5, 0.0, 0.0), (0.5, 0.0, 0.0), (0.5, 1.5, 0.0), (-0.5, 1.5, 0.0)]
                normal3f[] normals = [(0, 0, 1), (0, 0, 1), (0, 0, 1), (0, 0, 1)]
                texCoord2f[] primvars:st = [(0, 0), (1, 0), (1, 1), (0, 1)] (
                    interpolation = "vertex"
                )
            }

            def Scope "Materials"
            {
                def Material "BearPBR"
                {
                    token outputs:surface.connect = </BearRoot/Materials/BearPBR/PreviewSurface.outputs:surface>

                    def Shader "PreviewSurface"
                    {
                        uniform token info:id = "UsdPreviewSurface"
                        color3f inputs:diffuseColor.connect = </BearRoot/Materials/BearPBR/DiffuseTex.outputs:rgb>
                        float inputs:roughness.connect = </BearRoot/Materials/BearPBR/RoughTex.outputs:r>
                        float inputs:metallic.connect = </BearRoot/Materials/BearPBR/MetalTex.outputs:r>
                        token outputs:surface
                    }

                    def Shader "STReader"
                    {
                        uniform token info:id = "UsdPrimvarReader_float2"
                        string inputs:varname = "st"
                        float2 outputs:result
                    }

                    def Shader "DiffuseTex"
                    {
                        uniform token info:id = "UsdUVTexture"
                        asset inputs:file = @./bear_base.png@
                        float2 inputs:st.connect = </BearRoot/Materials/BearPBR/STReader.outputs:result>
                        float3 outputs:rgb
                    }

                    def Shader "RoughTex"
                    {
                        uniform token info:id = "UsdUVTexture"
                        asset inputs:file = @./bear_rough.png@
                        float2 inputs:st.connect = </BearRoot/Materials/BearPBR/STReader.outputs:result>
                        float outputs:r
                    }

                    def Shader "MetalTex"
                    {
                        uniform token info:id = "UsdUVTexture"
                        asset inputs:file = @./bear_metal.png@
                        float2 inputs:st.connect = </BearRoot/Materials/BearPBR/STReader.outputs:result>
                        float outputs:r
                    }
                }
            }
        }
        """
        let usdaURL = tempDir.appendingPathComponent("bear.usda")
        try usdaText.data(using: .utf8)!.write(to: usdaURL)

        // Repeatedly load textured USD inside autoreleasepool to prove zero takeRetainedValue over-release crash (P0-1)!
        var loadedUSD: PBRModelData?
        for _ in 0..<12 {
            autoreleasepool {
                loadedUSD = try? PBRAssetLoader.loadModel(from: usdaURL)
            }
        }
        let usdModel = try XCTUnwrap(loadedUSD, "Textured USD asset must load cleanly without over-release")
        XCTAssertEqual(usdModel.totalTriangleCount, 2, "USDA mesh should load both triangles")
        XCTAssertNotNil(usdModel.submeshes[0].material.baseColorTexture, "USD baseColor texture must be extracted")
        XCTAssertNotNil(usdModel.submeshes[0].material.metallicRoughnessTexture, "USD metallic+roughness must be packed")
        let normUSD = usdModel.normalized(targetHeight: AssetSlot.bear.defaultTargetHeight, groundAlign: true)
        XCTAssertEqual(normUSD.boundsMin.y, 0.0, accuracy: 1e-4)
        XCTAssertEqual(normUSD.size.y, AssetSlot.bear.defaultTargetHeight, accuracy: 1e-3)

        // Verify packMetallicRoughness actual G (roughness) and B (metallic) pixel bytes for BOTH grayscale & ORM-packed textures!
        let metalCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(XCTUnwrap(CGImageSourceCreateWithData(try makePNG(r: 200, g: 200, b: 200, a: 255) as CFData, nil)), 0, nil))
        let roughCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(XCTUnwrap(CGImageSourceCreateWithData(try makePNG(r: 80, g: 80, b: 80, a: 255) as CFData, nil)), 0, nil))
        let packedGray = try XCTUnwrap(PBRAssetLoader.packMetallicRoughness(
            metallicImage: metalCG, roughnessImage: roughCG, defaultMetallic: 0, defaultRoughness: 1
        ))
        let ormCG = try XCTUnwrap(CGImageSourceCreateImageAtIndex(XCTUnwrap(CGImageSourceCreateWithData(try makePNG(r: 255, g: 90, b: 210, a: 255) as CFData, nil)), 0, nil))
        let packedORM = try XCTUnwrap(PBRAssetLoader.packMetallicRoughness(
            metallicImage: ormCG, roughnessImage: ormCG, defaultMetallic: 0, defaultRoughness: 1
        ))
        func samplePixel(_ img: CGImage) -> (r: UInt8, g: UInt8, b: UInt8) {
            var px = [UInt8](repeating: 0, count: 4)
            let ctx = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue).rawValue)!
            ctx.draw(img, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            return (px[0], px[1], px[2])
        }
        let grayPx = samplePixel(packedGray)
        XCTAssertEqual(Int(grayPx.g), 80, accuracy: 3, "Packed G channel must carry roughness")
        XCTAssertEqual(Int(grayPx.b), 200, accuracy: 3, "Packed B channel must carry metallic")
        let ormPx = samplePixel(packedORM)
        XCTAssertEqual(Int(ormPx.g), 90, accuracy: 3, "ORM-packed roughness must read G channel directly")
        XCTAssertEqual(Int(ormPx.b), 210, accuracy: 3, "ORM-packed metallic must read B channel directly")

        // 4. Malformed glTF / GLB safety tests (P0-4: must throw cleanly instead of trapping!)
        XCTAssertThrowsError(try GLTF2Parser.parseGLB(data: Data([0x67, 0x6C, 0x54, 0x46, 2, 0, 0, 0, 99, 0, 0, 0])))
        let overflowJSON: [String: Any] = [
            "asset": ["version": "2.0"],
            "scenes": [["nodes": [0]]],
            "nodes": [["mesh": 0, "children": [0]]], // cyclic self-child + overflowing accessor count!
            "meshes": [["primitives": [["attributes": ["POSITION": 0]]]]],
            "buffers": [["byteLength": 16, "uri": "data:application/octet-stream;base64,AAAAAAAAAAAAAAAAAAAAAA=="]],
            "bufferViews": [["buffer": 0, "byteOffset": 0, "byteLength": 16], ["buffer": 0, "byteOffset": 0, "byteLength": -8]],
            "images": [["bufferView": 1]],
            "accessors": [["bufferView": 0, "componentType": 5126, "count": 4611686018427387904, "type": "VEC3"]]
        ]
        let overflowURL = tempDir.appendingPathComponent("malformed.gltf")
        try JSONSerialization.data(withJSONObject: overflowJSON).write(to: overflowURL)
        XCTAssertThrowsError(try PBRAssetLoader.loadModel(from: overflowURL), "Overflowing accessor count must throw, not trap")

        // 5. Verify AssetCatalog discovery + manifest overrides + path-traversal protection
        let manifestJSON = """
        {
          "conifer": { "targetHeight": 12.0, "yawDegrees": 45.0 },
          "stag": { "file": "../../etc/passwd" }
        }
        """
        try manifestJSON.data(using: .utf8)!.write(to: tempDir.appendingPathComponent("assets.json"))
        let discovered = AssetCatalog.discoverAssets(searchDirectories: [tempDir])
        XCTAssertEqual(discovered[.conifer]?.url.lastPathComponent, "conifer.glb")
        XCTAssertEqual(discovered[.conifer]?.targetHeight, 12.0)
        XCTAssertEqual(discovered[.conifer]?.yawDegrees, 45.0)
        XCTAssertEqual(discovered[.bear]?.url.lastPathComponent, "bear.usda")
        XCTAssertNil(discovered[.stag], "Path traversal entries in assets.json must be rejected")

        // 6. End-to-end GPU upload, P0-2 front-face CCW culling pixel check, AND full HDR + 3-Cascade CSM scene render!
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))

        // Render a single-sided CCW quad facing +Z from front (must be brightly lit!) AND from back (must be culled black!)
        let singleSidedQuad = PBRModelData(name: "SingleSidedQuad", submeshes: [PBRSubmeshData(
            vertices: [
                PBRAssetVertex(position: SIMD3<Float>(-1, -1, 0), normal: SIMD3<Float>(0, 0, 1), tangent: SIMD4<Float>(1, 0, 0, 1), uv: SIMD2<Float>(0, 1)),
                PBRAssetVertex(position: SIMD3<Float>( 1, -1, 0), normal: SIMD3<Float>(0, 0, 1), tangent: SIMD4<Float>(1, 0, 0, 1), uv: SIMD2<Float>(1, 1)),
                PBRAssetVertex(position: SIMD3<Float>( 1,  1, 0), normal: SIMD3<Float>(0, 0, 1), tangent: SIMD4<Float>(1, 0, 0, 1), uv: SIMD2<Float>(1, 0)),
                PBRAssetVertex(position: SIMD3<Float>(-1,  1, 0), normal: SIMD3<Float>(0, 0, 1), tangent: SIMD4<Float>(1, 0, 0, 1), uv: SIMD2<Float>(0, 0))
            ],
            indices: [0, 1, 2, 0, 2, 3],
            material: PBRMaterialData(baseColorFactor: SIMD4<Float>(0.85, 0.85, 0.85, 1.0), metallicFactor: 0.0, roughnessFactor: 0.7, doubleSided: false)
        )])
        func centerLuma(_ img: NSImage?) -> Double {
            guard let tiff = img?.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff),
                  let c = rep.colorAt(x: rep.pixelsWide / 2, y: rep.pixelsHigh / 2)?.usingColorSpace(.sRGB) else { return -1 }
            return 0.2126 * Double(c.redComponent) + 0.7152 * Double(c.greenComponent) + 0.0722 * Double(c.blueComponent)
        }
        let frontImg = renderer.renderStandalonePBRModel(
            singleSidedQuad, cameraPos: SIMD3<Float>(0, 0, 2.5), lookTarget: .zero, sunDir: SIMD3<Float>(0, 0.5, 1.0), width: 64, height: 64
        )
        let backImg = renderer.renderStandalonePBRModel(
            singleSidedQuad, cameraPos: SIMD3<Float>(0, 0, -2.5), lookTarget: .zero, sunDir: SIMD3<Float>(0, 0.5, -1.0), width: 64, height: 64
        )
        XCTAssertGreaterThan(centerLuma(frontImg), 0.35, "Single-sided CCW front face must be drawn and brightly lit (P0-2)")
        XCTAssertLessThan(centerLuma(backImg), 0.03, "Single-sided CCW back face must be culled cleanly (P0-2)")

        let loadedCount = renderer.reloadCustomAssets(searchDirectories: [tempDir])
        XCTAssertEqual(loadedCount, 2)
        XCTAssertTrue(renderer.loadedCustomAssetSlots.contains(.conifer))
        XCTAssertTrue(renderer.loadedCustomAssetSlots.contains(.bear))

        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let snap = RideRenderSnapshot(
            elapsed: 120.0, distance: 450.0, physicalElevation: 12.0, grade: 0.04, speedMS: 9.5,
            targetWatts: 200.0, actualWatts: 200.0, ftp: 250.0, cadenceRPM: 86.0, zone: .tempo,
            style: .alpineHigh, isPaused: false, visualTime: 120.0
        )
        let rendered = renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180)
        XCTAssertNotNil(rendered, "Live HDR + 3-Cascade CSM render with active GLB + USD PBR overrides should succeed")
    }

    func testWorldPBRTextureLibraryLoadsAllSevenMipmappedSlices() throws {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw XCTSkip("No Metal GPU available in this environment")
        }

        let lib = WorldPBRTextureLibrary(device: device, commandQueue: queue)
        XCTAssertEqual(lib.loadedSliceCount, WorldPBRMaterial.allCases.count, "All 7 bundled CC0 PBR surface texture sets must load")
        XCTAssertEqual(lib.loadedFoliageSliceCount, FoliagePBRMaterial.allCases.count, "All 3 bundled CC0 botanical foliage PBR sets must load")
        XCTAssertEqual(lib.textureResolution, 1024)
        XCTAssertEqual(lib.albedoArray.textureType, .type2DArray)
        XCTAssertEqual(lib.albedoArray.arrayLength, 7)
        XCTAssertEqual(lib.albedoArray.pixelFormat, .rgba8Unorm_srgb)
        XCTAssertEqual(lib.albedoArray.mipmapLevelCount, 11)
        XCTAssertEqual(lib.normalArray.pixelFormat, .rgba8Unorm)
        XCTAssertEqual(lib.normalArray.mipmapLevelCount, 11)
        XCTAssertEqual(lib.armArray.pixelFormat, .rgba8Unorm)
        XCTAssertEqual(lib.armArray.mipmapLevelCount, 11)
        XCTAssertEqual(lib.foliageAlbedoArray.textureType, .type2DArray)
        XCTAssertEqual(lib.foliageAlbedoArray.arrayLength, 3)
        XCTAssertEqual(lib.foliageAlbedoArray.pixelFormat, .rgba8Unorm_srgb)
        XCTAssertEqual(lib.foliageAlbedoArray.mipmapLevelCount, 11)
        XCTAssertEqual(lib.foliageNormalArray.pixelFormat, .rgba8Unorm)
        XCTAssertEqual(lib.foliageArmArray.pixelFormat, .rgba8Unorm)

        // Read back the 1x1 top mip (level 10) of normalArray AND albedoArray for every slice to confirm hardware mip
        // generation, verify linear normal-map bytes were not gamma-altered, and verify sRGB albedo luminance ordering.
        let readNormalDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        readNormalDesc.textureType = .type2DArray
        readNormalDesc.arrayLength = 7
        readNormalDesc.storageMode = .shared
        let readTex = try XCTUnwrap(device.makeTexture(descriptor: readNormalDesc))

        let readAlbedoDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 1, height: 1, mipmapped: false)
        readAlbedoDesc.textureType = .type2DArray
        readAlbedoDesc.arrayLength = 7
        readAlbedoDesc.storageMode = .shared
        let readAlbedoTex = try XCTUnwrap(device.makeTexture(descriptor: readAlbedoDesc))

        let cmd = try XCTUnwrap(queue.makeCommandBuffer())
        let blit = try XCTUnwrap(cmd.makeBlitCommandEncoder())
        for slice in 0..<7 {
            blit.copy(
                from: lib.normalArray, sourceSlice: slice, sourceLevel: 10, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                to: readTex, destinationSlice: slice, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
            )
            blit.copy(
                from: lib.albedoArray, sourceSlice: slice, sourceLevel: 10, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                to: readAlbedoTex, destinationSlice: slice, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0)
            )
        }
        blit.endEncoding()
        cmd.commit()
        cmd.waitUntilCompleted()

        var meanAlbedoLuma: [WorldPBRMaterial: Double] = [:]
        for mat in WorldPBRMaterial.allCases {
            var px = [UInt8](repeating: 0, count: 4)
            readTex.getBytes(&px, bytesPerRow: 4, bytesPerImage: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, slice: mat.rawValue)
            let nx = Double(px[0]) / 255.0
            let ny = Double(px[1]) / 255.0
            let nz = Double(px[2]) / 255.0
            XCTAssertGreaterThan(nx, 0.35, "\(mat.filePrefix) normal avg X should be near neutral 0.5 (no gamma corruption)")
            XCTAssertLessThan(nx, 0.65, "\(mat.filePrefix) normal avg X should be near neutral 0.5")
            XCTAssertGreaterThan(ny, 0.35, "\(mat.filePrefix) normal avg Y should be near neutral 0.5 (no gamma corruption)")
            XCTAssertLessThan(ny, 0.65, "\(mat.filePrefix) normal avg Y should be near neutral 0.5")
            XCTAssertGreaterThan(nz, 0.72, "\(mat.filePrefix) normal avg Z should point strongly outward")

            var apx = [UInt8](repeating: 0, count: 4)
            readAlbedoTex.getBytes(&apx, bytesPerRow: 4, bytesPerImage: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, slice: mat.rawValue)
            let luma = (0.2126 * Double(apx[0]) + 0.7152 * Double(apx[1]) + 0.0722 * Double(apx[2])) / 255.0
            XCTAssertGreaterThan(luma, 0.15, "\(mat.filePrefix) sRGB albedo should decode to non-dark surface brightness")
            meanAlbedoLuma[mat] = luma
        }
        XCTAssertGreaterThan(meanAlbedoLuma[.snow] ?? 0, 0.60, "Snow sRGB albedo should stay bright neutral white (no double-gamma darkening)")
        XCTAssertGreaterThan(meanAlbedoLuma[.snow] ?? 0, (meanAlbedoLuma[.bark] ?? 1) + 0.25, "Snow should be significantly brighter than pine bark")

        // Verify the exact 2x2 Jacobian cotangent frame math used by perturbNormalCotangent across front, mirrored, and tube orientations
        func cotangentBasis(
            baseN: SIMD3<Float>, dPdx: SIMD3<Float>, dPdy: SIMD3<Float>, dUVdx: SIMD2<Float>, dUVdy: SIMD2<Float>
        ) -> (T: SIMD3<Float>, B: SIMD3<Float>) {
            let det = dUVdx.x * dUVdy.y - dUVdx.y * dUVdy.x
            let invDet = 1.0 / det
            var tRaw = (dPdx * dUVdy.y - dPdy * dUVdx.y) * invDet
            var bRaw = (dPdx * dUVdy.x - dPdy * dUVdx.x) * invDet
            tRaw -= baseN * simd_dot(tRaw, baseN)
            bRaw -= baseN * simd_dot(bRaw, baseN)
            return (simd_normalize(tRaw), simd_normalize(bRaw))
        }
        // Front wall (+Z): +U -> +X, -V -> +Y
        let frontBasis = cotangentBasis(baseN: SIMD3(0, 0, 1), dPdx: SIMD3(1, 0, 0), dPdy: SIMD3(0, -1, 0), dUVdx: SIMD2(1, 0), dUVdy: SIMD2(0, 1))
        XCTAssertGreaterThan(simd_dot(frontBasis.T, SIMD3(1, 0, 0)), 0.999)
        XCTAssertGreaterThan(simd_dot(frontBasis.B, SIMD3(0, 1, 0)), 0.999)
        // Mirrored opposite bridge wall (+Z normal with +U running left toward -X): T must flip to -X while B stays +Y
        let mirroredBasis = cotangentBasis(baseN: SIMD3(0, 0, 1), dPdx: SIMD3(1, 0, 0), dPdy: SIMD3(0, -1, 0), dUVdx: SIMD2(-1, 0), dUVdy: SIMD2(0, 1))
        XCTAssertGreaterThan(simd_dot(mirroredBasis.T, SIMD3(-1, 0, 0)), 0.999)
        XCTAssertGreaterThan(simd_dot(mirroredBasis.B, SIMD3(0, 1, 0)), 0.999)
        // Cylindrical trunk at u=0 (normal +X, +U wraps toward +Z, -V climbs +Y): T must point +Z, B must point +Y
        let trunkBasis = cotangentBasis(baseN: SIMD3(1, 0, 0), dPdx: SIMD3(0, 0, 1), dPdy: SIMD3(0, -1, 0), dUVdx: SIMD2(2, 0), dUVdy: SIMD2(0, 0.52))
        XCTAssertGreaterThan(simd_dot(trunkBasis.T, SIMD3(0, 0, 1)), 0.999)
        XCTAssertGreaterThan(simd_dot(trunkBasis.B, SIMD3(0, 1, 0)), 0.999)

        // Verify foliage straight-alpha edge-bleed preservation (corner pixel alpha == 0 MUST still carry green RGB,
        // never premultiplied to black!) AND top-mip foliage alpha coverage + normal map integrity across all 3 slices.
        let readFolCornerDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm_srgb, width: 1, height: 1, mipmapped: false)
        readFolCornerDesc.textureType = .type2DArray
        readFolCornerDesc.arrayLength = 3
        readFolCornerDesc.storageMode = .shared
        let readFolCorner = try XCTUnwrap(device.makeTexture(descriptor: readFolCornerDesc))
        let readFolMip = try XCTUnwrap(device.makeTexture(descriptor: readFolCornerDesc))
        let readFolNormDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: 1, height: 1, mipmapped: false)
        readFolNormDesc.textureType = .type2DArray
        readFolNormDesc.arrayLength = 3
        readFolNormDesc.storageMode = .shared
        let readFolNorm = try XCTUnwrap(device.makeTexture(descriptor: readFolNormDesc))

        let folCmd = try XCTUnwrap(queue.makeCommandBuffer())
        let folBlit = try XCTUnwrap(folCmd.makeBlitCommandEncoder())
        for slice in 0..<3 {
            folBlit.copy(from: lib.foliageAlbedoArray, sourceSlice: slice, sourceLevel: 0, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                         sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                         to: readFolCorner, destinationSlice: slice, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            folBlit.copy(from: lib.foliageAlbedoArray, sourceSlice: slice, sourceLevel: 10, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                         sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                         to: readFolMip, destinationSlice: slice, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
            folBlit.copy(from: lib.foliageNormalArray, sourceSlice: slice, sourceLevel: 10, sourceOrigin: MTLOrigin(x: 0, y: 0, z: 0),
                         sourceSize: MTLSize(width: 1, height: 1, depth: 1),
                         to: readFolNorm, destinationSlice: slice, destinationLevel: 0, destinationOrigin: MTLOrigin(x: 0, y: 0, z: 0))
        }
        folBlit.endEncoding()
        folCmd.commit()
        folCmd.waitUntilCompleted()

        for fMat in FoliagePBRMaterial.allCases {
            var cornerPx = [UInt8](repeating: 0, count: 4)
            readFolCorner.getBytes(&cornerPx, bytesPerRow: 4, bytesPerImage: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, slice: fMat.rawValue)
            XCTAssertEqual(cornerPx[3], 0, "\(fMat.filePrefix) corner pixel should be transparent cutout")
            XCTAssertGreaterThan(Int(cornerPx[1]), 60, "\(fMat.filePrefix) transparent corner must preserve straight green edge-bleed RGB (no dark mipmap halo!)")

            var mipPx = [UInt8](repeating: 0, count: 4)
            readFolMip.getBytes(&mipPx, bytesPerRow: 4, bytesPerImage: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, slice: fMat.rawValue)
            let meanAlpha = Double(mipPx[3]) / 255.0
            XCTAssertGreaterThan(meanAlpha, 0.25, "\(fMat.filePrefix) foliage should have substantial opaque coverage")
            XCTAssertLessThan(meanAlpha, 0.75, "\(fMat.filePrefix) foliage should have airy alpha cutout gaps")

            var nPx = [UInt8](repeating: 0, count: 4)
            readFolNorm.getBytes(&nPx, bytesPerRow: 4, bytesPerImage: 4, from: MTLRegionMake2D(0, 0, 1, 1), mipmapLevel: 0, slice: fMat.rawValue)
            XCTAssertGreaterThan(Double(nPx[2]) / 255.0, 0.72, "\(fMat.filePrefix) normal Z must point strongly outward")
        }

        // Regression check: deciduous & birch canopies must use alpha-tested leaf cards exclusively (no opaque inner-core spheres
        // that appear as dark masses when looking up through airy foliage gaps!) and maintain a non-black lower-crown AO floor.
        let natureArch = NatureMeshBuilder.buildArchetypes()
        for (label, verts) in [("broadleaf", natureArch.broadleafVertices), ("birch", natureArch.birchVertices)] {
            let leafVerts = verts.filter { abs($0.extra.x - NatureMaterialID.broadleafFoliage.rawValue) < 0.1 }
            XCTAssertGreaterThan(leafVerts.count, 500, "\(label) should contain dense alpha-tested leaf spray cards")
            for v in leafVerts {
                XCTAssertGreaterThan(v.extra.w, 0.5, "\(label) canopy must not contain opaque solid inner-core geometry (extra.w <= 0.5)")
                XCTAssertGreaterThanOrEqual(v.extra.z, 0.40, "\(label) lower-crown leaf AO should stay above near-black floor")
            }
        }

        // Graceful fallback check when pointing at an empty directory (must never crash)
        let emptyDir = FileManager.default.temporaryDirectory.appendingPathComponent("RideEmptyPBR_\(UUID().uuidString)")
        let fallbackLib = WorldPBRTextureLibrary(device: device, commandQueue: queue, texturesDirectory: emptyDir)
        XCTAssertEqual(fallbackLib.loadedSliceCount, 0)
        XCTAssertEqual(fallbackLib.loadedFoliageSliceCount, 0)
        XCTAssertEqual(fallbackLib.albedoArray.arrayLength, 7)
        XCTAssertEqual(fallbackLib.foliageAlbedoArray.arrayLength, 3)
    }

    @MainActor
    func testRiderHeadTurnAndCameraGlanceLeftRight() throws {
        // 1. RideEngine keyboard hold state
        let engine = makeIsolatedEngine()
        XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 1e-5)

        engine.setLookLeftHeld(true)
        XCTAssertEqual(engine.lookYawTarget, -RideEngine.maxLookYawRadians, accuracy: 1e-5)
        XCTAssertEqual(engine.makeRenderSnapshot(frameDelta: 1.0 / 60.0).lookYaw, -RideEngine.maxLookYawRadians, accuracy: 1e-5)

        // Holding both left & right simultaneously cancels cleanly to straight ahead
        engine.setLookRightHeld(true)
        XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 1e-5)

        // Releasing left leaves right held
        engine.setLookLeftHeld(false)
        XCTAssertEqual(engine.lookYawTarget, RideEngine.maxLookYawRadians, accuracy: 1e-5)

        engine.resetLook()
        XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 1e-5)

        // 2. RiderAnimator 3rd-order critically-damped bell-curve velocity profile (smooth ease-in, peak, smooth ease-out, zero overshoot!)
        let animator = RiderAnimator()
        var pose = RiderPoseState()
        var rates: [Float] = []
        var prevYaw: Float = 0.0
        let dt60: Float = 1.0 / 60.0
        for stepIdx in 0..<60 {
            pose = animator.step(
                dt: dt60, cadenceRPM: 88, speedMS: 10.0, curvature: 0,
                powerFraction: 0.8, isPaused: false, visualTime: Float(stepIdx) * dt60, lookYawTarget: 0.92
            )
            rates.append((pose.lookYaw - prevYaw) / dt60)
            prevYaw = pose.lookYaw
            XCTAssertLessThanOrEqual(pose.lookYaw, 0.9205, "Critically-damped look must never overshoot target")
        }
        let initialRate = rates.first!
        let peakRate = rates.max()!
        let peakIndex = rates.firstIndex(of: peakRate)!
        let finalRate = rates.last!
        XCTAssertLessThan(initialRate, peakRate * 0.12, "Rotation rate must ease in smoothly from ~0 (not jump immediately to peak)")
        XCTAssertGreaterThan(peakIndex, 4, "Peak rotation rate should occur mid-turn after smooth ramp-up")
        XCTAssertLessThan(peakIndex, 22, "Peak rotation rate should occur in the first half of the glance")
        XCTAssertLessThan(finalRate, peakRate * 0.05, "Rotation rate must ease smoothly back down near 0 at the target")
        XCTAssertGreaterThan(pose.lookYaw, 0.88, "Rider lookYaw should smoothly reach right glance target within 1s")

        // Ease back smoothly to center and snap cleanly to 0.0
        for stepIdx in 0..<120 {
            pose = animator.step(
                dt: dt60, cadenceRPM: 88, speedMS: 10.0, curvature: 0,
                powerFraction: 0.8, isPaused: false, visualTime: 1.0 + Float(stepIdx) * dt60, lookYawTarget: 0.0
            )
            XCTAssertGreaterThanOrEqual(pose.lookYaw, -0.0005, "Returning to center must not overshoot past 0")
        }
        XCTAssertEqual(pose.lookYaw, 0.0, accuracy: 1e-4, "Releasing look should ease smoothly back to 0")

        // Extreme out-of-range targets clamp to comfortable human neck bounds
        let clampedSnap = RiderAnimator.snapPose(
            cadenceRPM: 88, speedMS: 10.0, curvature: 0, powerFraction: 0.8, lookYaw: 4.5
        )
        XCTAssertEqual(clampedSnap.lookYaw, 1.15, accuracy: 1e-4)

        // 3. RiderMeshBuilder physically turns the helmet nose (+X right for +lookYaw, -X left for -lookYaw)
        func helmetNoseX(lookYaw: Float) -> Float {
            let p = RiderAnimator.snapPose(
                cadenceRPM: 88, speedMS: 10.0, curvature: 0, powerFraction: 0.8, lookYaw: lookYaw
            )
            var verts: [RideVertex] = []
            RiderMeshBuilder.build(pose: p, into: &verts)
            // Front-most vertex of the head/helmet assembly (minimum Z, since rider faces -Z)
            let headVerts = verts.filter { $0.position.y > 1.48 }
            XCTAssertGreaterThan(headVerts.count, 50)
            let noseVert = headVerts.min(by: { $0.position.z < $1.position.z })!
            return noseVert.position.x
        }
        let leftNoseX = helmetNoseX(lookYaw: -0.92)
        let centerNoseX = helmetNoseX(lookYaw: 0.0)
        let rightNoseX = helmetNoseX(lookYaw: 0.92)
        XCTAssertGreaterThan(rightNoseX, centerNoseX + 0.02, "Positive lookYaw must turn head/helmet nose toward +X (right)")
        XCTAssertLessThan(leftNoseX, centerNoseX - 0.02, "Negative lookYaw must turn head/helmet nose toward -X (left)")
        XCTAssertEqual(leftNoseX + rightNoseX, centerNoseX * 2.0, accuracy: 0.015, "Left and right head turns should be symmetric")

        // 4. Signed chase-camera orbit & gaze direction check (positive yaw looks +right, orbits camera -right)
        let riderPos = SIMD3<Float>(0, 10, 0)
        let riderFwd = SIMD3<Float>(0, 0, -1)
        let riderRight = SIMD3<Float>(1, 0, 0)
        let lookPos = SIMD3<Float>(0, 10, -34)
        let camZero = MetalRideRenderer.computeChaseCamera(riderPosition: riderPos, riderTangent: riderFwd, lookPosition: lookPos, lookYaw: 0.0)
        let camTiny = MetalRideRenderer.computeChaseCamera(riderPosition: riderPos, riderTangent: riderFwd, lookPosition: lookPos, lookYaw: 0.001)
        let camRight = MetalRideRenderer.computeChaseCamera(riderPosition: riderPos, riderTangent: riderFwd, lookPosition: lookPos, lookYaw: 0.92)
        let camLeft  = MetalRideRenderer.computeChaseCamera(riderPosition: riderPos, riderTangent: riderFwd, lookPosition: lookPos, lookYaw: -0.92)
        XCTAssertLessThan(simd_length(camTiny.camPos - camZero.camPos), 0.02, "Camera orbit must be continuous across the 0.0005 threshold")
        XCTAssertGreaterThan(simd_dot(camRight.forward, riderRight), 0.55, "Positive lookYaw must pan camera gaze toward +right")
        XCTAssertLessThan(simd_dot(camRight.camPos - riderPos, riderRight), -3.0, "Positive lookYaw must orbit camera behind-left of rider")
        XCTAssertGreaterThan(simd_dot(camRight.gazeHorizFwd, riderRight), 0.55, "Shadow cascade forward must rotate right with gaze")
        XCTAssertLessThan(simd_dot(camLeft.forward, riderRight), -0.55, "Negative lookYaw must pan camera gaze toward -right (left)")
        XCTAssertGreaterThan(simd_dot(camLeft.camPos - riderPos, riderRight), 3.0, "Negative lookYaw must orbit camera behind-right of rider")

        // 5. End-to-end Metal renderer smoke test with lookYaw left, center, and right
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        func renderLook(_ yaw: Float) -> NSImage? {
            let snap = RideRenderSnapshot(
                elapsed: 120.0, distance: 450.0, physicalElevation: 12.0, grade: 0.04, speedMS: 9.5,
                targetWatts: 200.0, actualWatts: 200.0, ftp: 250.0, cadenceRPM: 86.0, zone: .tempo,
                style: .alpineHigh, isPaused: false, visualTime: 120.0, lookYaw: yaw
            )
            return renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180)
        }
        let imgCenter = try XCTUnwrap(renderLook(0.0))
        let imgLeft   = try XCTUnwrap(renderLook(-0.92))
        let imgRight  = try XCTUnwrap(renderLook(0.92))
        XCTAssertNotEqual(imgCenter.tiffRepresentation, imgLeft.tiffRepresentation, "Looking left must visibly pan the camera")
        XCTAssertNotEqual(imgCenter.tiffRepresentation, imgRight.tiffRepresentation, "Looking right must visibly pan the camera")
        XCTAssertNotEqual(imgLeft.tiffRepresentation, imgRight.tiffRepresentation, "Looking left and right must produce distinct views")
    }

    @MainActor
    func testRoadSignAndSoaringWingFlickerPrevention() throws {
        // 1. Road signs: every triangle must have outward CCW winding for backface culling,
        //    gateSpans must partition all vertices cleanly, and texture array must use linear-mipmapped sRGB.
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        XCTAssertFalse(course.gates.isEmpty)
        let signMesh = SectionSignBuilder.buildMesh(gates: course.gates)
        XCTAssertEqual(signMesh.gateCount, course.gates.count)
        XCTAssertEqual(signMesh.gateSpans.count, course.gates.count)
        XCTAssertEqual(signMesh.vertices.count % 3, 0)

        var expectedStart = 0
        for (idx, span) in signMesh.gateSpans.enumerated() {
            XCTAssertEqual(span.vertexStart, expectedStart, "Gate span \(idx) should start contiguously")
            XCTAssertGreaterThan(span.vertexCount, 0)
            XCTAssertEqual(span.vertexCount % 3, 0)
            XCTAssertEqual(span.distance, Float(course.gates[idx].distance), accuracy: 1e-3)
            expectedStart += span.vertexCount
        }
        XCTAssertEqual(expectedStart, signMesh.vertices.count)

        for t in stride(from: 0, to: signMesh.vertices.count, by: 3) {
            let v0 = signMesh.vertices[t]
            let v1 = signMesh.vertices[t + 1]
            let v2 = signMesh.vertices[t + 2]
            let geoN = simd_cross(v1.position - v0.position, v2.position - v0.position)
            let avgN = v0.normal + v1.normal + v2.normal
            XCTAssertGreaterThan(
                simd_dot(geoN, avgN), 0.0,
                "Sign triangle \(t / 3) must be wound outward CCW so backface culling never hides visible faces"
            )
        }

        // 2. Pterodactyl & Eagle wings + Eagle tail: single-sheet cambered membrane with consistent
        //    upward CCW winding and zero duplicate downward underside quads that Z-fight at distance.
        let archetypes = WildlifeSystem.buildArchetypes().meshes
        for species in [WildlifeSpecies.pterodactyl, WildlifeSpecies.eagle] {
            let verts = try XCTUnwrap(archetypes[species])
            XCTAssertEqual(verts.count % 3, 0)
            var wingTriCount = 0
            for t in stride(from: 0, to: verts.count, by: 3) {
                let v0 = verts[t]
                let v1 = verts[t + 1]
                let v2 = verts[t + 2]
                let chan = v0.uv.x
                let isWing = abs(abs(chan) - 1.0) < 0.01
                let isEagleTail = (species == .eagle) && abs(chan + 2.0) < 0.01
                if isWing || isEagleTail {
                    wingTriCount += 1
                    XCTAssertGreaterThan(v0.normal.y, 0.0, "\(species) wing/tail sheet must use single dorsal normal (ventral side flipped in fragment shader)")
                    let geoN = simd_cross(v1.position - v0.position, v2.position - v0.position)
                    XCTAssertGreaterThan(geoN.y, 0.0, "\(species) wing/tail triangle must have consistent upward CCW winding without self-overlap")
                }
            }
            XCTAssertGreaterThanOrEqual(wingTriCount, 24, "\(species) must still have full cambered wing geometry")
        }

        // 3. GPU check: sign textures use .rgba8Unorm_srgb with full mip chain and live render succeeds.
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue() else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let signTex = try XCTUnwrap(SectionSignBuilder.buildTextureArray(
            device: device, commandQueue: queue, gates: course.gates, ftp: 250.0, intensityBias: 1.0
        ))
        XCTAssertEqual(signTex.pixelFormat, .rgba8Unorm_srgb, "Road sign texture array must use sRGB for linear GPU mipmap filtering")
        XCTAssertGreaterThan(signTex.mipmapLevelCount, 1)

        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        let gateDist = max(0.0, (course.gates.first?.distance ?? 100.0) - 18.0)
        var densities = WildlifeDensitySettings.default
        densities[.pterodactyl] = 1.0
        densities[.eagle] = 1.0
        func renderSignFrame(ftp: Double) -> NSImage? {
            let snap = RideRenderSnapshot(
                elapsed: 60.0, distance: gateDist, physicalElevation: 10.0, grade: 0.03, speedMS: 10.0,
                targetWatts: 200.0, actualWatts: 200.0, ftp: ftp, cadenceRPM: 88.0, zone: .tempo,
                style: .alpineHigh, isPaused: false, visualTime: 60.0,
                wildlifeDensities: densities, sectionMarkerStyle: .roadSign
            )
            return renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180)
        }
        let imgFTP200 = try XCTUnwrap(renderSignFrame(ftp: 200.0))
        let imgFTP400 = try XCTUnwrap(renderSignFrame(ftp: 400.0))
        XCTAssertNotEqual(
            imgFTP200.tiffRepresentation, imgFTP400.tiffRepresentation,
            "Changing FTP must visibly change the rendered road sign face pixels (proving front face passes CCW backface culling)"
        )
    }

    @MainActor
    func testReversedZDepthPrecisionAndTemporalAntiAliasing() throws {
        // 1. Reversed-Z projection maps near -> 1.0, far -> 0.0, monotonically decreasing with depth
        let nearZ: Float = 0.4
        let farZ: Float = 1150.0
        let proj = MetalRideRenderer.perspectiveRightHandedReversedZ(
            fovYRadians: 62.0 * .pi / 180.0, aspect: 16.0 / 9.0, nearZ: nearZ, farZ: farZ
        )
        func ndcZ(atEyeDist d: Float) -> Float {
            let clip = proj * SIMD4<Float>(0, 0, -d, 1)
            return clip.z / clip.w
        }
        XCTAssertEqual(ndcZ(atEyeDist: nearZ), 1.0, accuracy: 1e-6, "Reversed-Z near plane must map to 1.0")
        XCTAssertEqual(ndcZ(atEyeDist: farZ), 0.0, accuracy: 1e-6, "Reversed-Z far plane must map to 0.0")

        let z10 = ndcZ(atEyeDist: 10.0)
        let z100 = ndcZ(atEyeDist: 100.0)
        let z300 = ndcZ(atEyeDist: 300.0)
        let z300_05 = ndcZ(atEyeDist: 300.05)
        let z600 = ndcZ(atEyeDist: 600.0)
        XCTAssertGreaterThan(z10, z100)
        XCTAssertGreaterThan(z100, z300)
        XCTAssertGreaterThan(z300, z300_05)
        XCTAssertGreaterThan(z300_05, z600)
        // Verify far float32 ULP precision: at 300m, 5cm separation must be cleanly distinguishable (> 100 ULPs in float32!)
        let ulpAt300 = z300.ulp
        let ulpGap = (z300 - z300_05) / ulpAt300
        XCTAssertGreaterThan(ulpGap, 100.0, "Reversed-Z must preserve high float32 depth resolution even at 300m")

        // 2. Subpixel projection jitter shifts NDC XY by exact pixel fraction without perturbing Z or W
        let jitterPx = SIMD2<Float>(0.25, -0.375)
        let width = 1000
        let height = 500
        let jProj = MetalRideRenderer.applyProjectionJitter(proj, jitterPixels: jitterPx, width: width, height: height)
        let pEye = SIMD4<Float>(2.5, -1.2, -50.0, 1.0)
        let cBase = proj * pEye
        let cJit  = jProj * pEye
        XCTAssertEqual(cJit.w, cBase.w, accuracy: 1e-6)
        XCTAssertEqual(cJit.z / cJit.w, cBase.z / cBase.w, accuracy: 1e-6, "Projection jitter must not alter depth")
        XCTAssertEqual(cJit.x / cJit.w - cBase.x / cBase.w, jitterPx.x * 2.0 / Float(width), accuracy: 1e-6)
        XCTAssertEqual(cJit.y / cJit.w - cBase.y / cBase.w, jitterPx.y * 2.0 / Float(height), accuracy: 1e-6)

        // 3. Multi-frame GPU TAA convergence & camera-cut reset verification
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let baseDist = max(0.0, (course.gates.first?.distance ?? 150.0) - 90.0)

        func rgbaBytes(from image: NSImage) -> [UInt8] {
            guard let cg = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return [] }
            let w = cg.width, h = cg.height
            var buf = [UInt8](repeating: 0, count: w * h * 4)
            let cs = CGColorSpaceCreateDeviceRGB()
            buf.withUnsafeMutableBytes { raw in
                if let ptr = raw.baseAddress,
                   let ctx = CGContext(
                    data: ptr, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                    space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                   ) {
                    ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
                }
            }
            return buf
        }
        func rmsDiff(_ a: [UInt8], _ b: [UInt8]) -> Double {
            guard a.count == b.count, !a.isEmpty else { return 0 }
            var sumSq: Double = 0
            for i in 0..<a.count {
                let d = Double(a[i]) - Double(b[i])
                sumSq += d * d
            }
            return sqrt(sumSq / Double(a.count))
        }

        // Static scene over 8 frames: only frame 0 resets history, and frame-to-frame jitter delta shrinks as TAA converges!
        let staticSnap = RideRenderSnapshot(
            elapsed: 30.0, distance: baseDist, physicalElevation: 10.0, grade: 0.03, speedMS: 12.0,
            targetWatts: 200.0, actualWatts: 200.0, ftp: 250.0, cadenceRPM: 88.0, zone: .tempo,
            style: .alpineHigh, isPaused: true, visualTime: 30.0, sectionMarkerStyle: .roadSign
        )
        var staticFrames: [[UInt8]] = []
        for _ in 0..<8 {
            let img = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: staticSnap, width: 320, height: 180, enableTAA: true))
            staticFrames.append(rgbaBytes(from: img))
        }
        XCTAssertEqual(renderer.taaResetCount, 1, "Continuous frames on the same camera must reset TAA history only on the initial frame")
        let initialStepDiff = rmsDiff(staticFrames[0], staticFrames[1])
        let lateStepDiff = rmsDiff(staticFrames[6], staticFrames[7])
        XCTAssertLessThan(lateStepDiff, initialStepDiff, "TAA accumulation should damp frame-to-frame Halton jitter delta as history converges")

        // Smooth forward motion (rider + static world reprojection): must not trigger a reset
        let movingSnap = RideRenderSnapshot(
            elapsed: 30.017, distance: baseDist + 0.20, physicalElevation: 10.01, grade: 0.03, speedMS: 12.0,
            targetWatts: 200.0, actualWatts: 200.0, ftp: 250.0, cadenceRPM: 88.0, zone: .tempo,
            style: .alpineHigh, isPaused: false, visualTime: 30.017, sectionMarkerStyle: .roadSign
        )
        let movingImg = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: movingSnap, width: 320, height: 180, enableTAA: true))
        XCTAssertEqual(renderer.taaResetCount, 1, "Smooth forward riding must preserve TAA history without resetting")
        XCTAssertNotEqual(staticFrames[7], rgbaBytes(from: movingImg))

        // Camera teleport + style switch must trigger a clean TAA history reset
        let cutSnap = RideRenderSnapshot(
            elapsed: 240.0, distance: baseDist + 400.0, physicalElevation: 45.0, grade: 0.07, speedMS: 8.5,
            targetWatts: 250.0, actualWatts: 250.0, ftp: 250.0, cadenceRPM: 82.0, zone: .threshold,
            style: .forestValley, isPaused: false, visualTime: 240.0, sectionMarkerStyle: .roadSign
        )
        let cutImg = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: cutSnap, width: 320, height: 180, enableTAA: true))
        XCTAssertEqual(renderer.taaResetCount, 2, "Camera teleport / style switch must reset TAA history")
        XCTAssertNotEqual(rgbaBytes(from: movingImg), rgbaBytes(from: cutImg))
    }

    @MainActor
    func testNewBirdSpeciesFlockAlarmAlightAndFeatureAffinity() throws {
        let newBirds: [WildlifeSpecies] = [.crow, .jay, .bluebird, .wren, .vulture]

        // 1. Category membership, AssetSlot mapping, WildlifeDensitySettings control & upward CCW single-sheet wings/tails
        var settings = WildlifeDensitySettings.default
        for sp in newBirds {
            XCTAssertEqual(sp.category, .birds)
            XCTAssertNotNil(AssetSlot(wildlifeSpecies: sp))
            settings[sp] = 0.75
            XCTAssertEqual(settings[sp], 0.75, accuracy: 1e-6)
        }
        settings.setCategory(.birds, to: 0.0)
        for sp in newBirds {
            XCTAssertEqual(settings[sp], 0.0, accuracy: 1e-6)
        }

        let archetypes = WildlifeSystem.buildArchetypes().meshes
        for sp in newBirds {
            let verts = try XCTUnwrap(archetypes[sp])
            XCTAssertGreaterThan(verts.count, 120, "\(sp) should have detailed sculpted geometry")
            XCTAssertEqual(verts.count % 3, 0)
            var sheetTris = 0
            for t in stride(from: 0, to: verts.count, by: 3) {
                let v0 = verts[t], v1 = verts[t + 1], v2 = verts[t + 2]
                let chan = v0.uv.x
                let isWingOrTail = abs(abs(chan) - 1.0) < 0.01 || abs(chan + 2.0) < 0.01
                if isWingOrTail {
                    sheetTris += 1
                    XCTAssertGreaterThan(v0.normal.y, 0.0, "\(sp) wing/tail must use single dorsal sheet")
                    let geoN = simd_cross(v1.position - v0.position, v2.position - v0.position)
                    XCTAssertGreaterThan(geoN.y, 0.0, "\(sp) wing/tail triangle must be wound upward CCW")
                }
            }
            XCTAssertGreaterThanOrEqual(sheetTris, 12, "\(sp) must include single-sheet wings & tail")
        }

        // 2. Feature affinity across both Alpine High and Forest Valley
        let course = CourseGenerator.generate(from: Workout.arcadeShowcase)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        let forestData = NatureMeshBuilder.buildCourseData(course: course)

        for (label, data) in [("Alpine High", alpineData), ("Forest Valley", forestData)] {
            let crowPlans = data.wildlife.flockPlans[.crow] ?? []
            let jayPlans  = data.wildlife.flockPlans[.jay] ?? []
            XCTAssertGreaterThan(crowPlans.count, 10, "\(label) should spawn crow flocks")
            XCTAssertGreaterThan(jayPlans.count, 10, "\(label) should spawn mountain jay flocks")
            XCTAssertTrue(crowPlans.contains(where: { $0.isRoadPerch }), "\(label) should have road-perched crow flocks")
            XCTAssertTrue((crowPlans + jayPlans).contains(where: { $0.isTreePerch }), "\(label) should perch corvid flocks in real tree crowns")

            for plan in crowPlans + jayPlans {
                let span = simd_length(plan.alightPosition - plan.perchPosition)
                XCTAssertGreaterThan(span, 20.0, "\(label) flushed corvid must fly to a distinct destination perch")
            }

            let bluebirds = data.wildlife.instances[.bluebird] ?? []
            let wrens     = data.wildlife.instances[.wren] ?? []
            let vultures  = data.wildlife.instances[.vulture] ?? []
            XCTAssertGreaterThan(bluebirds.count, 8, "\(label) should populate bluebird pairs & singletons")
            XCTAssertGreaterThan(wrens.count, 8, "\(label) should populate alpine wren pairs & singletons")
            XCTAssertGreaterThan(vultures.count, 4, "\(label) should populate high-soaring vulture kettles")

            // Vultures must soar high above the road in wide thermal orbits
            for v in vultures {
                let s = course.sample(atDistance: Double(v.motionParams.w))
                let altAboveRoad = v.positionAndScale.y - s.position.y
                XCTAssertGreaterThan(altAboveRoad, 35.0, "\(label) vultures must soar high overhead")
                XCTAssertGreaterThan(v.motionParams.y, 24.0, "\(label) vultures must circle wide thermal orbits")
            }
        }

        // 3. Interactive WildlifeFlockSimulator alarm -> staggered flush -> pause-proof flight -> alight -> scrub reset
        let testPlans = try XCTUnwrap(forestData.wildlife.flockPlans[.crow]).filter { $0.flockID == (forestData.wildlife.flockPlans[.crow]?.first?.flockID ?? -1) }
        XCTAssertGreaterThanOrEqual(testPlans.count, 3)
        let firstPlan = testPlans[0]
        let sim = WildlifeFlockSimulator()
        var out: [WildlifeInstance] = []

        // Far ahead -> all birds remain perched with folded wings (flightBlend == 0)
        let farDist = firstPlan.courseDistance - firstPlan.alarmDistance - 40.0
        sim.step(species: .crow, plans: testPlans, riderDist: farDist, dt: 0.016, minDist: farDist - 50, maxDist: farDist + 300, into: &out)
        XCTAssertEqual(out.count, testPlans.count)
        XCTAssertTrue(sim.phases(for: .crow).allSatisfy { $0 == .perched })
        XCTAssertTrue(out.allSatisfy { $0.behaviorParams.w == 0.0 })

        // Rider enters alarm distance -> birds start flushing, then PAUSE rider (riderDist stays constant!) and advance dt
        let triggerDist = firstPlan.courseDistance - firstPlan.alarmDistance + 4.0
        sim.step(species: .crow, plans: testPlans, riderDist: triggerDist, dt: 0.016, minDist: triggerDist - 50, maxDist: triggerDist + 300, into: &out)
        XCTAssertFalse(out.isEmpty)
        XCTAssertTrue(sim.phases(for: .crow).contains(where: { $0 == .flying || $0 == .reacting }))

        // Advance 1.5s while cyclist is completely stopped -> birds MUST keep flying in mid-air (never freeze!)
        for _ in 0..<30 {
            sim.step(species: .crow, plans: testPlans, riderDist: triggerDist, dt: 0.05, minDist: triggerDist - 50, maxDist: triggerDist + 300, into: &out)
        }
        XCTAssertFalse(out.isEmpty)
        XCTAssertTrue(sim.phases(for: .crow).contains(.flying), "Flushed corvids must keep flying even if cyclist pauses")
        let airborneCount = out.filter { $0.behaviorParams.w > 0.5 }.count
        XCTAssertGreaterThan(airborneCount, 0, "Mid-flight corvids must unfold wings (flightBlend > 0.5)")

        // Advance another 8s -> every bird finishes its arc and alights cleanly at alightPosition
        for _ in 0..<160 {
            sim.step(species: .crow, plans: testPlans, riderDist: triggerDist, dt: 0.05, minDist: triggerDist - 50, maxDist: triggerDist + 300, into: &out)
        }
        XCTAssertEqual(out.count, testPlans.count)
        XCTAssertTrue(sim.phases(for: .crow).allSatisfy { $0 == .alit }, "All flushed birds must alight cleanly at their destination perch")
        XCTAssertTrue(out.allSatisfy { $0.behaviorParams.w == 0.0 }, "Alit birds must fold wings cleanly")
        let firstOut = try XCTUnwrap(out.first)
        let pOut = SIMD3<Float>(firstOut.positionAndScale.x, firstOut.positionAndScale.y, firstOut.positionAndScale.z)
        XCTAssertLessThan(simd_length(pOut - firstPlan.alightPosition), 0.01)

        // Stateless evaluateSnapshot must agree on perched -> flying -> alit lifecycle
        var snapOut: [WildlifeInstance] = []
        WildlifeFlockSimulator.evaluateSnapshot(plans: testPlans, riderDist: farDist, minDist: farDist - 50, maxDist: farDist + 300, into: &snapOut)
        XCTAssertEqual(snapOut.count, testPlans.count)
        XCTAssertTrue(snapOut.allSatisfy { $0.behaviorParams.w == 0.0 })
        let midSnapDist = firstPlan.courseDistance - firstPlan.alarmDistance + 24.0
        WildlifeFlockSimulator.evaluateSnapshot(plans: testPlans, riderDist: midSnapDist, minDist: midSnapDist - 50, maxDist: midSnapDist + 300, into: &snapOut)
        XCTAssertTrue(snapOut.contains(where: { $0.behaviorParams.w > 0.5 }), "evaluateSnapshot should show mid-flight birds after alarm trigger")

        // Scrubbing far backward resets flock to perched cleanly
        sim.step(species: .crow, plans: testPlans, riderDist: farDist - 10.0, dt: 0.016, minDist: farDist - 60, maxDist: farDist + 300, into: &out)
        XCTAssertTrue(sim.phases(for: .crow).allSatisfy { $0 == .perched })

        // 4. End-to-end Metal render check: enabling a road-perched crow flock visibly draws birds onto the frame!
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        let roadCrow = try XCTUnwrap(forestData.wildlife.flockPlans[.crow]?.first(where: { $0.isRoadPerch }))
        let viewDist = max(0.0, Double(roadCrow.courseDistance - roadCrow.alarmDistance - 12.0))
        var allBirds = WildlifeDensitySettings.uniform(0.0)
        for sp in newBirds { allBirds[sp] = 1.0 }
        let snapOff = RideRenderSnapshot(
            elapsed: 40.0, distance: viewDist, physicalElevation: 12.0, grade: 0.03, speedMS: 10.5,
            targetWatts: 200.0, actualWatts: 200.0, ftp: 250.0, cadenceRPM: 88.0, zone: .tempo,
            style: .forestValley, isPaused: false, visualTime: 40.0, wildlifeDensities: .uniform(0.0)
        )
        let snapOn = RideRenderSnapshot(
            elapsed: 40.0, distance: viewDist, physicalElevation: 12.0, grade: 0.03, speedMS: 10.5,
            targetWatts: 200.0, actualWatts: 200.0, ftp: 250.0, cadenceRPM: 88.0, zone: .tempo,
            style: .forestValley, isPaused: false, visualTime: 40.0, wildlifeDensities: allBirds
        )
        let imgOff = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapOff, width: 320, height: 180))
        let imgOn  = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapOn, width: 320, height: 180))
        XCTAssertNotEqual(imgOff.tiffRepresentation, imgOn.tiffRepresentation, "Enabling new bird species must visibly render birds in the scene")
    }

    @MainActor
    func testDeskSimulatorFreezeSuspendsTimersAndRenderLoop() {
        let engine = makeIsolatedEngine(workout: .arcadeShowcase)
        defer {
            engine.unfreeze()
            engine.trainerMode = .simulator
        }

        // Initial Desk Simulator state: active timers, freeze available
        XCTAssertEqual(engine.trainerMode, .simulator)
        XCTAssertTrue(engine.canFreeze)
        XCTAssertFalse(engine.isFrozen)
        XCTAssertTrue(engine.isClockRunning)
        XCTAssertTrue(engine.simulatedTrainer.isRunning)

        // Advance simulation & visual clock, then hold look-left before freezing
        engine.advanceClock(dt: 4.0)
        let snapBefore = engine.makeRenderSnapshot(frameDelta: 1.5)
        engine.setLookLeftHeld(true)
        XCTAssertLessThan(engine.lookYawTarget, -0.5)

        let elapsedBeforeFreeze = engine.elapsed
        let distanceBeforeFreeze = engine.rideDistanceMeters
        let wattsBeforeFreeze = engine.currentWatts
        let visualTimeBeforeFreeze = snapBefore.visualTime

        // Freeze completely halts both timers and resets look yaw
        engine.freeze()
        XCTAssertTrue(engine.isFrozen)
        XCTAssertFalse(engine.isClockRunning, "RideEngine 20 Hz timer must be invalidated while frozen")
        XCTAssertFalse(engine.simulatedTrainer.isRunning, "SimulatedTrainer timer must be invalidated while frozen")
        XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 1e-6)

        // Clock ticks, telemetry, look controls, play/pause, and seek are all ignored while frozen
        engine.advanceClock(dt: 10.0)
        XCTAssertEqual(engine.elapsed, elapsedBeforeFreeze, accuracy: 1e-6)
        XCTAssertEqual(engine.rideDistanceMeters, distanceBeforeFreeze, accuracy: 1e-6)

        engine.setLookRightHeld(true)
        XCTAssertEqual(engine.lookYawTarget, 0.0, accuracy: 1e-6)

        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 420, cadenceRPM: 112, heartRateBPM: 175, timestamp: Date()))
        XCTAssertEqual(engine.currentWatts, wattsBeforeFreeze, accuracy: 1e-6)

        let wasPlayingBeforeFreeze = engine.isPlaying
        engine.togglePlayPause()
        XCTAssertEqual(engine.isPlaying, wasPlayingBeforeFreeze)
        engine.seek(to: 120.0)
        XCTAssertEqual(engine.elapsed, elapsedBeforeFreeze, accuracy: 1e-6)

        let frozenSnap = engine.makeRenderSnapshot(frameDelta: 2.0)
        XCTAssertEqual(frozenSnap.visualTime, visualTimeBeforeFreeze, accuracy: 1e-6, "Visual clock must stay frozen")
        XCTAssertTrue(frozenSnap.isPaused)
        XCTAssertEqual(frozenSnap.speedMS, 0.0, accuracy: 1e-6)
        XCTAssertEqual(frozenSnap.cadenceRPM, 0.0, accuracy: 1e-6)

        // MetalRideView coordinator must pause/resume MTKView cleanly with freeze state
        let mtkView = MTKView()
        let coordinator = MetalRideView(engine: engine).makeCoordinator()
        coordinator.syncFreezeState(on: mtkView, isFrozen: true, force: true)
        XCTAssertTrue(mtkView.isPaused, "MTKView must be paused when frozen to stop CVDisplayLink")

        // Unfreezing restores timers, Metal render loop, and seamless progression
        engine.unfreeze()
        XCTAssertFalse(engine.isFrozen)
        XCTAssertTrue(engine.isClockRunning)
        XCTAssertTrue(engine.simulatedTrainer.isRunning)
        coordinator.syncFreezeState(on: mtkView, isFrozen: false)
        XCTAssertFalse(mtkView.isPaused, "MTKView must resume when unfrozen")

        engine.advanceClock(dt: 2.0)
        XCTAssertGreaterThan(engine.elapsed, elapsedBeforeFreeze + 1.5)
        let resumedSnap = engine.makeRenderSnapshot(frameDelta: 0.5)
        XCTAssertEqual(resumedSnap.visualTime, visualTimeBeforeFreeze + 0.5, accuracy: 1e-6)

        // Freeze is Desk Simulator only: switching to Bluetooth auto-unfreezes and disables freeze
        engine.freeze()
        XCTAssertTrue(engine.isFrozen)
        engine.trainerMode = .bluetooth
        XCTAssertFalse(engine.canFreeze)
        XCTAssertFalse(engine.isFrozen, "Switching to Bluetooth trainer mode must automatically unfreeze")
        XCTAssertTrue(engine.isClockRunning)
        engine.freeze()
        XCTAssertFalse(engine.isFrozen, "Freeze must be a no-op in Bluetooth trainer mode")

        // Switching back to Simulator restores freeze capability cleanly
        engine.trainerMode = .simulator
        XCTAssertTrue(engine.canFreeze)
        XCTAssertTrue(engine.simulatedTrainer.isRunning)
    }

    @MainActor
    func testCustomJerseyAtlasBakingUVMappingAndMetalRender() throws {
        let defaults = makeIsolatedDefaults()

        // 1. Settings clamping and Codable round-trip
        let extreme = CustomJerseySettings(
            isEnabled: true,
            zoom: 12.0,
            offsetX: -9.0,
            offsetY: 9.0,
            rotationDegrees: 270.0,
            flipHorizontal: true,
            sleeveMode: .solidColor,
            sleeveRed: 1.5,
            sleeveGreen: -0.2,
            sleeveBlue: 0.4,
            brightness: 1.0,
            saturation: 4.0
        ).clamped()
        XCTAssertEqual(extreme.zoom, 4.0, accuracy: 1e-6)
        XCTAssertEqual(extreme.offsetX, -1.5, accuracy: 1e-6)
        XCTAssertEqual(extreme.offsetY, 1.5, accuracy: 1e-6)
        XCTAssertEqual(extreme.rotationDegrees, -90.0, accuracy: 1e-6)
        XCTAssertEqual(extreme.sleeveRed, 1.0, accuracy: 1e-6)
        XCTAssertEqual(extreme.sleeveGreen, 0.0, accuracy: 1e-6)
        XCTAssertEqual(extreme.brightness, 0.30, accuracy: 1e-6)
        XCTAssertEqual(extreme.saturation, 1.60, accuracy: 1e-6)
        let encoded = try JSONEncoder().encode(extreme)
        let decoded = try JSONDecoder().decode(CustomJerseySettings.self, from: encoded)
        XCTAssertEqual(decoded, extreme)

        // 2. Synthesize a 4-quadrant test jersey (Red top-left, Green top-right, Blue bottom-left, Yellow bottom-right)
        let srcW = 256
        let srcH = 256
        var srcRGBA = [UInt8](repeating: 255, count: srcW * srcH * 4)
        for y in 0..<srcH {
            for x in 0..<srcW {
                let idx = (y * srcW + x) * 4
                let top = y < srcH / 2
                let left = x < srcW / 2
                if top && left {
                    srcRGBA[idx] = 240; srcRGBA[idx + 1] = 25; srcRGBA[idx + 2] = 25       // Red
                } else if top && !left {
                    srcRGBA[idx] = 25; srcRGBA[idx + 1] = 235; srcRGBA[idx + 2] = 35       // Green
                } else if !top && left {
                    srcRGBA[idx] = 30; srcRGBA[idx + 1] = 60; srcRGBA[idx + 2] = 245       // Blue
                } else {
                    srcRGBA[idx] = 245; srcRGBA[idx + 1] = 230; srcRGBA[idx + 2] = 25      // Yellow
                }
            }
        }
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let provider = try XCTUnwrap(CGDataProvider(data: Data(srcRGBA) as CFData))
        let testCGImage = try XCTUnwrap(CGImage(
            width: srcW, height: srcH, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: srcW * 4, space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ))

        func sampleAtlas(_ atlas: [UInt8], uv: SIMD2<Float>) -> (r: Int, g: Int, b: Int) {
            let s = CustomJerseyAtlas.atlasSize
            let px = max(0, min(s - 1, Int((uv.x * Float(s)).rounded(.down))))
            let py = max(0, min(s - 1, Int((uv.y * Float(s)).rounded(.down))))
            let idx = (py * s + px) * 4
            return (Int(atlas[idx]), Int(atlas[idx + 1]), Int(atlas[idx + 2]))
        }

        // Verify exact upright & left-to-right orientation (zero vertical inversion or mirroring!)
        let baseSettings = CustomJerseySettings(isEnabled: true, zoom: 1.0, sleeveMode: .fromShoulders, saturation: 1.0)
        let baseAtlas = try XCTUnwrap(CustomJerseyTextureBuilder.bakeAtlasRGBA(source: testCGImage, settings: baseSettings))
        let tl = sampleAtlas(baseAtlas, uv: CustomJerseyAtlas.torsoUV(uNorm: 0.25, vNorm: 0.25))
        let tr = sampleAtlas(baseAtlas, uv: CustomJerseyAtlas.torsoUV(uNorm: 0.75, vNorm: 0.25))
        let bl = sampleAtlas(baseAtlas, uv: CustomJerseyAtlas.torsoUV(uNorm: 0.25, vNorm: 0.75))
        let br = sampleAtlas(baseAtlas, uv: CustomJerseyAtlas.torsoUV(uNorm: 0.75, vNorm: 0.75))
        XCTAssertGreaterThan(tl.r, 200); XCTAssertLessThan(tl.g, 60)   // Top-left = Red
        XCTAssertGreaterThan(tr.g, 200); XCTAssertLessThan(tr.r, 60)   // Top-right = Green
        XCTAssertGreaterThan(bl.b, 200); XCTAssertLessThan(bl.r, 60)   // Bottom-left = Blue
        XCTAssertGreaterThan(br.r, 200); XCTAssertGreaterThan(br.g, 190); XCTAssertLessThan(br.b, 60) // Bottom-right = Yellow

        // Verify Match Shoulders populates left sleeve with Red and right sleeve with Green
        let lSlv = sampleAtlas(baseAtlas, uv: CustomJerseyAtlas.sleeveUV(side: -1, uNorm: 0.5, vNorm: 0.3))
        let rSlv = sampleAtlas(baseAtlas, uv: CustomJerseyAtlas.sleeveUV(side:  1, uNorm: 0.5, vNorm: 0.3))
        XCTAssertGreaterThan(lSlv.r, 200); XCTAssertLessThan(lSlv.g, 60)
        XCTAssertGreaterThan(rSlv.g, 200); XCTAssertLessThan(rSlv.r, 60)

        // Verify flipHorizontal swaps left & right cleanly
        var flipSettings = baseSettings
        flipSettings.flipHorizontal = true
        let flipAtlas = try XCTUnwrap(CustomJerseyTextureBuilder.bakeAtlasRGBA(source: testCGImage, settings: flipSettings))
        let flipTL = sampleAtlas(flipAtlas, uv: CustomJerseyAtlas.torsoUV(uNorm: 0.25, vNorm: 0.25))
        XCTAssertGreaterThan(flipTL.g, 200, "Horizontal flip should move Green from top-right to top-left")

        // Verify clockwise +90 degree rotation moves Red (top-left) to top-right
        var rotSettings = baseSettings
        rotSettings.rotationDegrees = 90.0
        let rotAtlas = try XCTUnwrap(CustomJerseyTextureBuilder.bakeAtlasRGBA(source: testCGImage, settings: rotSettings))
        let rotTR = sampleAtlas(rotAtlas, uv: CustomJerseyAtlas.torsoUV(uNorm: 0.75, vNorm: 0.25))
        XCTAssertGreaterThan(rotTR.r, 200, "+90 deg clockwise rotation should move Red from top-left to top-right")

        // Verify solidColor sleeve mode fills both sleeves with chosen RGB
        var solidSettings = baseSettings
        solidSettings.sleeveMode = .solidColor
        solidSettings.sleeveRed = 0.20; solidSettings.sleeveGreen = 0.40; solidSettings.sleeveBlue = 0.90
        let solidAtlas = try XCTUnwrap(CustomJerseyTextureBuilder.bakeAtlasRGBA(source: testCGImage, settings: solidSettings))
        let solidSlv = sampleAtlas(solidAtlas, uv: CustomJerseyAtlas.sleeveUV(side: -1, uNorm: 0.5, vNorm: 0.5))
        XCTAssertEqual(solidSlv.r, 51, accuracy: 3)
        XCTAssertEqual(solidSlv.g, 102, accuracy: 3)
        XCTAssertEqual(solidSlv.b, 230, accuracy: 3)

        // Verify offsetX > 0 pans photo right and offsetY > 0 pans photo down
        var panSettings = baseSettings
        panSettings.offsetX = 0.30
        panSettings.offsetY = 0.30
        let panAtlas = try XCTUnwrap(CustomJerseyTextureBuilder.bakeAtlasRGBA(source: testCGImage, settings: panSettings))
        let panCenter = sampleAtlas(panAtlas, uv: CustomJerseyAtlas.torsoUV(uNorm: 0.55, vNorm: 0.55))
        XCTAssertGreaterThan(panCenter.r, 200, "Positive offsetX/offsetY should pan top-left Red quadrant down-right past torso center")
        XCTAssertLessThan(panCenter.g, 60)

        // Verify Photo Sleeves rotates horizontal flat-lay sleeves so shoulder -> v=0 and outer cuff -> v=1 on BOTH arms!
        let flatW = 512, flatH = 256
        var flatRGBA = [UInt8](repeating: 255, count: flatW * flatH * 4)
        for y in 0..<flatH {
            for x in 0..<flatW {
                let idx = (y * flatW + x) * 4
                let fx = Double(x) / Double(flatW)
                // Left sleeve region spans torso x = -0.34..-0.02 -> in 2:1 image at zoom=1, torso is x = 0.285..0.715
                // Far left (fx < 0.21): Red cuff; inner left (0.21..0.28): Blue shoulder;
                // Inner right (0.72..0.79): Blue shoulder; far right (fx > 0.79): Red cuff
                if fx < 0.21 || fx > 0.79 {
                    flatRGBA[idx] = 240; flatRGBA[idx + 1] = 25; flatRGBA[idx + 2] = 25  // Red cuff
                } else {
                    flatRGBA[idx] = 30; flatRGBA[idx + 1] = 70; flatRGBA[idx + 2] = 240  // Blue shoulder/torso
                }
            }
        }
        let flatProv = try XCTUnwrap(CGDataProvider(data: Data(flatRGBA) as CFData))
        let flatCG = try XCTUnwrap(CGImage(
            width: flatW, height: flatH, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: flatW * 4, space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: flatProv, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ))
        var photoSleeveSettings = baseSettings
        photoSleeveSettings.sleeveMode = .fromPhotoSleeves
        let photoSleeveAtlas = try XCTUnwrap(CustomJerseyTextureBuilder.bakeAtlasRGBA(source: flatCG, settings: photoSleeveSettings))
        for side: Float in [-1, 1] {
            let shoulderPx = sampleAtlas(photoSleeveAtlas, uv: CustomJerseyAtlas.sleeveUV(side: side, uNorm: 0.5, vNorm: 0.12))
            let cuffPx     = sampleAtlas(photoSleeveAtlas, uv: CustomJerseyAtlas.sleeveUV(side: side, uNorm: 0.5, vNorm: 0.88))
            XCTAssertGreaterThan(shoulderPx.b, 190, "Sleeve side \(side) top (v~0) should sample Blue shoulder")
            XCTAssertGreaterThan(cuffPx.r, 190, "Sleeve side \(side) bottom (v~1) should sample Red outer cuff")
        }

        // Verify transparent PNG round-trip preserves alpha (composites over sleeve color, not black) & unbiased color sampling
        let tpW = 128, tpH = 128
        var tpRGBA = [UInt8](repeating: 0, count: tpW * tpH * 4) // fully transparent background
        for y in 32..<96 {
            for x in 32..<96 {
                let idx = (y * tpW + x) * 4
                tpRGBA[idx] = 230; tpRGBA[idx + 1] = 230; tpRGBA[idx + 2] = 230; tpRGBA[idx + 3] = 255 // opaque light gray center
            }
        }
        let tpProv = try XCTUnwrap(CGDataProvider(data: Data(tpRGBA) as CFData))
        let tpCG = try XCTUnwrap(CGImage(
            width: tpW, height: tpH, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: tpW * 4, space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: tpProv, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ))
        let sampledTP = CustomJerseyTextureBuilder.sampleRepresentativeColor(from: tpCG)
        XCTAssertGreaterThan(sampledTP.r, 0.82, "Representative color sampler must ignore transparent pixels rather than darkening")
        let tmpTPURL = FileManager.default.temporaryDirectory.appendingPathComponent("ride_test_tp_\(UUID().uuidString).png")
        try CustomJerseyTextureBuilder.savePNG(tpCG, to: tmpTPURL)
        defer { try? FileManager.default.removeItem(at: tmpTPURL) }
        let reloadedTP = try CustomJerseyTextureBuilder.loadOrientedImage(from: tmpTPURL)
        var tpSettings = baseSettings
        tpSettings.sleeveRed = 0.20; tpSettings.sleeveGreen = 0.70; tpSettings.sleeveBlue = 0.30
        let tpAtlas = try XCTUnwrap(CustomJerseyTextureBuilder.bakeAtlasRGBA(source: reloadedTP, settings: tpSettings))
        let cornerTP = sampleAtlas(tpAtlas, uv: CustomJerseyAtlas.torsoUV(uNorm: 0.05, vNorm: 0.05))
        XCTAssertGreaterThan(cornerTP.g, 145, "Transparent PNG border must composite over sRGB sleeve color after reload, not turn black")

        // 3. Verify RiderMeshBuilder separates jersey cloth (extra.z == 2.0, torso + both sleeves) from helmet aero rib (extra.z == 1.0)
        //    AND back-facing torso vertices map rider-left (x < 0) -> uNorm < 0.5 and rider-right (x > 0) -> uNorm > 0.5!
        var riderVerts: [RideVertex] = []
        RiderMeshBuilder.build(pose: RiderAnimator.snapPose(cadenceRPM: 88, speedMS: 10, curvature: 0, powerFraction: 0.8), into: &riderVerts)
        let clothVerts = riderVerts.filter { $0.extra.w > 0.62 && $0.extra.w < 0.88 && $0.extra.z > 1.5 }
        let helmetRibVerts = riderVerts.filter { $0.extra.w > 0.62 && $0.extra.w < 0.88 && $0.extra.z < 1.5 }
        XCTAssertGreaterThan(clothVerts.count, 500, "Torso and raglan sleeves should carry custom jersey UV channel (extra.z == 2.0)")
        XCTAssertGreaterThan(helmetRibVerts.count, 20, "Helmet dorsal rib must remain on zone-color channel (extra.z == 1.0)")
        let torsoUMin = Float(CustomJerseyAtlas.torsoOriginX) / Float(CustomJerseyAtlas.atlasSize)
        let torsoUMax = Float(CustomJerseyAtlas.torsoOriginX + CustomJerseyAtlas.torsoWidth) / Float(CustomJerseyAtlas.atlasSize)
        let sleeveUMin = Float(CustomJerseyAtlas.sleeveOriginX) / Float(CustomJerseyAtlas.atlasSize)
        let torsoVerts = clothVerts.filter { $0.uv.x <= torsoUMax + 1e-4 }
        XCTAssertFalse(torsoVerts.isEmpty, "Torso vertices must map into torso atlas rect")
        XCTAssertTrue(clothVerts.contains(where: { $0.uv.x >= sleeveUMin - 1e-4 }), "Raglan sleeve vertices must map into sleeve atlas rect")
        let backLeftVerts = torsoVerts.filter { $0.normal.z > 0.35 && $0.position.x < -0.05 }
        let backRightVerts = torsoVerts.filter { $0.normal.z > 0.35 && $0.position.x > 0.05 }
        XCTAssertFalse(backLeftVerts.isEmpty && backRightVerts.isEmpty)
        for v in backLeftVerts {
            let uNorm = (v.uv.x - torsoUMin) / max(1e-5, torsoUMax - torsoUMin)
            XCTAssertLessThan(uNorm, 0.5, "Back-facing rider-left vertices (x < 0) must map to left half of photo (uNorm < 0.5)")
        }
        for v in backRightVerts {
            let uNorm = (v.uv.x - torsoUMin) / max(1e-5, torsoUMax - torsoUMin)
            XCTAssertGreaterThan(uNorm, 0.5, "Back-facing rider-right vertices (x > 0) must map to right half of photo (uNorm > 0.5)")
        }

        // 4. Verify hermetic RideEngine import, clamped UserDefaults persistence & render snapshot flag
        let tmpURL = FileManager.default.temporaryDirectory.appendingPathComponent("ride_test_jersey_\(UUID().uuidString).png")
        try CustomJerseyTextureBuilder.savePNG(testCGImage, to: tmpURL)
        defer { try? FileManager.default.removeItem(at: tmpURL) }

        let engine = makeIsolatedEngine(workout: .arcadeShowcase, userDefaults: defaults)
        XCTAssertTrue(engine.importCustomJerseyPhoto(from: tmpURL, persist: false))
        XCTAssertTrue(engine.hasCustomJerseyPhoto)
        XCTAssertTrue(engine.customJersey.isEnabled)
        XCTAssertTrue(engine.makeRenderSnapshot(frameDelta: 0.016).customJerseyEnabled)

        // Assigning out-of-range setting must clamp AND persist the clamped value to UserDefaults!
        engine.customJersey.zoom = 99.0
        XCTAssertEqual(engine.customJersey.zoom, 4.0, accuracy: 1e-6)
        let savedData = try XCTUnwrap(defaults.data(forKey: "ride.customJerseySettings"))
        let savedDecoded = try JSONDecoder().decode(CustomJerseySettings.self, from: savedData)
        XCTAssertEqual(savedDecoded.zoom, 4.0, accuracy: 1e-6, "Clamped settings must be persisted to UserDefaults")

        engine.customJersey.isEnabled = false
        XCTAssertFalse(engine.makeRenderSnapshot(frameDelta: 0.016).customJerseyEnabled)

        engine.clearCustomJerseyPhoto(removePersistedFile: false)
        XCTAssertFalse(engine.hasCustomJerseyPhoto)
        XCTAssertFalse(engine.customJersey.isEnabled)

        // 5. End-to-end Metal GPU render check (both Alpine High & Forest Valley visually apply custom jersey)
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let sample = course.sample(atTime: 60.0)

        for style in [VisualStyle.alpineHigh, VisualStyle.forestValley] {
            let snapDefault = RideRenderSnapshot(
                elapsed: 60.0, distance: sample.distance, physicalElevation: sample.physicalElevation,
                grade: sample.grade, speedMS: sample.speed, targetWatts: 180, actualWatts: 180, ftp: 250,
                cadenceRPM: 88, zone: .endurance, style: style, isPaused: false, visualTime: 12.0,
                wildlifeDensities: .uniform(0.0), customJerseyEnabled: false
            )
            var snapCustom = snapDefault
            snapCustom.customJerseyEnabled = true

            renderer.setCustomJerseyImage(testCGImage, settings: baseSettings)
            let imgDefault = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapDefault, width: 320, height: 180))
            let imgCustom  = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapCustom, width: 320, height: 180))
            XCTAssertNotEqual(imgDefault.tiffRepresentation, imgCustom.tiffRepresentation, "Custom jersey photo must visibly render on cyclist in \(style.title)")
        }
    }

    @MainActor
    func testGroundWildlifeNaturalWorldWalking() throws {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        let forestData = NatureMeshBuilder.buildCourseData(course: course)

        // 1. Both courses must generate sweeping terrain-following circuits with bounded turning radii (zero spin moves!)
        for (label, wildlife) in [("Alpine High", alpineData.wildlife), ("Forest Valley", forestData.wildlife)] {
            let brachPlans = wildlife.walkerPlans[.brachiosaurus] ?? []
            let walkingBrachs = brachPlans.filter { $0.isWalking }
            XCTAssertGreaterThanOrEqual(walkingBrachs.count, 2, "\(label) should include multiple world-walking Brachiosaurus")

            for species in WildlifeSpecies.allCases where species.isDynamicGroundWalker {
                let spec = try XCTUnwrap(species.groundWalkSpec)
                let plans = wildlife.walkerPlans[species] ?? []
                let maxAllowedKappa = 1.0 / (spec.minTurnRadius * 0.78)
                for plan in plans where plan.isWalking {
                    // Long sweeping closed circuits or scenic valley corridors rather than tiny cramped ovals
                    let minExpectedLen: Float
                    if plan.isClosedLoop {
                        minExpectedLen = (species == .brachiosaurus) ? 72.0 : ((species == .walkingBird) ? 16.0 : 32.0)
                    } else {
                        minExpectedLen = (species == .brachiosaurus) ? 30.0 : ((species == .walkingBird) ? 10.0 : 16.0)
                    }
                    XCTAssertGreaterThanOrEqual(plan.totalLength, minExpectedLen, "\(label) \(species) walking path should cover real world distance")
                    XCTAssertGreaterThanOrEqual(plan.waypoints.count, plan.isClosedLoop ? 10 : 8)

                    for wp in plan.waypoints {
                        XCTAssertTrue(wp.position.x.isFinite && wp.position.y.isFinite && wp.position.z.isFinite)
                        XCTAssertLessThanOrEqual(abs(wp.curvature), maxAllowedKappa, "\(label) \(species) turning curvature exceeded safe minTurnRadius")
                        XCTAssertLessThanOrEqual(abs(wp.pitch), spec.maxPitch + 1e-4, "\(label) \(species) pitch must stay within safe terrain bounds")
                    }
                }
            }
        }

        // 2. Time-stepped kinematic invariants on walking Brachiosaurus:
        //    - Bounded angular velocity (no sudden spin move!)
        //    - Zero body rotation whenever legs are stopped/browsing (gaitBlend == 0)
        //    - Exact zero-slip stride phase locking to arc-length traveled
        //    - Smooth walk <-> browse transitions with both walking and browsing phases observed
        let testBrach = try XCTUnwrap(alpineData.wildlife.walkerPlans[.brachiosaurus]?.first(where: { $0.isWalking && $0.isClosedLoop }))
        let dt: Double = 0.25
        let totalSimSecs: Double = Double(testBrach.boutWalkDuration + testBrach.boutPauseDuration) * 1.4
        var prevInst = WildlifeGroundWalkerEvaluator.evaluatePlan(testBrach, at: 0.0)
        var prevLoco = WildlifeGroundWalkerEvaluator.evaluateLocomotion(plan: testBrach, at: 0.0)
        var sawFullWalk = false
        var sawFullPause = false
        var maxYawRateRadPerSec: Float = 0.0
        var totalWorldTravel: Float = 0.0

        var t: Double = dt
        while t <= totalSimSecs {
            let inst = WildlifeGroundWalkerEvaluator.evaluatePlan(testBrach, at: t)
            let loco = WildlifeGroundWalkerEvaluator.evaluateLocomotion(plan: testBrach, at: t)

            let dYaw = atan2(sin(inst.motionParams.x - prevInst.motionParams.x), cos(inst.motionParams.x - prevInst.motionParams.x))
            let yawRate = abs(dYaw) / Float(dt)
            maxYawRateRadPerSec = max(maxYawRateRadPerSec, yawRate)

            let dPosXZ = hypot(inst.positionAndScale.x - prevInst.positionAndScale.x, inst.positionAndScale.z - prevInst.positionAndScale.z)
            totalWorldTravel += dPosXZ

            if loco.gaitBlend > 0.98 { sawFullWalk = true }
            if loco.linearSpeed <= 1e-6 && prevLoco.linearSpeed <= 1e-6 {
                sawFullPause = true
                // When legs are paused/browsing, body MUST NOT rotate or slide!
                XCTAssertEqual(loco.gaitBlend, 0.0, accuracy: 1e-6)
                XCTAssertLessThan(abs(dYaw), 1e-4, "Paused/browsing Brachiosaurus must never rotate its body with immobile legs")
                XCTAssertLessThan(dPosXZ, 1e-4, "Paused/browsing Brachiosaurus must stay firmly planted")
            }

            // Exact zero-slip stride phase locking check
            let dArc = loco.traveledDistance - prevLoco.traveledDistance
            let expectedDPhase = dArc * (Double.pi * Double(testBrach.duty)) / (Double(testBrach.swingAmp) * Double(testBrach.scale))
            var actualDPhase = Double(loco.stridePhase - prevLoco.stridePhase)
            if actualDPhase < -Double.pi { actualDPhase += 2.0 * Double.pi }
            if actualDPhase > Double.pi { actualDPhase -= 2.0 * Double.pi }
            if expectedDPhase < Double.pi {
                XCTAssertEqual(actualDPhase, expectedDPhase, accuracy: 1e-3, "Stride phase must stay 1:1 locked to ground distance traveled")
            }

            prevInst = inst
            prevLoco = loco
            t += dt
        }

        XCTAssertTrue(sawFullWalk, "Brachiosaurus should spend time actively walking along its world path")
        XCTAssertTrue(sawFullPause, "Brachiosaurus should periodically pause smoothly to browse")
        XCTAssertGreaterThan(totalWorldTravel, 20.0, "Brachiosaurus should visibly cover real ground across the world")
        // Max yaw rate for a giant Brachiosaurus must stay stately (< ~12.6 deg/sec, vs ~111 deg/sec in the old tiny oval!)
        XCTAssertLessThan(maxYawRateRadPerSec, 0.22, "Brachiosaurus turning rate must remain stately and never spin rapidly")

        // 2b. Long-ride Double-precision stability (10 hours = 36,000 s): finite, continuous, zero drift!
        let inst10hA = WildlifeGroundWalkerEvaluator.evaluatePlan(testBrach, at: 36_000.0)
        let inst10hB = WildlifeGroundWalkerEvaluator.evaluatePlan(testBrach, at: 36_000.25)
        XCTAssertTrue(inst10hA.positionAndScale.x.isFinite && inst10hA.positionAndScale.y.isFinite && inst10hA.motionParams.z.isFinite)
        let step10h = hypot(inst10hB.positionAndScale.x - inst10hA.positionAndScale.x, inst10hB.positionAndScale.z - inst10hA.positionAndScale.z)
        XCTAssertLessThanOrEqual(step10h, testBrach.cruiseSpeed * 0.25 + 0.08, "10-hour evaluation must remain smooth and drift-free")

        // 2c. Verify Forest Valley open-corridor Brachiosaurus exists and never rotates with immobile legs!
        let corridorBrach = try XCTUnwrap((forestData.wildlife.walkerPlans[.brachiosaurus] ?? []).first(where: { $0.isWalking && !$0.isClosedLoop }))
        let cDt: Double = 0.25
        var cPrev = WildlifeGroundWalkerEvaluator.evaluatePlan(corridorBrach, at: 0.0)
        var cMaxYawRate: Float = 0.0
        var cSawActiveTurnStepping = false
        var cT: Double = cDt
        let cSimMax: Double = Double(corridorBrach.totalLength / max(0.2, corridorBrach.cruiseSpeed)) + 45.0
        while cT <= cSimMax {
            let inst = WildlifeGroundWalkerEvaluator.evaluatePlan(corridorBrach, at: cT)
            let dYaw = abs(atan2(sin(inst.motionParams.x - cPrev.motionParams.x), cos(inst.motionParams.x - cPrev.motionParams.x)))
            let yRate = dYaw / Float(cDt)
            cMaxYawRate = max(cMaxYawRate, yRate)
            if yRate > 0.04 {
                // Any active turn MUST have active leg stepping (gaitBlend > 0.20 and advancing stridePhase!)
                XCTAssertGreaterThan(inst.behaviorParams.w, 0.20, "Corridor turnaround must actively step legs rather than rotating rigidly")
                let dPhase = abs(atan2(sin(inst.motionParams.z - cPrev.motionParams.z), cos(inst.motionParams.z - cPrev.motionParams.z)))
                XCTAssertGreaterThan(dPhase, 0.01, "Stride phase must advance while stepping through a corridor turnaround")
                cSawActiveTurnStepping = true
            }
            cPrev = inst
            cT += cDt
        }
        XCTAssertLessThan(cMaxYawRate, 0.22, "Corridor Brachiosaurus turnaround must stay slow and stately")
        XCTAssertTrue(cSawActiveTurnStepping, "Corridor Brachiosaurus test should exercise the active-stepping turnaround")

        // 3. Window culling keeps wide-roaming animals visible throughout their entire loop
        var windowOut: [WildlifeInstance] = []
        WildlifeGroundWalkerEvaluator.evaluateWindow(
            plans: alpineData.wildlife.walkerPlans[.brachiosaurus] ?? [],
            worldTime: 18.0,
            minDist: testBrach.minCourseDistance - 5.0,
            maxDist: testBrach.maxCourseDistance + 5.0,
            into: &windowOut
        )
        XCTAssertFalse(windowOut.isEmpty, "Visible window evaluator must emit active walking Brachiosaurus")

        // 4. End-to-end Metal GPU render of walking Brachiosaurus at identical visualTime (with vs without Brachiosaurus!)
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        let instA = WildlifeGroundWalkerEvaluator.evaluatePlan(testBrach, at: 12.0)
        let approachDist = max(25.0, Double(instA.motionParams.w) - 34.0)
        let sample = course.sample(atDistance: approachDist)
        let relToBrach = SIMD3<Float>(instA.positionAndScale.x, instA.positionAndScale.y, instA.positionAndScale.z) - sample.position
        let forwardDist = max(1.0, simd_dot(relToBrach, sample.tangent))
        let lateralOffset = simd_dot(relToBrach, sample.right)
        let brachLookYaw = max(-RideEngine.maxLookYawRadians, min(RideEngine.maxLookYawRadians, atan2(lateralOffset, forwardDist)))
        var brachOnly = WildlifeDensitySettings.uniform(0.0)
        brachOnly[.brachiosaurus] = 1.0

        let snapNoBrach = RideRenderSnapshot(
            elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
            grade: sample.grade, speedMS: sample.speed, targetWatts: 180, actualWatts: 180, ftp: 250,
            cadenceRPM: 88, zone: .endurance, style: .alpineHigh, isPaused: false, visualTime: 12.0,
            wildlifeDensities: .uniform(0.0), lookYaw: brachLookYaw
        )
        let snapWithBrach = RideRenderSnapshot(
            elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
            grade: sample.grade, speedMS: sample.speed, targetWatts: 180, actualWatts: 180, ftp: 250,
            cadenceRPM: 88, zone: .endurance, style: .alpineHigh, isPaused: false, visualTime: 12.0,
            wildlifeDensities: brachOnly, lookYaw: brachLookYaw
        )
        let imgOff = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapNoBrach, width: 320, height: 180))
        let imgOn  = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapWithBrach, width: 320, height: 180))
        XCTAssertNotEqual(imgOff.tiffRepresentation, imgOn.tiffRepresentation, "Dynamic terrain-walking Brachiosaurus must visibly render in Metal at identical visualTime")
    }

    func testLandAnimalCuriosityFearAndRunningBehavior() throws {
        // 1. Validate 64-byte cache-line GPU payload layout & all 6 land animal behavior/running specs
        XCTAssertEqual(MemoryLayout<WildlifeInstance>.stride, 64, "WildlifeInstance must be 64-byte aligned (4 x float4)")
        XCTAssertTrue(RideShaders.source.contains("applyNeckHeadLook"), "Wildlife shader must support curious head-turning toward the cyclist")

        let landSpecies: [WildlifeSpecies] = [.stag, .ibex, .bear, .walkingBird, .triceratops, .brachiosaurus]
        for sp in landSpecies {
            let spec = try XCTUnwrap(sp.groundWalkSpec)
            XCTAssertGreaterThan(spec.curiousDistance, spec.fleeDistance, "\(sp) must notice cyclist curiously before spooking")
            XCTAssertGreaterThan(spec.safeDistance, spec.fleeDistance, "\(sp) safe post-flee distance must exceed flee trigger")
            XCTAssertGreaterThan(spec.runSpeed, spec.cruiseSpeed, "\(sp) running speed must exceed walking cruise speed")
            XCTAssertLessThan(spec.runDuty, spec.duty, "\(sp) running duty factor must shorten compared to walk")
        }

        // 2. Interactive curiosity -> fear/fleeing -> pause-proof escape -> calm recovery -> scrub reset!
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        let terrainQuery = try XCTUnwrap(alpineData.wildlife.terrainQuery)

        // Test skittish Red Deer Stag: roaming -> curious -> fleeing gallop -> safe recovery
        let stagPlans = try XCTUnwrap(alpineData.wildlife.walkerPlans[.stag])
        let testStag = try XCTUnwrap(stagPlans.first(where: { $0.isWalking }))
        let singleStagPlan = [testStag]
        let stagSpec = try XCTUnwrap(WildlifeSpecies.stag.groundWalkSpec)

        let sim = WildlifeGroundAnimalSimulator()
        var out: [WildlifeInstance] = []
        var worldT: Double = 10.0
        let stagInitInst = WildlifeGroundWalkerEvaluator.evaluatePlan(testStag, at: worldT)
        let stagPos0 = SIMD3<Float>(stagInitInst.positionAndScale.x, stagInitInst.positionAndScale.y, stagInitInst.positionAndScale.z)
        let stagD0 = stagInitInst.motionParams.w

        // 2a. Rider far away (> 120m): stag remains calmly roaming with alertLevel == 0
        let farD = max(5.0, stagD0 - 130.0)
        let farS = course.sample(atDistance: Double(farD))
        sim.step(
            species: .stag, plans: singleStagPlan, course: course, terrainQuery: terrainQuery,
            riderPos: farS.position, riderDist: farD, riderSpeed: 9.0,
            worldTime: worldT, dt: 0.05, minDist: stagD0 - 180, maxDist: stagD0 + 180, into: &out
        )
        XCTAssertEqual(sim.phases(for: .stag).first, .roaming)

        // 2b. Rider enters curiosity band at exact 60% of curiousDistance (geometry-independent!):
        //     stag transitions to .curious and raises/turns head toward cyclist!
        let stagRoadS = course.sample(atDistance: Double(stagD0))
        let toRoadDir = simd_normalize(SIMD3<Float>(stagRoadS.position.x - stagPos0.x, 0, stagRoadS.position.z - stagPos0.z))
        let curDistExact = (stagSpec.fleeDistance + stagSpec.curiousDistance) * 0.5
        let curPos = stagPos0 + toRoadDir * curDistExact
        for _ in 0..<25 {
            worldT += 0.05
            sim.step(
                species: .stag, plans: singleStagPlan, course: course, terrainQuery: terrainQuery,
                riderPos: curPos, riderDist: stagD0, riderSpeed: 0.0,
                worldTime: worldT, dt: 0.05, minDist: stagD0 - 180, maxDist: stagD0 + 180, into: &out
            )
        }
        XCTAssertEqual(sim.phases(for: .stag).first, .curious, "Stag within curiosity band should watch the cyclist")
        let curiousInst = try XCTUnwrap(out.first)
        XCTAssertGreaterThan(curiousInst.poseParams.y, 0.70, "Curious stag should raise head alertly")
        XCTAssertLessThan(curiousInst.poseParams.z, 0.05, "Curious stag should not be galloping yet")

        // 2c. Rider crowds too close (exact 40% of fleeDistance): stag spooks & bounds away in a running gallop!
        let closePos = stagPos0 + toRoadDir * (stagSpec.fleeDistance * 0.40)
        var maxRunBlend: Float = 0.0
        var lastStagPos = stagPos0
        for _ in 0..<40 {
            worldT += 0.05
            sim.step(
                species: .stag, plans: singleStagPlan, course: course, terrainQuery: terrainQuery,
                riderPos: closePos, riderDist: stagD0, riderSpeed: 0.0,
                worldTime: worldT, dt: 0.05, minDist: stagD0 - 180, maxDist: stagD0 + 180, into: &out
            )
            if sim.phases(for: .stag).first == .fleeing, let live = out.first {
                maxRunBlend = max(maxRunBlend, live.poseParams.z)
                lastStagPos = SIMD3<Float>(live.positionAndScale.x, live.positionAndScale.y, live.positionAndScale.z)
                // Must stay safely clear of the road at d AND ±12m (including hairpins!)
                for dd in [-12.0, 0.0, 12.0] {
                    let liveRoad = course.sample(atDistance: max(5.0, min(course.totalDistance - 5.0, Double(live.motionParams.w) + dd)))
                    let roadDist = hypot(lastStagPos.x - liveRoad.position.x, lastStagPos.z - liveRoad.position.z)
                    XCTAssertGreaterThanOrEqual(roadDist, stagSpec.minRoadClearance - 0.5, "Fleeing stag must never run onto the road or hairpin")
                }
            }
        }
        let fledDist = hypot(lastStagPos.x - stagPos0.x, lastStagPos.z - stagPos0.z)
        XCTAssertGreaterThan(maxRunBlend, 0.60, "Spooked stag must transition smoothly into a bounding gallop")
        XCTAssertGreaterThan(fledDist, 4.0, "Fleeing stag must cover real ground escaping from the cyclist")

        // 2d. Rider moves far ahead -> stag finishes fleeing & enters returning/roaming recovery!
        let passedD = min(Float(course.totalDistance) - 20.0, stagD0 + 140.0)
        let passedS = course.sample(atDistance: Double(passedD))
        for _ in 0..<80 {
            worldT += 0.05
            sim.step(
                species: .stag, plans: singleStagPlan, course: course, terrainQuery: terrainQuery,
                riderPos: passedS.position, riderDist: passedD, riderSpeed: 10.0,
                worldTime: worldT, dt: 0.05, minDist: stagD0 - 180, maxDist: stagD0 + 180, into: &out
            )
        }
        let postPhase = sim.phases(for: .stag).first
        XCTAssertTrue(postPhase == .returning || postPhase == .roaming, "Stag should calm down and recover once cyclist rides past")

        // 2e. Multi-species scrub reset: stepping BOTH stag & brachiosaurus across a +300m jump resets BOTH independently!
        let brachPlans = try XCTUnwrap(alpineData.wildlife.walkerPlans[.brachiosaurus])
        let testBrach = try XCTUnwrap(brachPlans.first(where: { $0.isWalking }))
        let bInit = WildlifeGroundWalkerEvaluator.evaluatePlan(testBrach, at: worldT)
        let bPos0 = SIMD3<Float>(bInit.positionAndScale.x, bInit.positionAndScale.y, bInit.positionAndScale.z)
        let bD0 = bInit.motionParams.w
        let multiSim = WildlifeGroundAnimalSimulator()
        // Spook both stag and brachiosaurus
        for _ in 0..<8 {
            worldT += 0.05
            multiSim.step(species: .stag, plans: singleStagPlan, course: course, terrainQuery: terrainQuery,
                          riderPos: stagPos0 + SIMD3<Float>(2, 0, 2), riderDist: stagD0, riderSpeed: 8.0,
                          worldTime: worldT, dt: 0.05, minDist: stagD0 - 180, maxDist: stagD0 + 180, into: &out)
            multiSim.step(species: .brachiosaurus, plans: [testBrach], course: course, terrainQuery: terrainQuery,
                          riderPos: bPos0 + SIMD3<Float>(2, 0, 2), riderDist: bD0, riderSpeed: 8.0,
                          worldTime: worldT, dt: 0.05, minDist: bD0 - 180, maxDist: bD0 + 180, into: &out)
        }
        XCTAssertEqual(multiSim.phases(for: .stag).first, .fleeing)
        XCTAssertEqual(multiSim.phases(for: .brachiosaurus).first, .fleeing)
        // Jump +300m forward on BOTH species in the same frame — BOTH must detect the scrub independently!
        let jumpStagD = min(Float(course.totalDistance) - 10.0, stagD0 + 300.0)
        let jumpBrachD = min(Float(course.totalDistance) - 10.0, bD0 + 300.0)
        multiSim.step(species: .stag, plans: singleStagPlan, course: course, terrainQuery: terrainQuery,
                      riderPos: course.sample(atDistance: Double(jumpStagD)).position, riderDist: jumpStagD, riderSpeed: 8.0,
                      worldTime: worldT, dt: 0.05, minDist: stagD0 - 180, maxDist: stagD0 + 400, into: &out)
        multiSim.step(species: .brachiosaurus, plans: [testBrach], course: course, terrainQuery: terrainQuery,
                      riderPos: course.sample(atDistance: Double(jumpBrachD)).position, riderDist: jumpBrachD, riderSpeed: 8.0,
                      worldTime: worldT, dt: 0.05, minDist: bD0 - 180, maxDist: bD0 + 400, into: &out)
        XCTAssertEqual(multiSim.phases(for: .stag).first, .roaming, "Forward scrub must reset stag to roaming")
        XCTAssertEqual(multiSim.phases(for: .brachiosaurus).first, .roaming, "Per-species scrub detection must also reset second species (Brachiosaurus)")

        // Density=0 CPU culling clears stale state so re-enabling density later places the animal cleanly on its current home path
        multiSim.step(species: .brachiosaurus, plans: [testBrach], course: course, terrainQuery: terrainQuery,
                      riderPos: bPos0, riderDist: bD0, riderSpeed: 0.0,
                      worldTime: worldT, dt: 0.05, minDist: bD0 - 180, maxDist: bD0 + 180, density: 0.0, into: &out)
        XCTAssertTrue(out.isEmpty, "density=0 must cull ground animals on CPU before GPU upload")
        let laterWorldT = worldT + 18.0
        let expectedHome = WildlifeGroundWalkerEvaluator.evaluatePlan(testBrach, at: laterWorldT)
        let farLaterD = (bD0 > 240.0) ? (bD0 - 220.0) : min(Float(course.totalDistance) - 10.0, bD0 + 240.0)
        multiSim.step(species: .brachiosaurus, plans: [testBrach], course: course, terrainQuery: terrainQuery,
                      riderPos: course.sample(atDistance: Double(farLaterD)).position, riderDist: farLaterD, riderSpeed: 8.0,
                      worldTime: laterWorldT, dt: 0.05, minDist: bD0 - 180, maxDist: bD0 + 180, density: 1.0, into: &out)
        let reappeared = try XCTUnwrap(out.first)
        let reAppearErr = hypot(reappeared.positionAndScale.x - expectedHome.positionAndScale.x,
                                reappeared.positionAndScale.z - expectedHome.positionAndScale.z)
        XCTAssertLessThan(reAppearErr, 0.25, "Re-enabling density must re-seed animal at its current world path with zero stale slide")
        XCTAssertEqual(multiSim.phases(for: .brachiosaurus).first, .roaming)

        // 3. Brachiosaurus gentle curiosity: turns neck and peers gently downward (headPitch < 0) at cyclist!
        let bInst0 = WildlifeGroundWalkerEvaluator.evaluatePlan(testBrach, at: 15.0)
        let bSnapD0 = bInst0.motionParams.w
        let bApproachS = course.sample(atDistance: Double(max(10.0, bSnapD0 - 32.0)))
        var snapOut: [WildlifeInstance] = []
        WildlifeGroundAnimalSimulator.evaluateSnapshot(
            species: .brachiosaurus, plans: [testBrach], course: course, terrainQuery: terrainQuery,
            riderPos: bApproachS.position, riderSpeed: 8.0, worldTime: 15.0,
            minDist: bSnapD0 - 120, maxDist: bSnapD0 + 120, into: &snapOut
        )
        let snapBrach = try XCTUnwrap(snapOut.first)
        XCTAssertGreaterThan(snapBrach.poseParams.y, 0.3, "Approached Brachiosaurus should turn curiously toward cyclist")
        XCTAssertLessThan(snapBrach.poseParams.w, -0.05, "Towering Brachiosaurus should tilt head gently downward to peer at cyclist")

        // 4. Forward-FOV flight anticipation for prey & herbivore giants (`stag`, `triceratops`, `brachiosaurus`):
        //    must begin fleeing well ahead of a 10 m/s approaching cyclist (>20m), and specifically test the
        //    forward-FOV corridor strictly beyond radial `effectiveFleeDist` plus `safeDistance` hysteresis cap!
        for sp in [WildlifeSpecies.stag, .triceratops, .brachiosaurus] {
            let plans = try XCTUnwrap(alpineData.wildlife.walkerPlans[sp])
            let spec = try XCTUnwrap(sp.groundWalkSpec)
            // Pick a roadside animal within the threat corridor (`lat < spec.fleeDistance * 0.85`)
            let candidate = plans.first { p in
                let inst0 = WildlifeGroundWalkerEvaluator.evaluatePlan(p, at: 12.0)
                let s0 = course.sample(atDistance: Double(inst0.motionParams.w))
                let lat = abs(simd_dot(SIMD3<Float>(inst0.positionAndScale.x, inst0.positionAndScale.y, inst0.positionAndScale.z) - s0.position, s0.right))
                return lat < spec.fleeDistance * 0.85 && inst0.motionParams.w > 120.0
            }
            if let plan = candidate {
                let approachSim = WildlifeGroundAnimalSimulator()
                let inst0 = WildlifeGroundWalkerEvaluator.evaluatePlan(plan, at: 12.0)
                let animalD = inst0.motionParams.w
                var triggerAheadDist: Float? = nil
                var tSim: Double = 12.0
                var dRider = max(5.0, animalD - 110.0)
                while dRider <= animalD {
                    let rs = course.sample(atDistance: Double(dRider))
                    approachSim.step(
                        species: sp, plans: [plan], course: course, terrainQuery: terrainQuery,
                        riderPos: rs.position, riderDist: dRider, riderSpeed: 10.0,
                        worldTime: tSim, dt: 0.1, minDist: animalD - 160, maxDist: animalD + 160, into: &out
                    )
                    if approachSim.phases(for: sp).first == .fleeing, let live = out.first {
                        triggerAheadDist = live.motionParams.w - dRider
                        break
                    }
                    tSim += 0.1
                    dRider += 1.0 // 10 m/s
                }
                let ahead = try XCTUnwrap(triggerAheadDist, "\(sp) inside roadside corridor must trigger flight before cyclist passes")
                XCTAssertGreaterThan(ahead, 20.0, "\(sp) should start fleeing well ahead of rider (>20m) so movement is visible in forward view")
            }
        }

        // 4b. Direct verification of the forward-FOV corridor (where radial `distToRider < effectiveFleeDist` CANNOT fire),
        //     bear exclusion in that exact geometry, and `safeDistance` cap across all species up to 18 m/s!
        let bearSpecCheck = try XCTUnwrap(WildlifeSpecies.bear.groundWalkSpec)
        let corridorLat = stagSpec.fleeDistance * 0.85 // 28.9m
        let riderSpeedTest: Float = 10.0
        let stagEffFlee = stagSpec.fleeDistance + min(14.0, riderSpeedTest * stagSpec.speedFearFactor) // 43.0m
        let radialOnlyAhead = sqrt(max(0.0, stagEffFlee * stagEffFlee - corridorLat * corridorLat)) // ~31.8m
        let corridorOnlyAhead = radialOnlyAhead + 10.0 // ~41.8m -> distToRider ~50.8m > 43.0m!
        let corridorDist = hypot(corridorOnlyAhead, corridorLat)
        XCTAssertGreaterThan(corridorDist, stagEffFlee, "Test geometry must lie strictly outside radial effectiveFleeDist")
        XCTAssertTrue(
            WildlifeGroundAnimalSimulator.shouldTriggerFlee(
                species: .stag, spec: stagSpec, distToRider: corridorDist,
                aheadDist: corridorOnlyAhead, lateralDist: corridorLat, riderSpeed: riderSpeedTest, allowForwardZone: true
            ),
            "Stag in roadside corridor must flee via forward-FOV zone even when beyond radial effectiveFleeDist"
        )
        XCTAssertFalse(
            WildlifeGroundAnimalSimulator.shouldTriggerFlee(
                species: .stag, spec: stagSpec, distToRider: corridorDist,
                aheadDist: corridorOnlyAhead, lateralDist: corridorLat, riderSpeed: riderSpeedTest, allowForwardZone: false
            ),
            "Returning stag must not re-trigger flight via forward-FOV zone outside radial effectiveFleeDist"
        )
        XCTAssertFalse(
            WildlifeGroundAnimalSimulator.shouldTriggerFlee(
                species: .bear, spec: bearSpecCheck, distToRider: corridorDist,
                aheadDist: corridorOnlyAhead, lateralDist: corridorLat, riderSpeed: riderSpeedTest, allowForwardZone: true
            ),
            "Grizzly bear must never trigger forward-FOV prey flight"
        )
        // Also verify in live simulation with a synthetic roadside stag at `lat = 0.85 * fleeDistance`
        let corridorCourseD: Double = 240.0
        let corridorS = course.sample(atDistance: corridorCourseD)
        let corridorPos = corridorS.position + corridorS.right * corridorLat
        let syntheticStagPlan = GroundWalkPlan(
            species: .stag,
            waypoints: [GroundWalkWaypoint(position: corridorPos, yaw: 0.0, pitch: 0.0, crossSlope: 0.0, curvature: 0.0, arcLength: 0.0, courseDistance: Float(corridorCourseD))],
            isClosedLoop: false, totalLength: 0.0,
            courseDistance: Float(corridorCourseD), minCourseDistance: Float(corridorCourseD), maxCourseDistance: Float(corridorCourseD),
            scale: 1.0, cruiseSpeed: 0.0, swingAmp: stagSpec.swingAmp, duty: stagSpec.duty,
            turnRefRadius: stagSpec.turnRefRadius, turnFootRadius: stagSpec.turnRefRadius, maxTurnYawRate: 0.5,
            startArcOffset: 0.0, timeOffset: 0.0, boutWalkDuration: 0.0, boutPauseDuration: 10.0, rampDuration: 1.0,
            densityThreshold: 0.0, hueShift: 0.0, phaseSeed: 1.0
        )
        let zoneSim = WildlifeGroundAnimalSimulator()
        var zoneTriggerAhead: Float? = nil
        var zoneTriggerDist: Float? = nil
        var zRiderD = Float(corridorCourseD) - 70.0
        var zTime: Double = 5.0
        while zRiderD <= Float(corridorCourseD) {
            let rs = course.sample(atDistance: Double(zRiderD))
            zoneSim.step(
                species: .stag, plans: [syntheticStagPlan], course: course, terrainQuery: terrainQuery,
                riderPos: rs.position, riderDist: zRiderD, riderSpeed: riderSpeedTest,
                worldTime: zTime, dt: 0.1, minDist: Float(corridorCourseD) - 120, maxDist: Float(corridorCourseD) + 120, into: &out
            )
            if zoneSim.phases(for: .stag).first == .fleeing, let live = out.first {
                zoneTriggerAhead = live.motionParams.w - zRiderD
                zoneTriggerDist = hypot(rs.position.x - live.positionAndScale.x, rs.position.z - live.positionAndScale.z)
                break
            }
            zTime += 0.1
            zRiderD += 1.0
        }
        let zAhead = try XCTUnwrap(zoneTriggerAhead, "Roadside stag at lat=0.85*fleeDist must trigger flight via forward zone")
        let zDist = try XCTUnwrap(zoneTriggerDist)
        XCTAssertGreaterThan(zAhead, radialOnlyAhead + 2.0, "Forward-FOV corridor must trigger strictly earlier than radial fleeDistance")
        XCTAssertGreaterThan(zDist, stagEffFlee, "Forward-FOV trigger point must exceed radial effectiveFleeDist")
        XCTAssertLessThan(zDist, stagSpec.safeDistance, "Forward-FOV trigger point must remain strictly inside safeDistance")

        // Verify for EVERY land species up to 18 m/s that forward zone never triggers at or beyond `safeDistance`!
        for sp in [WildlifeSpecies.brachiosaurus, .triceratops, .stag, .ibex, .bear, .walkingBird] {
            let spSpec = try XCTUnwrap(sp.groundWalkSpec)
            let edgeLat = spSpec.fleeDistance * 0.91
            let safeAhead = sqrt(max(0.0, spSpec.safeDistance * spSpec.safeDistance - edgeLat * edgeLat))
            for testSpd: Float in [8.0, 10.0, 14.0, 18.0] {
                let triggersAtSafe = WildlifeGroundAnimalSimulator.shouldTriggerFlee(
                    species: sp, spec: spSpec, distToRider: spSpec.safeDistance + 0.05,
                    aheadDist: safeAhead + 0.05, lateralDist: edgeLat, riderSpeed: testSpd, allowForwardZone: true
                )
                XCTAssertFalse(triggersAtSafe, "\(sp) at \(testSpd) m/s must never trigger flight beyond safeDistance (prevents flee/return cycling)")
            }
        }

        // 5. Apex-predator Grizzly Bear composure, bold approach halt gates, non-bold calm, and close personal-space flee!
        let bearPlans = try XCTUnwrap(alpineData.wildlife.walkerPlans[.bear])
        let bearSpec = try XCTUnwrap(WildlifeSpecies.bear.groundWalkSpec)

        // 5a. Bold grizzly during moving cyclist approach: never spooks at >18m, stays curious, steps closer
        let boldBearPlan = try XCTUnwrap(bearPlans.first(where: { p in
            let inst0 = WildlifeGroundWalkerEvaluator.evaluatePlan(p, at: 12.0)
            let s0 = course.sample(atDistance: Double(inst0.motionParams.w))
            let lat = abs(simd_dot(SIMD3<Float>(inst0.positionAndScale.x, inst0.positionAndScale.y, inst0.positionAndScale.z) - s0.position, s0.right))
            return p.isBoldGrizzly && lat > 15.0 && inst0.motionParams.w > 120.0
        }), "Alpine High must have at least one bold grizzly plan")
        do {
            let bearSim = WildlifeGroundAnimalSimulator()
            let inst0 = WildlifeGroundWalkerEvaluator.evaluatePlan(boldBearPlan, at: 12.0)
            let bearD = inst0.motionParams.w
            let bearS0 = course.sample(atDistance: Double(bearD))
            let startLat = abs(simd_dot(SIMD3<Float>(inst0.positionAndScale.x, inst0.positionAndScale.y, inst0.positionAndScale.z) - bearS0.position, bearS0.right))
            var minObservedLat = startLat
            var everSpookedEarly = false
            var tSim: Double = 12.0
            var dRider = max(5.0, bearD - 80.0)
            while dRider <= bearD - 18.0 {
                let rs = course.sample(atDistance: Double(dRider))
                bearSim.step(
                    species: .bear, plans: [boldBearPlan], course: course, terrainQuery: terrainQuery,
                    riderPos: rs.position, riderDist: dRider, riderSpeed: 10.0,
                    worldTime: tSim, dt: 0.1, minDist: bearD - 160, maxDist: bearD + 160, into: &out
                )
                if bearSim.phases(for: .bear).first == .fleeing {
                    everSpookedEarly = true
                }
                if let live = out.first {
                    let sLive = course.sample(atDistance: Double(live.motionParams.w))
                    let livePos = SIMD3<Float>(live.positionAndScale.x, live.positionAndScale.y, live.positionAndScale.z)
                    let lat = abs(simd_dot(livePos - sLive.position, sLive.right))
                    minObservedLat = min(minObservedLat, lat)
                    XCTAssertGreaterThanOrEqual(lat, 11.4, "Bold grizzly must stay clear of the 12m road-buffer halt threshold")
                }
                tSim += 0.1
                dRider += 1.0
            }
            XCTAssertFalse(everSpookedEarly, "Grizzly bear should not spook and flee while cyclist is still >18m away")
            XCTAssertEqual(bearSim.phases(for: .bear).first, .curious, "Grizzly should stay calmly alert/curious as cyclist approaches")
            XCTAssertLessThan(minObservedLat, startLat - 0.5, "Bold grizzly should lumber slightly closer toward the approaching cyclist")
        }

        // 5b. Bold grizzly stationary-rider halt gate: lumber toward rider ~30m ahead, then stop cleanly at lat>=11.4 & dist>=15.2!
        do {
            let haltSim = WildlifeGroundAnimalSimulator()
            let inst0 = WildlifeGroundWalkerEvaluator.evaluatePlan(boldBearPlan, at: 12.0)
            let bearD = inst0.motionParams.w
            let bearS0 = course.sample(atDistance: Double(bearD))
            let startLat = abs(simd_dot(SIMD3<Float>(inst0.positionAndScale.x, inst0.positionAndScale.y, inst0.positionAndScale.z) - bearS0.position, bearS0.right))
            let holdRiderD = max(5.0, bearD - 28.0)
            let holdRiderS = course.sample(atDistance: Double(holdRiderD))
            var minLat: Float = startLat
            var minDistToRider: Float = 999.0
            var tSim: Double = 12.0
            for _ in 0..<240 { // 24 seconds — plenty of time to reach the 12m lateral or 16m radial halt gate
                haltSim.step(
                    species: .bear, plans: [boldBearPlan], course: course, terrainQuery: terrainQuery,
                    riderPos: holdRiderS.position, riderDist: holdRiderD, riderSpeed: 0.0,
                    worldTime: tSim, dt: 0.1, minDist: bearD - 160, maxDist: bearD + 160, into: &out
                )
                if let live = out.first {
                    let livePos = SIMD3<Float>(live.positionAndScale.x, live.positionAndScale.y, live.positionAndScale.z)
                    let sLive = course.sample(atDistance: Double(live.motionParams.w))
                    let lat = abs(simd_dot(livePos - sLive.position, sLive.right))
                    let distR = hypot(holdRiderS.position.x - livePos.x, holdRiderS.position.z - livePos.z)
                    minLat = min(minLat, lat)
                    minDistToRider = min(minDistToRider, distR)
                }
                tSim += 0.1
            }
            XCTAssertEqual(haltSim.phases(for: .bear).first, .curious, "Stationary rider 28m away should keep bold grizzly in curious mode")
            XCTAssertLessThan(minLat, startLat - 1.0, "Bold grizzly should approach significantly toward stationary rider")
            XCTAssertGreaterThanOrEqual(minLat, 11.4, "Bold grizzly must halt at the 12m road-clearance gate (with damping margin)")
            XCTAssertGreaterThanOrEqual(minDistToRider, 15.2, "Bold grizzly must halt at the 16m rider-distance gate (with damping margin)")
        }

        // 5c. Non-bold grizzly stays calmly planted in `.curious` (does not approach)
        if let calmBearPlan = bearPlans.first(where: { !$0.isBoldGrizzly && $0.courseDistance > 120.0 }) {
            let calmSim = WildlifeGroundAnimalSimulator()
            let inst0 = WildlifeGroundWalkerEvaluator.evaluatePlan(calmBearPlan, at: 12.0)
            let bearD = inst0.motionParams.w
            let holdRiderD = max(5.0, bearD - 30.0)
            let holdRiderS = course.sample(atDistance: Double(holdRiderD))
            var prevPos = SIMD3<Float>(inst0.positionAndScale.x, inst0.positionAndScale.y, inst0.positionAndScale.z)
            var lastStepDist: Float = 0.0
            var tSim: Double = 12.0
            for stepIdx in 0..<40 {
                calmSim.step(
                    species: .bear, plans: [calmBearPlan], course: course, terrainQuery: terrainQuery,
                    riderPos: holdRiderS.position, riderDist: holdRiderD, riderSpeed: 0.0,
                    worldTime: tSim, dt: 0.1, minDist: bearD - 160, maxDist: bearD + 160, into: &out
                )
                if let live = out.first {
                    let curPos = SIMD3<Float>(live.positionAndScale.x, live.positionAndScale.y, live.positionAndScale.z)
                    if stepIdx == 39 {
                        lastStepDist = hypot(curPos.x - prevPos.x, curPos.z - prevPos.z)
                    }
                    prevPos = curPos
                }
                tSim += 0.1
            }
            XCTAssertEqual(calmSim.phases(for: .bear).first, .curious, "Non-bold grizzly should watch calmly in curious mode")
            XCTAssertLessThan(lastStepDist / 0.1, 0.08, "Non-bold grizzly should come to a calm halt instead of lumbering toward rider")
        }

        // 5d. Close personal-space pass-by (<11.5m) finally causes grizzly to lope away (`.fleeing`)
        do {
            let closeSim = WildlifeGroundAnimalSimulator()
            let inst0 = WildlifeGroundWalkerEvaluator.evaluatePlan(boldBearPlan, at: 12.0)
            let bearPos = SIMD3<Float>(inst0.positionAndScale.x, inst0.positionAndScale.y, inst0.positionAndScale.z)
            let bearD = inst0.motionParams.w
            // Place rider only 8m from the grizzly (strictly inside bearSpec.fleeDistance == 11.5m)
            let closeRiderPos = bearPos + SIMD3<Float>(8.0, 0.0, 0.0)
            closeSim.step(
                species: .bear, plans: [boldBearPlan], course: course, terrainQuery: terrainQuery,
                riderPos: closeRiderPos, riderDist: bearD, riderSpeed: 8.0,
                worldTime: 12.0, dt: 0.1, minDist: bearD - 160, maxDist: bearD + 160, into: &out
            )
            XCTAssertLessThan(8.0, bearSpec.fleeDistance)
            XCTAssertEqual(closeSim.phases(for: .bear).first, .fleeing, "Grizzly must still retreat when cyclist crowds inside personal-space fleeDistance")
        }
    }

    func testLandAnimalBiomechanicalRigAndThreeBoneIK() throws {
        let landSpecies: [WildlifeSpecies] = [.brachiosaurus, .triceratops, .stag, .ibex, .bear, .walkingBird]

        // 1. Verify 3-bone limb IK bone-length conservation & exact anatomical joint bend directions on all 6 species!
        for sp in landSpecies {
            let def = try XCTUnwrap(LandAnimalRigSolver.skeletonDef(for: sp))
            let spec = try XCTUnwrap(sp.groundWalkSpec)

            // Test forelimb (or avian leg on grouse) during both stance and mid-swing flexion
            let fBind = def.forelimb
            let L1 = simd_length(fBind.mid1 - fBind.root)
            let L2 = simd_length(fBind.mid2 - fBind.mid1)
            let L3 = simd_length(fBind.ankle - fBind.mid2)
            let L4 = simd_length(fBind.foot - fBind.ankle)

            let solvedSwing = LandAnimalRigSolver.solveThreeBoneLimb(
                bind: fBind,
                sideSign: 1.0,
                rootWorld: fBind.root,
                footWorld: fBind.foot + SIMD3<Float>(0, fBind.walkLiftHeight, 0),
                footPitchRad: -fBind.swingFootDroopRad,
                groundNormal: SIMD3<Float>(0, 1, 0),
                stanceWeight: 0.0,
                swingLiftFrac: 1.0
            )
            XCTAssertEqual(simd_length(solvedSwing.j1 - solvedSwing.j0), L1, accuracy: 1e-3, "\(sp) forelimb L1 must be preserved")
            XCTAssertEqual(simd_length(solvedSwing.j2 - solvedSwing.j1), L2, accuracy: 1e-3, "\(sp) forelimb L2 must be preserved")
            XCTAssertEqual(simd_length(solvedSwing.j3 - solvedSwing.j2), L3, accuracy: 1e-3, "\(sp) forelimb L3 must be preserved")
            XCTAssertEqual(simd_length(solvedSwing.j4 - solvedSwing.j3), L4, accuracy: 1e-3, "\(sp) forelimb L4 must be preserved")

            if def.isBiped {
                // Avian leg: knee bends FORWARD (-Z) relative to hip-ankle chord; intertarsal joint bends BACKWARD (+Z)!
                let midKneeChordZ = 0.5 * (solvedSwing.j0.z + solvedSwing.j2.z)
                let midAnkleChordZ = 0.5 * (solvedSwing.j0.z + solvedSwing.j3.z)
                XCTAssertLessThan(solvedSwing.j1.z, midKneeChordZ, "Grouse avian knee must bend forward (-Z)")
                XCTAssertGreaterThan(solvedSwing.j2.z, midAnkleChordZ, "Grouse intertarsal ankle must bend backward (+Z)")
            } else {
                // Quadruped forelimb: elbow bends BACKWARD (+Z), carpus/wrist bends FORWARD (-Z) in swing!
                let elbowChordZ = 0.5 * (solvedSwing.j0.z + solvedSwing.j2.z)
                let carpusChordZ = 0.5 * (solvedSwing.j0.z + solvedSwing.j3.z)
                XCTAssertGreaterThan(solvedSwing.j1.z, elbowChordZ, "\(sp) forelimb elbow must bend backward (+Z)")
                XCTAssertLessThan(solvedSwing.j2.z, carpusChordZ, "\(sp) forelimb carpus must bend forward (-Z) during swing")

                if sp == .triceratops || sp == .bear {
                    XCTAssertGreaterThan(solvedSwing.j1.x, solvedSwing.j0.x, "\(sp) forelimb elbow should bow slightly outward laterally")
                }

                // Quadruped forelimb stance vs swing carpus ("front knee") check:
                // Under full weight-bearing stance (including compressed mid-stance/slope load), carpus must stay
                // straight/columnar (~< 6 deg) while elbow absorbs compression; during lifted swing, carpus flexes cleanly!
                let fSpanY = max(0.2, fBind.root.y - fBind.foot.y)
                for compFrac: Float in [0.0, 0.04, 0.10] {
                    let solvedStance = LandAnimalRigSolver.solveThreeBoneLimb(
                        bind: fBind,
                        sideSign: 1.0,
                        rootWorld: fBind.root - SIMD3<Float>(0, fSpanY * compFrac, 0),
                        footWorld: fBind.foot,
                        footPitchRad: 0.0,
                        groundNormal: SIMD3<Float>(0, 1, 0),
                        stanceWeight: 1.0,
                        swingLiftFrac: 0.0
                    )
                    XCTAssertEqual(simd_length(solvedStance.j1 - solvedStance.j0), L1, accuracy: 1e-3, "\(sp) stance L1 must be preserved")
                    XCTAssertEqual(simd_length(solvedStance.j2 - solvedStance.j1), L2, accuracy: 1e-3, "\(sp) stance L2 must be preserved")
                    XCTAssertEqual(simd_length(solvedStance.j3 - solvedStance.j2), L3, accuracy: 1e-3, "\(sp) stance L3 must be preserved")
                    let uFore = simd_normalize(solvedStance.j2 - solvedStance.j1)
                    let uCan = simd_normalize(solvedStance.j3 - solvedStance.j2)
                    let carpusBendDeg = acos(max(-1.0, min(1.0, simd_dot(uFore, uCan)))) * 180.0 / .pi
                    XCTAssertLessThan(carpusBendDeg, 6.0, "\(sp) weighted stance carpus ('front knee') must stay straight at \(Int(compFrac * 100))% compression (got \(carpusBendDeg) deg)")
                }
                let swFore = simd_normalize(solvedSwing.j2 - solvedSwing.j1)
                let swCan = simd_normalize(solvedSwing.j3 - solvedSwing.j2)
                let swingCarpusBendDeg = acos(max(-1.0, min(1.0, simd_dot(swFore, swCan)))) * 180.0 / .pi
                XCTAssertGreaterThan(swingCarpusBendDeg, 35.0, "\(sp) unweighted swing carpus ('front knee') must flex cleanly when lifted (got \(swingCarpusBendDeg) deg)")

                // Quadruped hindlimb: stifle bends FORWARD (-Z), hock/ankle bends BACKWARD (+Z)!
                let hBind = def.hindlimb
                let hL1 = simd_length(hBind.mid1 - hBind.root)
                let hL2 = simd_length(hBind.mid2 - hBind.mid1)
                let hL3 = simd_length(hBind.ankle - hBind.mid2)
                let hSolved = LandAnimalRigSolver.solveThreeBoneLimb(
                    bind: hBind,
                    sideSign: 1.0,
                    rootWorld: hBind.root,
                    footWorld: hBind.foot + SIMD3<Float>(0, hBind.walkLiftHeight * 0.6, 0),
                    footPitchRad: -0.2,
                    groundNormal: SIMD3<Float>(0, 1, 0),
                    stanceWeight: 0.0,
                    swingLiftFrac: 0.6
                )
                XCTAssertEqual(simd_length(hSolved.j1 - hSolved.j0), hL1, accuracy: 1e-3, "\(sp) hindlimb L1 must be preserved")
                XCTAssertEqual(simd_length(hSolved.j2 - hSolved.j1), hL2, accuracy: 1e-3, "\(sp) hindlimb L2 must be preserved")
                XCTAssertEqual(simd_length(hSolved.j3 - hSolved.j2), hL3, accuracy: 1e-3, "\(sp) hindlimb L3 must be preserved")
                let stifleChordZ = 0.5 * (hSolved.j0.z + hSolved.j2.z)
                let hockChordZ = 0.5 * (hSolved.j0.z + hSolved.j3.z)
                XCTAssertLessThan(hSolved.j1.z, stifleChordZ, "\(sp) hindlimb stifle/knee must bend forward (-Z)")
                XCTAssertGreaterThan(hSolved.j2.z, hockChordZ, "\(sp) hindlimb hock/ankle must bend backward (+Z)")
            }

            // 2. Steep hillside 4-foot ground-plane conformance + natural staggered resting stance + rigid skull!
            let testPitch: Float = 0.16
            let testCross: Float = 0.24 // ~14 deg sidehill!
            let slopeFwd = tan(testPitch)
            let slopeRight = tan(testCross)
            var mats: [simd_float4x4] = []
            let standInput = LandAnimalPoseInput(
                worldTime: 14.2,
                animSeed: 3.7,
                stridePhase: 0.0,
                gaitBlend: 0.0,
                runBlend: 0.0,
                turnBias: 0.0,
                terrainPitch: testPitch,
                terrainCrossSlope: testCross,
                lookYaw: 0.72,
                alertLevel: 0.9,
                headPitch: spec.curiousHeadPitch,
                walkDuty: spec.duty,
                runDuty: spec.runDuty,
                swingAmp: spec.swingAmp,
                runStrideBoost: spec.runStrideBoost
            )
            LandAnimalRigSolver.solveRig(species: sp, input: standInput, into: &mats)
            XCTAssertEqual(mats.count, LandAnimalRigSolver.boneCount)
            for m in mats {
                for c in 0..<4 {
                    XCTAssertTrue(m[c].x.isFinite && m[c].y.isFinite && m[c].z.isFinite && m[c].w.isFinite, "\(sp) rig matrix must be finite")
                }
            }

            // Verify planted standing feet sit flush on the exact tilted ground plane y = -z*slopeFwd + x*slopeRight!
            let lfBind = SIMD4<Float>(-def.forelimb.foot.x, def.forelimb.foot.y, def.forelimb.foot.z, 1.0)
            let rfBind = SIMD4<Float>( def.forelimb.foot.x, def.forelimb.foot.y, def.forelimb.foot.z, 1.0)
            let lfPosed = mats[LandAnimalBone.lfFoot.rawValue] * lfBind
            let rfPosed = mats[LandAnimalBone.rfFoot.rawValue] * rfBind
            let lfExpectedY = -lfPosed.z * slopeFwd + lfPosed.x * slopeRight
            let rfExpectedY = -rfPosed.z * slopeFwd + rfPosed.x * slopeRight
            XCTAssertEqual(lfPosed.y, lfExpectedY, accuracy: 0.025, "\(sp) left foot must rest flush on sloped terrain")
            XCTAssertEqual(rfPosed.y, rfExpectedY, accuracy: 0.025, "\(sp) right foot must rest flush on sloped terrain")
            // Natural asymmetric resting stagger (never a rigid wooden rectangle!)
            XCTAssertGreaterThan(abs(lfPosed.z - rfPosed.z), 0.02, "\(sp) standing feet should show natural resting stagger")

            if !def.isBiped {
                let lrBind = SIMD4<Float>(-def.hindlimb.foot.x, def.hindlimb.foot.y, def.hindlimb.foot.z, 1.0)
                let rrBind = SIMD4<Float>( def.hindlimb.foot.x, def.hindlimb.foot.y, def.hindlimb.foot.z, 1.0)
                let lrPosed = mats[LandAnimalBone.lrFoot.rawValue] * lrBind
                let rrPosed = mats[LandAnimalBone.rrFoot.rawValue] * rrBind
                let lrExpectedY = -lrPosed.z * slopeFwd + lrPosed.x * slopeRight
                let rrExpectedY = -rrPosed.z * slopeFwd + rrPosed.x * slopeRight
                XCTAssertEqual(lrPosed.y, lrExpectedY, accuracy: 0.025, "\(sp) left hind foot must rest flush on sloped terrain")
                XCTAssertEqual(rrPosed.y, rrExpectedY, accuracy: 0.025, "\(sp) right hind foot must rest flush on sloped terrain")
            }

            // 3. Verify 100% rigid skull transform (zero shearing of horns/antlers/frill/eyes!)
            let headMat = mats[LandAnimalBone.head.rawValue]
            let pA = SIMD4<Float>(def.headPos.x + 0.4, def.headPos.y + 0.5, def.headPos.z - 0.3, 1.0)
            let pB = SIMD4<Float>(def.snoutPos.x - 0.2, def.snoutPos.y + 0.2, def.snoutPos.z, 1.0)
            let bindDist = simd_length(SIMD3<Float>(pA.x - pB.x, pA.y - pB.y, pA.z - pB.z))
            let qA = headMat * pA
            let qB = headMat * pB
            let posedDist = simd_length(SIMD3<Float>(qA.x - qB.x, qA.y - qB.y, qA.z - qB.z))
            XCTAssertEqual(posedDist, bindDist, accuracy: 1e-4, "\(sp) skull bone must preserve rigid geometry with zero shear")
        }

        // 4. Verify Brachiosaurus elephantine high duty factor, full-stride straight-stance / bent-swing front carpus,
        //    and monotonic zero-moonwalk cervid gallop transition
        let brachSpec = try XCTUnwrap(WildlifeSpecies.brachiosaurus.groundWalkSpec)
        let brachDef = try XCTUnwrap(LandAnimalRigSolver.skeletonDef(for: .brachiosaurus))
        XCTAssertGreaterThanOrEqual(brachSpec.duty, 0.72, "Brachiosaurus should use elephantine high duty factor (>= 0.72)")
        let brachOffsets = LandAnimalRigSolver.gaitPhaseOffsets(model: brachDef.gaitModel, runBlend: 0.0)
        for terrainPitch: Float in [0.0, 0.14, -0.14, brachSpec.maxPitch, -brachSpec.maxPitch] {
            var maxStanceCarpusDeg: Float = 0.0
            var maxStanceElbowDeg: Float = 0.0
            var maxSwingCarpusDeg: Float = 0.0
            var walkMats: [simd_float4x4] = []
            for stepIdx in 0..<32 {
                let phase = Float(stepIdx) * (2.0 * .pi / 32.0)
                let walkIn = LandAnimalPoseInput(
                    worldTime: Double(stepIdx) * 0.15,
                    animSeed: 1.9,
                    stridePhase: phase,
                    gaitBlend: 1.0,
                    runBlend: 0.0,
                    turnBias: 0.0,
                    terrainPitch: terrainPitch,
                    terrainCrossSlope: 0.08,
                    lookYaw: 0.0,
                    alertLevel: 0.0,
                    headPitch: 0.0,
                    walkDuty: brachSpec.duty,
                    runDuty: brachSpec.runDuty,
                    swingAmp: brachSpec.swingAmp,
                    runStrideBoost: brachSpec.runStrideBoost
                )
                LandAnimalRigSolver.solveRig(species: .brachiosaurus, input: walkIn, into: &walkMats)
                for (sideSign, off, upperIdx, lowerIdx, cannonIdx) in [
                    (Float(-1.0), brachOffsets.lf, LandAnimalBone.lfUpper.rawValue, LandAnimalBone.lfLower.rawValue, LandAnimalBone.lfCannon.rawValue),
                    (Float(1.0),  brachOffsets.rf, LandAnimalBone.rfUpper.rawValue, LandAnimalBone.rfLower.rawValue, LandAnimalBone.rfCannon.rawValue)
                ] {
                    let b0 = SIMD4<Float>(brachDef.forelimb.root.x * sideSign, brachDef.forelimb.root.y, brachDef.forelimb.root.z, 1.0)
                    let b1 = SIMD4<Float>(brachDef.forelimb.mid1.x * sideSign, brachDef.forelimb.mid1.y, brachDef.forelimb.mid1.z, 1.0)
                    let b2 = SIMD4<Float>(brachDef.forelimb.mid2.x * sideSign, brachDef.forelimb.mid2.y, brachDef.forelimb.mid2.z, 1.0)
                    let b3 = SIMD4<Float>(brachDef.forelimb.ankle.x * sideSign, brachDef.forelimb.ankle.y, brachDef.forelimb.ankle.z, 1.0)
                    let p0 = walkMats[upperIdx] * b0
                    let p1u = walkMats[upperIdx] * b1
                    let p1 = walkMats[lowerIdx] * b1
                    let p2 = walkMats[lowerIdx] * b2
                    let p2c = walkMats[cannonIdx] * b2
                    let p3 = walkMats[cannonIdx] * b3
                    let vUpper = simd_normalize(SIMD3<Float>(p1u.x - p0.x, p1u.y - p0.y, p1u.z - p0.z))
                    let vFore = simd_normalize(SIMD3<Float>(p2.x - p1.x, p2.y - p1.y, p2.z - p1.z))
                    let vCan = simd_normalize(SIMD3<Float>(p3.x - p2c.x, p3.y - p2c.y, p3.z - p2c.z))
                    let elbowDeg = acos(max(-1.0, min(1.0, simd_dot(vUpper, vFore)))) * 180.0 / .pi
                    let carpusDeg = acos(max(-1.0, min(1.0, simd_dot(vFore, vCan)))) * 180.0 / .pi
                    let cyc = LandAnimalRigSolver.evalStepCycle(phaseRad: phase + off * 2.0 * .pi, duty: brachSpec.duty)
                    if cyc.yLift == 0.0 {
                        maxStanceCarpusDeg = max(maxStanceCarpusDeg, carpusDeg)
                        maxStanceElbowDeg = max(maxStanceElbowDeg, elbowDeg)
                    } else if cyc.yLift > 0.85 {
                        maxSwingCarpusDeg = max(maxSwingCarpusDeg, carpusDeg)
                    }
                }
            }
            let elbowLimit: Float = abs(terrainPitch) <= 0.15 ? 60.0 : 72.0
            XCTAssertLessThan(maxStanceCarpusDeg, 6.0, "Brachiosaurus forelimb carpus must stay straight during weighted stance (pitch=\(terrainPitch), max=\(maxStanceCarpusDeg) deg)")
            XCTAssertLessThan(maxStanceElbowDeg, elbowLimit, "Brachiosaurus forelimb stance elbow must stay bounded (pitch=\(terrainPitch), max=\(maxStanceElbowDeg) deg)")
            XCTAssertGreaterThan(maxSwingCarpusDeg, 40.0, "Brachiosaurus forelimb carpus must flex cleanly during lifted swing (pitch=\(terrainPitch), max=\(maxSwingCarpusDeg) deg)")
        }

        // 4b. Verify gallop + wading forelimb swing never over-folds the elbow or carpus into self-intersection,
        //     and steep-slope walking lift-off stays smooth without carpus snap across all 5 quadrupeds
        for sp in [WildlifeSpecies.brachiosaurus, .triceratops, .stag, .ibex, .bear] {
            let def = try XCTUnwrap(LandAnimalRigSolver.skeletonDef(for: sp))
            let spec = try XCTUnwrap(sp.groundWalkSpec)
            var runMats: [simd_float4x4] = []
            for (terrainPitch, crossSlope, wadeNorm) in [
                (Float(0.0), Float(0.0), Float(0.0)),
                (Float(0.14), Float(0.08), Float(0.0)),
                (spec.maxPitch, Float(0.15), Float(0.0)),
                (Float(0.0), Float(0.0), Float(1.0))
            ] {
                var maxElbowDeg: Float = 0.0
                var maxCarpusDeg: Float = 0.0
                let slopeFwd = tan(terrainPitch)
                let slopeRight = tan(crossSlope)
                for stepIdx in 0..<64 {
                    let phase = Float(stepIdx) * (2.0 * .pi / 64.0)
                    let runIn = LandAnimalPoseInput(
                        worldTime: Double(stepIdx) * 0.075,
                        animSeed: 1.9,
                        stridePhase: phase,
                        gaitBlend: 1.0,
                        runBlend: 1.0,
                        turnBias: 0.0,
                        terrainPitch: terrainPitch,
                        terrainCrossSlope: crossSlope,
                        lookYaw: 0.0,
                        alertLevel: 1.0,
                        headPitch: 0.0,
                        walkDuty: spec.duty,
                        runDuty: spec.runDuty,
                        swingAmp: spec.swingAmp,
                        runStrideBoost: spec.runStrideBoost,
                        wadeDepthNorm: wadeNorm
                    )
                    LandAnimalRigSolver.solveRig(species: sp, input: runIn, into: &runMats)
                    for (sideSign, upperIdx, lowerIdx, cannonIdx, footIdx) in [
                        (Float(-1.0), LandAnimalBone.lfUpper.rawValue, LandAnimalBone.lfLower.rawValue, LandAnimalBone.lfCannon.rawValue, LandAnimalBone.lfFoot.rawValue),
                        (Float(1.0),  LandAnimalBone.rfUpper.rawValue, LandAnimalBone.rfLower.rawValue, LandAnimalBone.rfCannon.rawValue, LandAnimalBone.rfFoot.rawValue)
                    ] {
                        let b0 = SIMD4<Float>(def.forelimb.root.x * sideSign, def.forelimb.root.y, def.forelimb.root.z, 1.0)
                        let b1 = SIMD4<Float>(def.forelimb.mid1.x * sideSign, def.forelimb.mid1.y, def.forelimb.mid1.z, 1.0)
                        let b2 = SIMD4<Float>(def.forelimb.mid2.x * sideSign, def.forelimb.mid2.y, def.forelimb.mid2.z, 1.0)
                        let b3 = SIMD4<Float>(def.forelimb.ankle.x * sideSign, def.forelimb.ankle.y, def.forelimb.ankle.z, 1.0)
                        let b4 = SIMD4<Float>(def.forelimb.foot.x * sideSign, def.forelimb.foot.y, def.forelimb.foot.z, 1.0)
                        let p0 = runMats[upperIdx] * b0
                        let p1u = runMats[upperIdx] * b1
                        let p1 = runMats[lowerIdx] * b1
                        let p2 = runMats[lowerIdx] * b2
                        let p2c = runMats[cannonIdx] * b2
                        let p3 = runMats[cannonIdx] * b3
                        let p4 = runMats[footIdx] * b4
                        let groundAtFoot = -p4.z * slopeFwd + p4.x * slopeRight
                        XCTAssertGreaterThanOrEqual(p4.y, groundAtFoot - 0.005, "\(sp) gallop forefoot must not penetrate terrain (pitch=\(terrainPitch), cross=\(crossSlope), footY=\(p4.y), groundY=\(groundAtFoot))")
                        let vUpper = simd_normalize(SIMD3<Float>(p1u.x - p0.x, p1u.y - p0.y, p1u.z - p0.z))
                        let vFore = simd_normalize(SIMD3<Float>(p2.x - p1.x, p2.y - p1.y, p2.z - p1.z))
                        let vCan = simd_normalize(SIMD3<Float>(p3.x - p2c.x, p3.y - p2c.y, p3.z - p2c.z))
                        let elbowDeg = acos(max(-1.0, min(1.0, simd_dot(vUpper, vFore)))) * 180.0 / .pi
                        let carpusDeg = acos(max(-1.0, min(1.0, simd_dot(vFore, vCan)))) * 180.0 / .pi
                        maxElbowDeg = max(maxElbowDeg, elbowDeg)
                        maxCarpusDeg = max(maxCarpusDeg, carpusDeg)
                    }
                }
                let elbowBound: Float = ((sp == .bear || sp == .triceratops) && terrainPitch == 0.0 && wadeNorm == 0.0) ? 90.0 : 120.0
                XCTAssertLessThan(maxElbowDeg, elbowBound, "\(sp) gallop/wading forelimb elbow must not over-fold (pitch=\(terrainPitch), cross=\(crossSlope), wade=\(wadeNorm), max=\(maxElbowDeg) deg)")
                XCTAssertLessThan(maxCarpusDeg, 140.0, "\(sp) gallop/wading forelimb carpus must stay bounded (pitch=\(terrainPitch), cross=\(crossSlope), wade=\(wadeNorm), max=\(maxCarpusDeg) deg)")
            }

            // Steep-slope walking continuity (both forelimbs) & full-production-slope swing ground clearance
            let maxProdCross = min(0.45, spec.maxPitch * 1.35)
            for (terrainPitch, crossSlope) in [(-spec.maxPitch, Float(-0.15)), (spec.maxPitch, Float(0.15)), (spec.maxPitch, maxProdCross), (-spec.maxPitch, maxProdCross)] {
                let slopeFwd = tan(terrainPitch)
                let slopeRight = tan(crossSlope)
                var prevCarpusL: Float? = nil
                var prevCarpusR: Float? = nil
                var maxStepDeg: Float = 0.0
                for stepIdx in 0...256 {
                    let phase = Float(stepIdx % 256) * (2.0 * .pi / 256.0)
                    let walkIn = LandAnimalPoseInput(
                        worldTime: 10.0,
                        animSeed: 1.9,
                        stridePhase: phase,
                        gaitBlend: 1.0,
                        runBlend: 0.0,
                        turnBias: 0.0,
                        terrainPitch: terrainPitch,
                        terrainCrossSlope: crossSlope,
                        lookYaw: 0.0,
                        alertLevel: 0.0,
                        headPitch: 0.0,
                        walkDuty: spec.duty,
                        runDuty: spec.runDuty,
                        swingAmp: spec.swingAmp,
                        runStrideBoost: spec.runStrideBoost
                    )
                    LandAnimalRigSolver.solveRig(species: sp, input: walkIn, into: &runMats)
                    for (isRight, sideSign, lowerIdx, cannonIdx, footIdx) in [
                        (false, Float(-1.0), LandAnimalBone.lfLower.rawValue, LandAnimalBone.lfCannon.rawValue, LandAnimalBone.lfFoot.rawValue),
                        (true,  Float(1.0),  LandAnimalBone.rfLower.rawValue, LandAnimalBone.rfCannon.rawValue, LandAnimalBone.rfFoot.rawValue)
                    ] {
                        let b1 = SIMD4<Float>(def.forelimb.mid1.x * sideSign, def.forelimb.mid1.y, def.forelimb.mid1.z, 1.0)
                        let b2 = SIMD4<Float>(def.forelimb.mid2.x * sideSign, def.forelimb.mid2.y, def.forelimb.mid2.z, 1.0)
                        let b3 = SIMD4<Float>(def.forelimb.ankle.x * sideSign, def.forelimb.ankle.y, def.forelimb.ankle.z, 1.0)
                        let b4 = SIMD4<Float>(def.forelimb.foot.x * sideSign, def.forelimb.foot.y, def.forelimb.foot.z, 1.0)
                        let p1 = runMats[lowerIdx] * b1
                        let p2 = runMats[lowerIdx] * b2
                        let p2c = runMats[cannonIdx] * b2
                        let p3 = runMats[cannonIdx] * b3
                        let p4 = runMats[footIdx] * b4
                        let groundAtFoot = -p4.z * slopeFwd + p4.x * slopeRight
                        XCTAssertGreaterThanOrEqual(p4.y, groundAtFoot - 0.005, "\(sp) walking forefoot must stay above terrain (pitch=\(terrainPitch), cross=\(crossSlope), footY=\(p4.y), groundY=\(groundAtFoot))")
                        let vFore = simd_normalize(SIMD3<Float>(p2.x - p1.x, p2.y - p1.y, p2.z - p1.z))
                        let vCan = simd_normalize(SIMD3<Float>(p3.x - p2c.x, p3.y - p2c.y, p3.z - p2c.z))
                        let carpusDeg = acos(max(-1.0, min(1.0, simd_dot(vFore, vCan)))) * 180.0 / .pi
                        if isRight {
                            if let prev = prevCarpusR { maxStepDeg = max(maxStepDeg, abs(carpusDeg - prev)) }
                            prevCarpusR = carpusDeg
                        } else {
                            if let prev = prevCarpusL { maxStepDeg = max(maxStepDeg, abs(carpusDeg - prev)) }
                            prevCarpusL = carpusDeg
                        }
                    }
                }
                if abs(crossSlope) <= 0.16 {
                    XCTAssertLessThan(maxStepDeg, 16.0, "\(sp) forelimb carpus must not snap at steep-slope lift-off (pitch=\(terrainPitch), cross=\(crossSlope), maxStep=\(maxStepDeg) deg)")
                } else {
                    XCTAssertLessThan(maxStepDeg, 22.0, "\(sp) forelimb carpus step must stay bounded even at max cross-slope (pitch=\(terrainPitch), cross=\(crossSlope), maxStep=\(maxStepDeg) deg)")
                }
            }
        }
        let cervidWalk = LandAnimalRigSolver.gaitPhaseOffsets(model: .cervid, runBlend: 0.0)
        let cervidGallop = LandAnimalRigSolver.gaitPhaseOffsets(model: .cervid, runBlend: 1.0)
        func circDist(_ a: Float, _ b: Float) -> Float {
            let d = abs(a - b).truncatingRemainder(dividingBy: 1.0)
            return min(d, 1.0 - d)
        }
        XCTAssertLessThanOrEqual(circDist(cervidWalk.lf, cervidGallop.lf), 0.21)
        XCTAssertLessThanOrEqual(circDist(cervidWalk.rf, cervidGallop.rf), 0.21)
        XCTAssertLessThanOrEqual(circDist(cervidWalk.lr, cervidGallop.lr), 0.21)
        XCTAssertLessThanOrEqual(circDist(cervidWalk.rr, cervidGallop.rr), 0.21)

        // 5. Verify Walking Grouse true optokinetic hold-and-thrust head-bobbing
        let bob0 = LandAnimalRigSolver.evalAvianHeadBob(stridePhase: 0.10)
        let bob1 = LandAnimalRigSolver.evalAvianHeadBob(stridePhase: 0.80)
        let bob2 = LandAnimalRigSolver.evalAvianHeadBob(stridePhase: 1.50)
        let d01 = bob1.zNorm - bob0.zNorm
        let d12 = bob2.zNorm - bob1.zNorm
        XCTAssertGreaterThan(d01, 0.2, "During hold phase, grouse head must slide linearly backward in body space")
        XCTAssertEqual(d01, d12, accuracy: 1e-3, "Avian hold phase velocity must be strictly linear to stabilize vision")

        // 6. Verify WildlifeGroundAnimalSimulator.stepWithRig & evaluateSnapshotWithRig emit exact 25*N matrices
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        let sim = WildlifeGroundAnimalSimulator()
        var insts: [WildlifeInstance] = []
        var rigBones: [simd_float4x4] = []
        let brachPlans = try XCTUnwrap(alpineData.wildlife.walkerPlans[.brachiosaurus])
        sim.stepWithRig(
            species: .brachiosaurus, plans: brachPlans, course: course, terrainQuery: alpineData.wildlife.terrainQuery,
            riderPos: .zero, riderDist: 0, riderSpeed: 8.0, worldTime: 12.0, dt: 0.05,
            minDist: -500, maxDist: Float(course.totalDistance) + 500, density: 1.0,
            into: &insts, outRigBones: &rigBones
        )
        XCTAssertFalse(insts.isEmpty)
        XCTAssertEqual(rigBones.count, insts.count * LandAnimalRigSolver.boneCount)

        // 7. Verify exact 4-foot convex-crest grounding via `footGroundYOverrides` (prevents front/rear paw hover on hillocks!)
        let bearDef = try XCTUnwrap(LandAnimalRigSolver.skeletonDef(for: .bear))
        let bearSpec = try XCTUnwrap(WildlifeSpecies.bear.groundWalkSpec)
        let crestOverrides = SIMD4<Float>(-0.18, -0.16, -0.15, -0.17)
        let crestInput = LandAnimalPoseInput(
            worldTime: 6.0,
            animSeed: 2.1,
            stridePhase: 0.0,
            gaitBlend: 0.0,
            runBlend: 0.0,
            turnBias: 0.0,
            terrainPitch: 0.0,
            terrainCrossSlope: 0.0,
            lookYaw: 0.0,
            alertLevel: 0.2,
            headPitch: 0.0,
            walkDuty: bearSpec.duty,
            runDuty: bearSpec.runDuty,
            swingAmp: bearSpec.swingAmp,
            runStrideBoost: bearSpec.runStrideBoost,
            footGroundYOverrides: crestOverrides
        )
        var crestMats: [simd_float4x4] = []
        LandAnimalRigSolver.solveRig(species: .bear, input: crestInput, into: &crestMats)
        let bearLF = crestMats[LandAnimalBone.lfFoot.rawValue] * SIMD4<Float>(-bearDef.forelimb.foot.x, 0, bearDef.forelimb.foot.z, 1)
        let bearRF = crestMats[LandAnimalBone.rfFoot.rawValue] * SIMD4<Float>( bearDef.forelimb.foot.x, 0, bearDef.forelimb.foot.z, 1)
        let bearLR = crestMats[LandAnimalBone.lrFoot.rawValue] * SIMD4<Float>(-bearDef.hindlimb.foot.x, 0, bearDef.hindlimb.foot.z, 1)
        let bearRR = crestMats[LandAnimalBone.rrFoot.rawValue] * SIMD4<Float>( bearDef.hindlimb.foot.x, 0, bearDef.hindlimb.foot.z, 1)
        XCTAssertEqual(bearLF.y, crestOverrides.x, accuracy: 0.02, "LF paw must plant flush on convex crest terrain")
        XCTAssertEqual(bearRF.y, crestOverrides.y, accuracy: 0.02, "RF paw must plant flush on convex crest terrain")
        XCTAssertEqual(bearLR.y, crestOverrides.z, accuracy: 0.02, "LR paw must plant flush on convex crest terrain")
        XCTAssertEqual(bearRR.y, crestOverrides.w, accuracy: 0.02, "RR paw must plant flush on convex crest terrain")

        // 8. Left-side (`sideSign: -1.0`) IK, over-reach clamping (`D > Ltot`), and walking stance on slope
        let stagDef = try XCTUnwrap(LandAnimalRigSolver.skeletonDef(for: .stag))
        let stagSpec = try XCTUnwrap(WildlifeSpecies.stag.groundWalkSpec)
        let leftFore = LandAnimalRigSolver.solveThreeBoneLimb(
            bind: stagDef.forelimb,
            sideSign: -1.0,
            rootWorld: SIMD3<Float>(-stagDef.forelimb.root.x, stagDef.forelimb.root.y, stagDef.forelimb.root.z),
            footWorld: SIMD3<Float>(-stagDef.forelimb.foot.x, -0.60, stagDef.forelimb.foot.z), // deliberate over-reach!
            footPitchRad: 0.0,
            groundNormal: SIMD3<Float>(0, 1, 0),
            stanceWeight: 1.0,
            swingLiftFrac: 0.0
        )
        let fL1 = simd_length(stagDef.forelimb.mid1 - stagDef.forelimb.root)
        let fL2 = simd_length(stagDef.forelimb.mid2 - stagDef.forelimb.mid1)
        let fL3 = simd_length(stagDef.forelimb.ankle - stagDef.forelimb.mid2)
        let fL4 = simd_length(stagDef.forelimb.foot - stagDef.forelimb.ankle)
        XCTAssertEqual(simd_length(leftFore.j1 - leftFore.j0), fL1, accuracy: 1e-3, "Left over-reached forelimb L1 preserved")
        XCTAssertEqual(simd_length(leftFore.j2 - leftFore.j1), fL2, accuracy: 1e-3, "Left over-reached forelimb L2 preserved")
        XCTAssertEqual(simd_length(leftFore.j3 - leftFore.j2), fL3, accuracy: 1e-3, "Left over-reached forelimb L3 preserved")
        XCTAssertEqual(simd_length(leftFore.j4 - leftFore.j3), fL4, accuracy: 1e-3, "Left over-reached forelimb L4 preserved")
        XCTAssertLessThan(leftFore.j1.x, 0.0, "Left limb must stay on -X side")

        // 9. Frame-to-frame bone-matrix continuity across cervid walk -> gallop acceleration (catches neck/gait snaps!)
        var prevMats: [simd_float4x4]? = nil
        var maxHeadDelta: Float = 0.0
        for step in 0...40 {
            let frac = Float(step) / 40.0
            let accelInput = LandAnimalPoseInput(
                worldTime: 10.0 + Double(step) * 0.025,
                animSeed: 1.3,
                stridePhase: Float(step) * 0.14,
                gaitBlend: 1.0,
                runBlend: frac,
                turnBias: 0.0,
                terrainPitch: 0.12,
                terrainCrossSlope: 0.10,
                lookYaw: 0.0,
                alertLevel: frac,
                headPitch: 0.08 * frac,
                walkDuty: stagSpec.duty,
                runDuty: stagSpec.runDuty,
                swingAmp: stagSpec.swingAmp,
                runStrideBoost: stagSpec.runStrideBoost
            )
            var curMats: [simd_float4x4] = []
            LandAnimalRigSolver.solveRig(species: .stag, input: accelInput, into: &curMats)
            if let prev = prevMats {
                let snoutBind = SIMD4<Float>(stagDef.snoutPos.x, stagDef.snoutPos.y, stagDef.snoutPos.z, 1.0)
                let p0 = prev[LandAnimalBone.head.rawValue] * snoutBind
                let p1 = curMats[LandAnimalBone.head.rawValue] * snoutBind
                maxHeadDelta = max(maxHeadDelta, simd_length(SIMD3<Float>(p1.x - p0.x, p1.y - p0.y, p1.z - p0.z)))
            }
            prevMats = curMats
        }
        XCTAssertLessThan(maxHeadDelta, 0.08, "Cervid neck/head must transition smoothly across runBlend=0..1 without snapping")

        // 10. Verify evaluateSnapshotWithRig emits 25*N matrices and sampleFootGroundYOverrides works on real terrain + fallback!
        var snapInsts: [WildlifeInstance] = []
        var snapBones: [simd_float4x4] = []
        WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
            species: .brachiosaurus, plans: brachPlans, course: course, terrainQuery: alpineData.wildlife.terrainQuery,
            riderPos: .zero, riderSpeed: 8.0, worldTime: 12.0,
            minDist: -500, maxDist: Float(course.totalDistance) + 500, density: 1.0,
            into: &snapInsts, outRigBones: &snapBones
        )
        XCTAssertFalse(snapInsts.isEmpty)
        XCTAssertEqual(snapBones.count, snapInsts.count * LandAnimalRigSolver.boneCount)
        if let firstBrach = snapInsts.first {
            let bPos = SIMD3<Float>(firstBrach.positionAndScale.x, firstBrach.positionAndScale.y, firstBrach.positionAndScale.z)
            let ov = WildlifeGroundAnimalSimulator.sampleFootGroundYOverrides(
                species: .brachiosaurus, pos: bPos, yaw: firstBrach.motionParams.x,
                pitch: firstBrach.motionParams.y, crossSlope: 0.08,
                scale: firstBrach.positionAndScale.w, courseDist: firstBrach.motionParams.w,
                spec: brachSpec, course: course, terrainQuery: alpineData.wildlife.terrainQuery
            )
            XCTAssertNotNil(ov, "Real terrain foot ground Y sampling should succeed on valid course positions")
            // Far off-terrain fallback should return tangent-plane height instead of zero
            let offPos = bPos + SIMD3<Float>(250.0, 0.0, 250.0)
            let fbOv = WildlifeGroundAnimalSimulator.sampleFootGroundYOverrides(
                species: .brachiosaurus, pos: offPos, yaw: 0.0,
                pitch: 0.20, crossSlope: 0.0,
                scale: 1.0, courseDist: firstBrach.motionParams.w,
                spec: brachSpec, course: course, terrainQuery: alpineData.wildlife.terrainQuery
            )
            if let fb = fbOv {
                XCTAssertGreaterThan(fb.x, 0.10, "Fallback on uphill forelimb must use tangent plane (-z*tan(pitch)), not 0.0")
            }
        }

        // 11. Verify Grizzly Bear mesh eyes sit visibly outside the head fur surface and shaggy fur finish is bear-only!
        let archetypes = WildlifeSystem.buildArchetypes()
        let bearVerts = archetypes.meshes[.bear] ?? []
        let stagVerts = archetypes.meshes[.stag] ?? []
        XCTAssertFalse(bearVerts.isEmpty)
        let bearEyeVerts = bearVerts.filter { v in
            v.extra.y > 0.90 && v.position.z < -1.28 && v.position.z > -1.40 && v.position.y > 1.18 && abs(v.position.x) > 0.10
        }
        let bearHeadFurNearEye = bearVerts.filter { v in
            v.extra.y > 0.04 && v.extra.y < 0.20 && abs(v.position.z - (-1.335)) < 0.045 && abs(v.position.y - 1.225) < 0.045
        }
        XCTAssertFalse(bearEyeVerts.isEmpty, "Grizzly bear mesh must contain eye vertices near the brow")
        XCTAssertFalse(bearHeadFurNearEye.isEmpty, "Grizzly bear mesh must contain shaggy head fur (`finFurShaggy`) near the brow")
        let maxEyeX = bearEyeVerts.map { abs($0.position.x) }.max() ?? 0.0
        let maxHeadSurfaceX = bearHeadFurNearEye.map { abs($0.position.x) }.max() ?? 0.0
        XCTAssertGreaterThan(maxEyeX, maxHeadSurfaceX + 0.015, "Grizzly eyes must protrude visibly outside the head fur surface (not buried)")
        // Ensure sleek cervids (stag) do NOT receive shaggy bear fur finish
        let stagShaggyVerts = stagVerts.filter { $0.extra.y > 0.04 && $0.extra.y < 0.20 }
        XCTAssertTrue(stagShaggyVerts.isEmpty, "Red Deer Stag must keep sleek fur (`finish <= 0.04`), not grizzly shag")
    }

    func testLandAnimalsNeverTeleportOrBlinkOutAcrossFullCourseRideAlpineHigh() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        verifyLandAnimalsNeverTeleport(styleName: "AlpineHigh", wildlife: AlpineHighMeshBuilder.buildCourseData(course: course).wildlife, course: course)
    }

    func testLandAnimalsNeverTeleportOrBlinkOutAcrossFullCourseRideForestValley() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        verifyLandAnimalsNeverTeleport(styleName: "ForestValley", wildlife: NatureMeshBuilder.buildCourseData(course: course).wildlife, course: course)
    }

    private func verifyLandAnimalsNeverTeleport(styleName: String, wildlife: WildlifeCourseData, course: Course) {
        let sim = WildlifeGroundAnimalSimulator()
        let landSpecies: [WildlifeSpecies] = [.stag, .ibex, .bear, .walkingBird, .triceratops, .brachiosaurus]
        var outInsts: [WildlifeInstance] = []
        var outBones: [simd_float4x4] = []

        // Track every animal by unique (species, hueShift, densityThreshold) key across the entire ride!
        struct TrackedAnimal {
            var pos: SIMD3<Float>
            var courseDist: Float
            var yaw: Float
            var stridePhase: Float
            var gaitBlend: Float
            var lastStep: Int
        }
        var prevByKey: [String: TrackedAnimal] = [:]
        var maxJumpMeters: Float = 0.0
        var worstJumpDesc = ""
        var teleportCount = 0
        var blinkOutCount = 0
        var phasePopCount = 0
        var worstPhasePopDesc = ""
        var crabWalkCount = 0
        var worstCrabDesc = ""

        let dt: Float = 0.05 // 20Hz simulation across full workout
        let totalSteps = 5000 // 250 seconds (~2.5 km of riding encountering dozens of stags, bears, dinos)
        var worldT: Double = 0.0

        for stepIdx in 0..<totalSteps {
            worldT += Double(dt)
            let sample = course.sample(atTime: worldT)
            let riderDist = Float(sample.distance)
            let riderPos = sample.position
            let riderSpeed: Float = 10.5
            let minDist = riderDist - 120.0
            let maxDist = riderDist + 680.0

            for sp in landSpecies {
                guard let plans = wildlife.walkerPlans[sp], !plans.isEmpty,
                      let spec = sp.groundWalkSpec else { continue }
                sim.stepWithRig(
                    species: sp,
                    plans: plans,
                    course: course,
                    terrainQuery: wildlife.terrainQuery,
                    riderPos: riderPos,
                    riderDist: riderDist,
                    riderSpeed: riderSpeed,
                    worldTime: worldT,
                    dt: dt,
                    minDist: minDist,
                    maxDist: maxDist,
                    density: 1.0,
                    into: &outInsts,
                    outRigBones: &outBones
                )
                // Max physical distance an animal can travel in `dt` at full sprint + small margin
                let maxAllowedStep = max(0.35, spec.runSpeed * dt * 1.85 + 0.12)
                // Max stride phase advance per 50ms frame even at full sprint
                let maxAllowedPhaseStep: Float = 2.2
                for inst in outInsts {
                    let key = "\(sp.rawValue)_\(Int((inst.behaviorParams.x * 10000).rounded()))_\(Int((inst.behaviorParams.y * 10000).rounded()))"
                    let pos = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                    let yaw = inst.motionParams.x
                    let phase = inst.motionParams.z
                    let gaitB = inst.behaviorParams.w
                    if let prev = prevByKey[key] {
                        let dx = pos.x - prev.pos.x
                        let dz = pos.z - prev.pos.z
                        let jumpXZ = hypot(dx, dz)
                        let jumpY = abs(pos.y - prev.pos.y)
                        let stepGap = stepIdx - prev.lastStep
                        if stepGap > 1 && prev.courseDist > riderDist - 60.0 && prev.courseDist < riderDist + 400.0 {
                            blinkOutCount += 1
                        }
                        if stepGap == 1 && (jumpXZ > maxAllowedStep || jumpY > 0.60) {
                            teleportCount += 1
                            if jumpXZ > maxJumpMeters {
                                maxJumpMeters = jumpXZ
                                worstJumpDesc = "\(styleName) \(sp) at t=\(String(format: "%.2f", worldT))s riderD=\(Int(riderDist))m jumped \(String(format: "%.2f", jumpXZ))m XZ (dY=\(String(format: "%.2f", jumpY))m) from \(prev.pos) to \(pos)"
                            }
                        }
                        if stepGap == 1 && max(gaitB, prev.gaitBlend) > 0.25 {
                            let dPhase = abs(atan2(sin(phase - prev.stridePhase), cos(phase - prev.stridePhase)))
                            if dPhase > maxAllowedPhaseStep {
                                phasePopCount += 1
                                worstPhasePopDesc = "\(styleName) \(sp) at t=\(String(format: "%.2f", worldT))s phase jumped \(String(format: "%.2f", dPhase)) rad"
                            }
                        }
                        if stepGap == 1 && jumpXZ > 0.025 {
                            let travelYaw = atan2(dx, -dz)
                            let headingDiff = abs(atan2(sin(travelYaw - yaw), cos(travelYaw - yaw)))
                            if headingDiff > 0.45 {
                                crabWalkCount += 1
                                if worstCrabDesc.isEmpty {
                                    worstCrabDesc = "\(styleName) \(sp) at t=\(String(format: "%.2f", worldT))s moved \(String(format: "%.3f", jumpXZ))m at headingDiff=\(String(format: "%.2f", headingDiff)) rad"
                                }
                            }
                        }
                    }
                    prevByKey[key] = TrackedAnimal(pos: pos, courseDist: inst.motionParams.w, yaw: yaw, stridePhase: phase, gaitBlend: gaitB, lastStep: stepIdx)
                }
            }
        }
        XCTAssertEqual(teleportCount, 0, "\(styleName): detected \(teleportCount) single-frame teleports! Worst: \(worstJumpDesc)")
        XCTAssertEqual(blinkOutCount, 0, "\(styleName): detected \(blinkOutCount) mid-visibility blink-outs!")
        XCTAssertEqual(phasePopCount, 0, "\(styleName): detected \(phasePopCount) leg phase pops! Worst: \(worstPhasePopDesc)")
        XCTAssertEqual(crabWalkCount, 0, "\(styleName): detected \(crabWalkCount) crab-walk/backwards-walk frames! First: \(worstCrabDesc)")
    }

    @MainActor
    func testVisualOverhaulVariantsTargetsRiderTorsoAndCompositeMasks() throws {
        // 1. Multi-variant tree archetypes are non-empty, valid triangles, and geometrically distinct
        let archetypes = NatureMeshBuilder.buildArchetypes()
        XCTAssertEqual(archetypes.coniferVariants.count, 3, "Expected 3 conifer variants")
        XCTAssertEqual(archetypes.broadleafVariants.count, 2, "Expected 2 broadleaf variants")
        XCTAssertEqual(archetypes.birchVariants.count, 2, "Expected 2 birch variants")
        for (name, variants) in [
            ("conifer", archetypes.coniferVariants),
            ("broadleaf", archetypes.broadleafVariants),
            ("birch", archetypes.birchVariants)
        ] {
            for (idx, verts) in variants.enumerated() {
                XCTAssertGreaterThan(verts.count, 90, "\(name) variant \(idx) should contain substantial geometry")
                XCTAssertEqual(verts.count % 3, 0, "\(name) variant \(idx) must be complete triangles")
            }
            // Variant 0 and variant 1 must differ geometrically (distinct silhouette)
            let v0 = variants[0]
            let v1 = variants[1]
            let sameCountAndPositions = (v0.count == v1.count) && zip(v0, v1).allSatisfy { simd_distance($0.position, $1.position) < 1e-4 }
            XCTAssertFalse(sameCountAndPositions, "\(name) variants 0 and 1 must be distinct silhouettes")
        }

        // 2. partitionVariantInstances covers every instance exactly once and preserves sorted courseDist order
        let synthInstances: [NatureInstance] = (0..<120).map { i in
            let dist = Float(i) * 4.5
            return NatureInstance(
                position: SIMD3<Float>(sin(Float(i) * 0.7) * 40.0, 0.0, -dist),
                scale: 1.0,
                yaw: Float(i) * 0.2,
                hueShift: 0.0,
                swayPhase: Float(i) * 0.1,
                courseDistance: dist
            )
        }
        let buckets = MetalRideRenderer.partitionVariantInstances(synthInstances, variantCount: 3)
        XCTAssertEqual(buckets.count, 3)
        XCTAssertEqual(buckets.reduce(0) { $0 + $1.count }, synthInstances.count, "Every instance must be assigned to exactly one bucket")
        var seenDists = Set<Float>()
        for (bIdx, bucket) in buckets.enumerated() {
            XCTAssertFalse(bucket.isEmpty, "Bucket \(bIdx) should receive instances across 120 spatially distributed trees")
            var prevDist: Float = -Float.greatestFiniteMagnitude
            for inst in bucket {
                XCTAssertGreaterThanOrEqual(inst.params.w, prevDist, "Bucket \(bIdx) must preserve non-decreasing courseDist order")
                prevDist = inst.params.w
                XCTAssertTrue(seenDists.insert(inst.params.w).inserted, "Duplicate instance detected across variant buckets")
            }
        }
        XCTAssertEqual(seenDists.count, synthInstances.count)

        // 3. Sculpted anatomical torso: extra.z == 2.0 strictly on matJersey bands, per-vertex interpolated extra.y, valid UVs
        var riderVerts: [RideVertex] = []
        RiderMeshBuilder.build(pose: RiderAnimator.snapPose(cadenceRPM: 90, speedMS: 10.0, curvature: 0.0, powerFraction: 0.75), into: &riderVerts)
        let clothVerts = riderVerts.filter { $0.extra.z > 1.5 }
        XCTAssertFalse(clothVerts.isEmpty)
        for v in clothVerts {
            XCTAssertGreaterThan(v.extra.w, 0.62, "extra.z == 2.0 must only appear on matJersey vertices")
            XCTAssertLessThan(v.extra.w, 0.88, "extra.z == 2.0 must not appear on taillight or non-jersey vertices")
            XCTAssertGreaterThanOrEqual(v.uv.x, 0.0)
            XCTAssertLessThanOrEqual(v.uv.x, 1.0)
            XCTAssertGreaterThanOrEqual(v.uv.y, 0.0)
            XCTAssertLessThanOrEqual(v.uv.y, 1.0)
        }
        // Verify triangles on the back torso interpolate extra.y (not flat per-band constants)
        var interpolatedTriCount = 0
        for tri in stride(from: 0, to: riderVerts.count - 2, by: 3) {
            let a = riderVerts[tri], b = riderVerts[tri + 1], c = riderVerts[tri + 2]
            if a.extra.z > 1.5 && b.extra.z > 1.5 && c.extra.z > 1.5 {
                let span = max(a.extra.y, max(b.extra.y, c.extra.y)) - min(a.extra.y, min(b.extra.y, c.extra.y))
                if span > 0.02 { interpolatedTriCount += 1 }
            }
        }
        XCTAssertGreaterThan(interpolatedTriCount, 200, "Torso jersey bands must interpolate spine coordinate extra.y per vertex")

        // 4. Alpine High treeline: zero birch and zero broadleaf trees placed above relH 13.5m
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let alpineTerrain = AlpineHighTerrain.generate(for: course)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        for (species, insts) in [("birch", alpineData.birchInstances), ("broadleaf", alpineData.broadleafInstances)] {
            for inst in insts {
                let sample = course.sample(atDistance: Double(inst.params.w))
                let relH = inst.positionAndScale.y - sample.position.y
                XCTAssertLessThanOrEqual(relH, 13.6, "Alpine High \(species) at d=\(inst.params.w) placed above sheltered meadow treeline (relH=\(relH))")
            }
        }

        // 5. Metal offscreen target allocation, odd-dimension resize, NaN/Inf check, rider alpha survival & water mask separation
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        // Pick the first glacial tarn approach in Alpine High so both foreground cyclist AND glacial tarn water are visible
        let tarnDist: Double = alpineTerrain.tarns.first.map { max(20.0, Double($0.courseDist) - 36.0) } ?? (course.totalDistance * 0.42)
        let tarnSample = course.sample(atDistance: tarnDist)
        let snap = RideRenderSnapshot(
            elapsed: tarnSample.time, distance: tarnSample.distance, physicalElevation: tarnSample.physicalElevation,
            grade: tarnSample.grade, speedMS: tarnSample.speed, targetWatts: 190, actualWatts: 190, ftp: 250,
            cadenceRPM: 86, zone: .tempo, style: .alpineHigh, isPaused: false, visualTime: 18.0,
            wildlifeDensities: .uniform(0.0)
        )

        let img1 = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180))
        XCTAssertNotNil(img1.tiffRepresentation)
        let dims1 = try XCTUnwrap(renderer.currentRenderTargetDimensions)
        XCTAssertEqual(dims1.width, 320)
        XCTAssertEqual(dims1.height, 180)
        XCTAssertEqual(dims1.aoWidth, 160, "GTAO target width must be half resolution")
        XCTAssertEqual(dims1.aoHeight, 90, "GTAO target height must be half resolution")
        XCTAssertEqual(dims1.waterWidth, 320)
        XCTAssertEqual(dims1.waterHeight, 180)

        let masks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(masks.nanOrInfCount, 0, "HDR composite must contain zero NaN/Inf pixels")
        XCTAssertGreaterThan(masks.riderCorePixels, 100, "Rider core pixels (alpha ~ 0) must survive screen-space composite")
        XCTAssertGreaterThan(masks.riderEdgePixels, 10, "Fractional MSAA rider silhouette alpha must survive composite for TAA")
        XCTAssertGreaterThan(masks.waterPixels, 50, "Dedicated water mask should tag visible glacial tarn pixels")
        XCTAssertEqual(masks.riderWaterOverlapPixels, 0, "Dedicated water mask must never overlap rider core pixels")

        // Verify odd-dimension resize reallocates half-res GTAO and full-res water mask cleanly
        let img2 = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 333, height: 191))
        XCTAssertNotNil(img2.tiffRepresentation)
        let dims2 = try XCTUnwrap(renderer.currentRenderTargetDimensions)
        XCTAssertEqual(dims2.width, 333)
        XCTAssertEqual(dims2.height, 191)
        XCTAssertEqual(dims2.aoWidth, 166)
        XCTAssertEqual(dims2.aoHeight, 95)
        XCTAssertEqual(dims2.waterWidth, 333)
        XCTAssertEqual(dims2.waterHeight, 191)
        let masks2 = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(masks2.nanOrInfCount, 0, "Odd-dimension HDR composite must contain zero NaN/Inf pixels")

        // Verify composite -> TAA history path across consecutive frames with enableTAA: true
        let taaImg1 = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: true))
        var snapNext = snap
        snapNext.elapsed += 0.05
        snapNext.distance += 0.5
        snapNext.visualTime += 0.05
        let taaImg2 = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapNext, width: 320, height: 180, enableTAA: true))
        XCTAssertNotNil(taaImg1.tiffRepresentation)
        XCTAssertNotNil(taaImg2.tiffRepresentation)
        let taaMasks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(taaMasks.nanOrInfCount, 0, "Multi-frame TAA composite must contain zero NaN/Inf pixels")
    }

    @MainActor
    func testRenderPerformanceSettingsAndThrottling() throws {
        // 1. Preset defaults, clamping, scaling math & relative pixel load
        XCTAssertEqual(RenderPerformanceSettings.high.quality, .high)
        XCTAssertEqual(RenderPerformanceSettings.high.renderScale, 1.0, accuracy: 1e-6)
        XCTAssertEqual(RenderPerformanceSettings.high.maxFPS, .fps60)
        XCTAssertEqual(RenderPerformanceSettings.high.matchingQuickPreset, .high)

        XCTAssertEqual(RenderPerformanceSettings.balanced.quality, .balanced)
        XCTAssertEqual(RenderPerformanceSettings.balanced.renderScale, 0.70, accuracy: 1e-6)
        XCTAssertEqual(RenderPerformanceSettings.balanced.maxFPS, .fps60)
        XCTAssertEqual(RenderPerformanceSettings.balanced.matchingQuickPreset, .balanced)

        XCTAssertEqual(RenderPerformanceSettings.quiet.quality, .quiet)
        XCTAssertEqual(RenderPerformanceSettings.quiet.renderScale, 0.55, accuracy: 1e-6)
        XCTAssertEqual(RenderPerformanceSettings.quiet.maxFPS, .fps40)
        XCTAssertEqual(RenderPerformanceSettings.quiet.matchingQuickPreset, .quiet)

        let custom = RenderPerformanceSettings(quality: .quiet, renderScale: 0.72, maxFPS: .fps30).clamped()
        XCTAssertEqual(custom.renderScale, 0.70, accuracy: 1e-6, "renderScale should snap to 5% increments")
        XCTAssertNil(custom.matchingQuickPreset)

        let badNaN = RenderPerformanceSettings(quality: .balanced, renderScale: .nan, maxFPS: .fps40).clamped()
        XCTAssertEqual(badNaN.renderScale, 1.0, accuracy: 1e-6)
        let tooLow = RenderPerformanceSettings(quality: .quiet, renderScale: 0.10, maxFPS: .fps30).clamped()
        XCTAssertEqual(tooLow.renderScale, RenderPerformanceSettings.minRenderScale, accuracy: 1e-6)
        let tooHigh = RenderPerformanceSettings(quality: .high, renderScale: 2.5, maxFPS: .fps60).clamped()
        XCTAssertEqual(tooHigh.renderScale, RenderPerformanceSettings.maxRenderScale, accuracy: 1e-6)

        // Exact native dimensions at 100%, even scaled dimensions below 100%
        let native4K = RenderPerformanceSettings.high.scaledDimensions(forDrawableWidth: 3840, height: 2160)
        XCTAssertEqual(native4K.width, 3840)
        XCTAssertEqual(native4K.height, 2160)

        let quiet4K = RenderPerformanceSettings.quiet.scaledDimensions(forDrawableWidth: 3840, height: 2160)
        XCTAssertEqual(quiet4K.width, 2112)
        XCTAssertEqual(quiet4K.height, 1188)
        XCTAssertEqual(quiet4K.width % 2, 0)
        XCTAssertEqual(quiet4K.height % 2, 0)
        XCTAssertLessThan(RenderPerformanceSettings.quiet.relativePixelLoad, 0.35)

        // 2. RideEngine persistence & snapshot propagation
        let defaults = makeIsolatedDefaults()

        let engine1 = makeIsolatedEngine(workout: .arcadeShowcase, userDefaults: defaults)
        XCTAssertEqual(engine1.renderPerformance, .high)
        engine1.renderPerformance = RenderPerformanceSettings(quality: .quiet, renderScale: 0.61, maxFPS: .fps30)
        XCTAssertEqual(engine1.renderPerformance.renderScale, 0.60, accuracy: 1e-6)
        let snapFromEngine = engine1.makeRenderSnapshot(frameDelta: 0.016)
        XCTAssertEqual(snapFromEngine.renderPerformance, engine1.renderPerformance)

        // Reload in a fresh RideEngine instance to verify UserDefaults persistence
        let engine2 = makeIsolatedEngine(workout: .arcadeShowcase, userDefaults: defaults)
        XCTAssertEqual(engine2.renderPerformance, engine1.renderPerformance)

        // 3. MetalRideView.Coordinator syncs preferredFramesPerSecond onto MTKView
        let mtkView = MTKView()
        let coordinator = MetalRideView(engine: engine2).makeCoordinator()
        coordinator.syncPerformanceSettings(on: mtkView, settings: .high, force: true)
        XCTAssertEqual(mtkView.preferredFramesPerSecond, 60)
        coordinator.syncPerformanceSettings(on: mtkView, settings: .quiet)
        XCTAssertEqual(mtkView.preferredFramesPerSecond, 40)
        coordinator.syncPerformanceSettings(on: mtkView, settings: RenderPerformanceSettings(quality: .quiet, renderScale: 0.50, maxFPS: .fps30))
        XCTAssertEqual(mtkView.preferredFramesPerSecond, 30)

        // 4. Metal GPU verification across High, Balanced, and Quiet modes
        guard let device = MTLCreateSystemDefaultDevice() else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let expectedLowSampleCount = device.supportsTextureSampleCount(2) ? 2 : 4
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let sample = course.sample(atTime: 180.0)
        var snap = RideRenderSnapshot(
            elapsed: sample.time, distance: sample.distance, physicalElevation: sample.physicalElevation,
            grade: sample.grade, speedMS: sample.speed, targetWatts: 190, actualWatts: 190, ftp: 250,
            cadenceRPM: 86, zone: .tempo, style: .alpineHigh, isPaused: false, visualTime: 12.0,
            wildlifeDensities: .uniform(0.4)
        )

        // High preset: native 320x180, 4x MSAA, 2048px shadows, GTAO/SSR active
        snap.renderPerformance = .high
        let highImg = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: true))
        XCTAssertEqual(Int(highImg.size.width), 320)
        XCTAssertEqual(Int(highImg.size.height), 180)
        let highDims = try XCTUnwrap(renderer.currentRenderTargetDimensions)
        XCTAssertEqual(highDims.width, 320)
        XCTAssertEqual(highDims.height, 180)
        let highState = try XCTUnwrap(renderer.currentRenderQualityState)
        XCTAssertEqual(highState.sampleCount, 4)
        XCTAssertEqual(highState.shadowMapSize, 2048)
        XCTAssertTrue(highState.usedScreenSpaceLighting)

        // Balanced preset: 70% internal HDR targets (224x126), full 320x180 output, 2x MSAA, 1024px shadows, GTAO/SSR active
        snap.renderPerformance = .balanced
        let balImg = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: true))
        XCTAssertEqual(Int(balImg.size.width), 320)
        XCTAssertEqual(Int(balImg.size.height), 180)
        let balDims = try XCTUnwrap(renderer.currentRenderTargetDimensions)
        XCTAssertEqual(balDims.width, 224)
        XCTAssertEqual(balDims.height, 126)
        let balState = try XCTUnwrap(renderer.currentRenderQualityState)
        XCTAssertEqual(balState.sampleCount, expectedLowSampleCount)
        XCTAssertEqual(balState.shadowMapSize, 1024)
        XCTAssertTrue(balState.usedScreenSpaceLighting)
        let balMasks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(balMasks.nanOrInfCount, 0)

        // Switch Balanced -> Quiet at the EXACT same renderScale (0.70): verify GTAO/SSR turns off AND TAA resets cleanly!
        let resetsBeforeLightingToggle = renderer.taaResetCount
        snap.renderPerformance = RenderPerformanceSettings(quality: .quiet, renderScale: 0.70, maxFPS: .fps40)
        let quietSameScaleImg = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: true))
        XCTAssertEqual(Int(quietSameScaleImg.size.width), 320)
        XCTAssertEqual(Int(quietSameScaleImg.size.height), 180)
        let quietSameState = try XCTUnwrap(renderer.currentRenderQualityState)
        XCTAssertFalse(quietSameState.usedScreenSpaceLighting)
        XCTAssertGreaterThan(renderer.taaResetCount, resetsBeforeLightingToggle, "Toggling screen-space lighting must reset TAA history")

        // Quiet preset (55% scale -> 176x98 internal HDR, 320x180 upscaled output)
        snap.renderPerformance = .quiet
        let quietImg = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: true))
        XCTAssertEqual(Int(quietImg.size.width), 320)
        XCTAssertEqual(Int(quietImg.size.height), 180)
        let quietDims = try XCTUnwrap(renderer.currentRenderTargetDimensions)
        XCTAssertEqual(quietDims.width, 176)
        XCTAssertEqual(quietDims.height, 98)
        let quietState = try XCTUnwrap(renderer.currentRenderQualityState)
        XCTAssertEqual(quietState.sampleCount, expectedLowSampleCount)
        XCTAssertEqual(quietState.shadowMapSize, 1024)
        XCTAssertFalse(quietState.usedScreenSpaceLighting)
        let quietMasks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(quietMasks.nanOrInfCount, 0, "Quiet HDR resolve must contain zero NaN/Inf pixels")
        XCTAssertGreaterThan(quietMasks.riderCorePixels, 40, "Rider alpha coverage must remain intact when GTAO/SSR is skipped")
    }

    @MainActor
    func testWaterCentricWildlifeSpeciesPlacement() throws {
        let waterSpecies: [WildlifeSpecies] = [.heron, .ibis, .goose, .otter, .beaver, .muskrat]

        // 1. Category, PBR AssetSlot mapping, and backward-compatible density persistence
        XCTAssertEqual(WildlifeCategory.water.species, waterSpecies)
        for sp in waterSpecies {
            XCTAssertEqual(sp.category, .water)
            XCTAssertTrue(sp.isWaterWildlife)
            XCTAssertNotNil(AssetSlot(wildlifeSpecies: sp), "Water species \(sp) must map to a PBR AssetSlot")
        }
        XCTAssertTrue(WildlifeSpecies.heron.isWader && WildlifeSpecies.ibis.isWader)
        XCTAssertTrue(WildlifeSpecies.goose.isSwimmer && WildlifeSpecies.otter.isSwimmer && WildlifeSpecies.beaver.isSwimmer && WildlifeSpecies.muskrat.isSwimmer)

        // Legacy saved settings JSON lacking the 6 new species must still default them cleanly to defaultDensity
        let legacyJSON = #"{"values":{"stag":0.8,"eagle":0.4}}"#.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(WildlifeDensitySettings.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy[.stag], 0.8, accuracy: 1e-6)
        for sp in waterSpecies {
            XCTAssertEqual(decodedLegacy[sp], sp.defaultDensity, accuracy: 1e-6)
        }
        var toggled = WildlifeDensitySettings.default
        toggled.setCategory(.water, to: 0.0)
        XCTAssertFalse(toggled.isCategoryEnabled(.water))
        XCTAssertTrue(toggled.isCategoryEnabled(.mammals))
        XCTAssertTrue(toggled.isCategoryEnabled(.birds))

        // 2. Sculpted archetype meshes: valid finite geometry, proper animMode (8/9), and distinct wet-fur/feather/scale finishes
        let archetypes = WildlifeSystem.buildArchetypes()
        for sp in waterSpecies {
            let verts = try XCTUnwrap(archetypes.meshes[sp], "Missing archetype mesh for \(sp)")
            XCTAssertGreaterThan(verts.count, 350, "\(sp) should have rich sculpted 3D geometry")
            XCTAssertEqual(verts.count % 3, 0)
            let expectedMode: Float = sp.isWader ? 8.0 : 9.0
            var hasHeadChan = false
            var hasTailChan = false
            var hasWetFur = false
            var hasFeather = false
            for v in verts {
                XCTAssertTrue(v.position.x.isFinite && v.position.y.isFinite && v.position.z.isFinite)
                XCTAssertTrue(v.normal.x.isFinite && v.normal.y.isFinite && v.normal.z.isFinite)
                XCTAssertEqual(v.extra.x, RideMaterialID.wildlife.rawValue, accuracy: 0.01)
                XCTAssertEqual(v.extra.w, expectedMode, accuracy: 0.01, "\(sp) must use animMode \(expectedMode)")
                if v.uv.x > 1.5 && v.uv.x < 2.5 { hasHeadChan = true }
                if v.uv.x < -1.5 && v.uv.x > -2.5 { hasTailChan = true }
                if v.extra.y > 0.12 && v.extra.y <= 0.20 { hasWetFur = true }
                if v.extra.y > 0.55 && v.extra.y <= 0.85 { hasFeather = true }
            }
            XCTAssertTrue(hasHeadChan, "\(sp) must rig neck/head on channel +2")
            XCTAssertTrue(hasTailChan, "\(sp) must rig tail on channel -2")
            if sp == .otter || sp == .beaver || sp == .muskrat {
                XCTAssertTrue(hasWetFur, "\(sp) must use wet semi-aquatic fur finish")
            } else {
                XCTAssertTrue(hasFeather, "\(sp) must use avian feather finish")
            }
        }

        // 2b. Standalone verification of IndexedTerrainMesh.sampleSurface barycentric height & slope on a known plane y = 2.0 + 0.25*x - 0.15*z
        let planeVerts: [RideVertex] = [
            RideVertex(position: SIMD3<Float>(0, 2.00, 0), normal: SIMD3<Float>(0, 1, 0), color: .one, uv: .zero, extra: .zero),
            RideVertex(position: SIMD3<Float>(4, 3.00, 0), normal: SIMD3<Float>(0, 1, 0), color: .one, uv: .zero, extra: .zero),
            RideVertex(position: SIMD3<Float>(4, 2.40, 4), normal: SIMD3<Float>(0, 1, 0), color: .one, uv: .zero, extra: .zero),
            RideVertex(position: SIMD3<Float>(0, 1.40, 4), normal: SIMD3<Float>(0, 1, 0), color: .one, uv: .zero, extra: .zero)
        ]
        let planeMesh = IndexedTerrainMesh(
            vertices: planeVerts,
            indices: [0, 1, 2, 0, 2, 3],
            ringDistances: [0.0, 4.0],
            indicesPerRingStrip: 6,
            bandCount: 1
        )
        let planeHit = try XCTUnwrap(planeMesh.sampleSurface(at: SIMD2<Float>(1.5, 2.5), nearCourseDist: 2.0))
        XCTAssertEqual(planeHit.y, 2.0 + 0.25 * 1.5 - 0.15 * 2.5, accuracy: 1e-4)
        XCTAssertEqual(planeHit.slope, hypot(0.25, 0.15), accuracy: 1e-4)
        XCTAssertNil(planeMesh.sampleSurface(at: SIMD2<Float>(9.0, 9.0), nearCourseDist: 2.0))

        // 3. Water-feature placement in BOTH Alpine High (tarns + meltwater streams) AND Forest Valley (main river + wet creeks)
        let course = CourseGenerator.generate(from: Workout.sweetSpotClimb)
        let alpineData = AlpineHighMeshBuilder.buildCourseData(course: course)
        let forestData = NatureMeshBuilder.buildCourseData(course: course)

        func minDistanceToChannels(_ p2: SIMD2<Float>, channels: [WildlifeWaterChannel]) -> (dist: Float, halfWidth: Float) {
            var bestRatio = Float.greatestFiniteMagnitude
            var bestDist = Float.greatestFiniteMagnitude
            var bestHW: Float = 0.0
            for ch in channels {
                for k in 0..<(ch.nodes.count - 1) {
                    let a = ch.nodes[k]
                    let b = ch.nodes[k + 1]
                    let ab = b.position - a.position
                    let lenSq = simd_length_squared(ab)
                    let t = lenSq > 1e-6 ? max(0.0, min(1.0, simd_dot(p2 - a.position, ab) / lenSq)) : 0.0
                    let closest = a.position + ab * t
                    let d = simd_length(p2 - closest)
                    let hw = a.halfWidth + (b.halfWidth - a.halfWidth) * t
                    let ratio = d / max(0.05, hw)
                    if ratio < bestRatio {
                        bestRatio = ratio
                        bestDist = d
                        bestHW = hw
                    }
                }
            }
            return (bestDist, bestHW)
        }

        func isInsideAnyTarn(_ p2: SIMD2<Float>, tarns: [AlpineTarn]) -> Bool {
            for tarn in tarns {
                let rel = p2 - tarn.center
                let u = simd_dot(rel, tarn.forward) / max(1.0, tarn.radiusAlong)
                let v = simd_dot(rel, tarn.right) / max(1.0, tarn.radiusAcross)
                let ang = atan2(v, u)
                let shoreScale = AlpineHighTerrain.tarnShoreScale(tarn: tarn, angle: ang)
                if hypot(u, v) <= 0.96 * shoreScale { return true }
            }
            return false
        }

        for (label, data) in [("Alpine High", alpineData), ("Forest Valley", forestData)] {
            let query = try XCTUnwrap(data.wildlife.terrainQuery)
            _ = try XCTUnwrap(query.evaluateWorldPoint, "\(label) must provide exact world-XZ terrain evaluation")
            let boulders = query.obstacleFootprints

            for sp in waterSpecies {
                let list = data.wildlife.instances[sp] ?? []
                XCTAssertGreaterThan(list.count, 3, "\(label) should populate multiple \(sp) encounters near water")
                var prevD: Float = -Float.greatestFiniteMagnitude
                for inst in list {
                    let d = inst.motionParams.w
                    XCTAssertGreaterThanOrEqual(d, prevD, "\(label) \(sp) must be sorted by courseDistance")
                    prevD = d
                    XCTAssertGreaterThanOrEqual(inst.motionParams.y, 0.0)
                    XCTAssertGreaterThan(inst.behaviorParams.x, 0.0)
                    XCTAssertLessThanOrEqual(inst.behaviorParams.x, 1.0)
                    XCTAssertGreaterThanOrEqual(inst.behaviorParams.w, 0.0, "Water slope must be non-negative")
                    XCTAssertLessThanOrEqual(inst.behaviorParams.w, 0.12, "Water slope must stay calm/bounded")

                    // Verify strict road clearance
                    let s = course.sample(atDistance: Double(d))
                    let p2 = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
                    let distToRoad = simd_distance(p2, SIMD2<Float>(s.position.x, s.position.z))
                    XCTAssertGreaterThanOrEqual(distToRoad, 7.2, "\(label) \(sp) must remain clear of asphalt")

                    // Verify waders & bank-resting animals stand solidly on ACTUAL rendered terrain mesh triangles!
                    let isGrounded = sp.isWader || (sp.isSwimmer && inst.poseParams.y < 0.5)
                    if isGrounded {
                        let meshHit = try XCTUnwrap(
                            data.terrainMesh.sampleSurface(at: p2, nearCourseDist: d),
                            "\(label) grounded \(sp) must sit on a rendered terrain mesh triangle"
                        )
                        XCTAssertLessThanOrEqual(abs(inst.positionAndScale.y - (meshHit.y - 0.01)), 0.025,
                            "\(label) grounded \(sp) must seat flush on actual rendered terrain triangle (zero float/clip!)")
                        if sp.isSwimmer && inst.poseParams.y < 0.5 {
                            // Bank-resting mammals & shore geese must sit on gentle flat terraces so paws never float or clip
                            XCTAssertLessThanOrEqual(meshHit.slope, 0.19, "\(label) bank-resting \(sp) must sit on gentle slope")
                            let yaw = inst.motionParams.x
                            let fwd = SIMD2<Float>(sin(yaw), -cos(yaw))
                            let fpHalfLen: Float = (sp == .otter) ? 0.24 : ((sp == .beaver) ? 0.20 : 0.12)
                            for sign: Float in [-1.0, 1.0] {
                                let pawPt = p2 + fwd * (sign * fpHalfLen)
                                if let pawHit = data.terrainMesh.sampleSurface(at: pawPt, nearCourseDist: d) {
                                    XCTAssertLessThanOrEqual(abs(pawHit.y - meshHit.y), 0.06,
                                        "\(label) bank-resting \(sp) paws must stay flush with terrain")
                                }
                            }
                        }
                        // Verify boulder clearance
                        for obs in boulders where abs(obs.w - d) <= 22.0 {
                            let distObs = hypot(p2.x - obs.x, p2.y - obs.y)
                            XCTAssertGreaterThanOrEqual(distObs, obs.z + 0.25, "\(label) grounded \(sp) must not clip a boulder")
                        }
                    }

                    // Verify swimming ellipses stay inside water (tarn or channel halfWidth), above rendered terrain bed, and clear of boulders
                    if sp.isSwimmer && inst.poseParams.y > 0.5 && inst.motionParams.y > 0.15 {
                        let a = inst.motionParams.y
                        let b = inst.poseParams.w > 0.1 ? inst.poseParams.w : (a * 0.42)
                        let yaw = inst.motionParams.x
                        let fwd2 = SIMD2<Float>(sin(yaw), -cos(yaw))
                        let right2 = SIMD2<Float>(cos(yaw), sin(yaw))
                        let submerge: Float = (sp == .goose) ? 0.22 : ((sp == .otter) ? 0.20 : ((sp == .beaver) ? 0.19 : 0.115))
                        let centerWaterY = inst.positionAndScale.y + submerge * inst.positionAndScale.w
                        for k in 0..<8 {
                            let th = Float(k) * (.pi * 0.25)
                            let pt = p2 + fwd2 * (cos(th) * a) + right2 * (sin(th) * b)
                            let inTarn = isInsideAnyTarn(pt, tarns: query.tarns)
                            if !inTarn {
                                let chD = minDistanceToChannels(pt, channels: query.waterChannels)
                                XCTAssertLessThanOrEqual(chD.dist, chD.halfWidth * 0.88,
                                    "\(label) swimming \(sp) ellipse must stay strictly inside water channel")
                            }
                            let ptWaterY = centerWaterY - (cos(th) * a) * inst.behaviorParams.w
                            if let bedHit = data.terrainMesh.sampleSurface(at: pt, nearCourseDist: d) {
                                XCTAssertLessThan(bedHit.y, ptWaterY - 0.10,
                                    "\(label) swimming \(sp) must never pass beneath rendered terrain mesh")
                            }
                            for obs in boulders where abs(obs.w - d) <= 24.0 {
                                let distObs = hypot(pt.x - obs.x, pt.y - obs.y)
                                XCTAssertGreaterThanOrEqual(distObs, obs.z + 0.30,
                                    "\(label) swimming \(sp) loop must stay clear of boulders")
                            }
                        }
                    }
                }
            }

            // Verify BOTH active swimmers AND bank-resting instances exist for all 4 semi-aquatic/waterfowl species!
            for sp in [WildlifeSpecies.goose, .otter, .beaver, .muskrat] {
                let all = data.wildlife.instances[sp] ?? []
                let inWater = all.filter { $0.poseParams.y > 0.5 }
                let onBank = all.filter { $0.poseParams.y < 0.5 }
                XCTAssertGreaterThan(inWater.count, 0, "\(label) should include swimming \(sp)")
                XCTAssertGreaterThan(onBank.count, 0, "\(label) should include bank-resting \(sp)")
            }

            // Verify swimming gaggle/pair members sharing a loop center never interpenetrate across time
            for (sp, minRequiredChord) in [(WildlifeSpecies.goose, Float(1.10)), (WildlifeSpecies.otter, Float(1.35))] {
                let swimmers = (data.wildlife.instances[sp] ?? []).filter { $0.poseParams.y > 0.5 && $0.motionParams.y > 0.15 }
                for i in 0..<swimmers.count {
                    for j in (i + 1)..<swimmers.count {
                        let a = swimmers[i]
                        let b = swimmers[j]
                        let cDist = hypot(a.positionAndScale.x - b.positionAndScale.x, a.positionAndScale.z - b.positionAndScale.z)
                        if cDist < 0.05 {
                            XCTAssertEqual(a.motionParams.y, b.motionParams.y, accuracy: 1e-4, "\(label) \(sp) group must share loop major radius")
                            XCTAssertEqual(a.poseParams.w, b.poseParams.w, accuracy: 1e-4, "\(label) \(sp) group must share loop minor radius")
                            XCTAssertEqual(a.behaviorParams.z, b.behaviorParams.z, accuracy: 1e-4, "\(label) \(sp) group must share angular speed")
                            let dPhi = abs(atan2(sin(a.motionParams.z - b.motionParams.z), cos(a.motionParams.z - b.motionParams.z)))
                            let minChord = 2.0 * min(a.motionParams.y, a.poseParams.w) * sin(dPhi * 0.5)
                            XCTAssertGreaterThanOrEqual(minChord, minRequiredChord, "\(label) \(sp) swimming group members must never interpenetrate")
                        }
                    }
                }
            }

            // Verify cross-species swimmers on the same tarn never collide when replaying shader motion over 120s
            if !query.tarns.isEmpty {
                let allSwimmers: [(sp: WildlifeSpecies, inst: WildlifeInstance)] = [WildlifeSpecies.goose, .otter, .beaver, .muskrat].flatMap { sp in
                    (data.wildlife.instances[sp] ?? []).filter { $0.poseParams.y > 0.5 && $0.motionParams.y > 0.15 }.map { (sp, $0) }
                }
                func evalSwimPos(_ inst: WildlifeInstance, at t: Float) -> SIMD2<Float> {
                    let sKind = Int(inst.poseParams.x.rounded())
                    let spd = max(0.45, inst.behaviorParams.z)
                    let a = inst.motionParams.y
                    let b = max(0.35, inst.poseParams.w > 0.10 ? inst.poseParams.w : (a * 0.42))
                    let baseSpd: Float = (sKind == 1) ? 1.30 : ((sKind == 0) ? 0.50 : ((sKind == 2) ? 0.60 : 0.56))
                    let perim = max(2.0, Float.pi * (a + b))
                    let ang = (t * (baseSpd * spd * Float.pi * 2.0 / perim) + inst.motionParams.z).truncatingRemainder(dividingBy: Float.pi * 2.0)
                    let yaw = inst.motionParams.x
                    let fwd = SIMD2<Float>(sin(yaw), -cos(yaw))
                    let right = SIMD2<Float>(cos(yaw), sin(yaw))
                    return SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z) + fwd * (cos(ang) * a) + right * (sin(ang) * b)
                }
                for i in 0..<allSwimmers.count {
                    for j in (i + 1)..<allSwimmers.count {
                        let a = allSwimmers[i].inst
                        let b = allSwimmers[j].inst
                        guard abs(a.motionParams.w - b.motionParams.w) < 60.0 else { continue }
                        let cDist = hypot(a.positionAndScale.x - b.positionAndScale.x, a.positionAndScale.z - b.positionAndScale.z)
                        if cDist < 0.05 { continue } // already checked by shared-center group test
                        var minDist = Float.greatestFiniteMagnitude
                        for step in 0...240 {
                            let t = Float(step) * 0.5
                            let d = simd_distance(evalSwimPos(a, at: t), evalSwimPos(b, at: t))
                            if d < minDist { minDist = d }
                        }
                        XCTAssertGreaterThanOrEqual(minDist, 0.85,
                            "\(label) independent swimmers \(allSwimmers[i].sp) and \(allSwimmers[j].sp) must not collide on tarn")
                    }
                }
            }
        }

        // 4. Deterministic unequal-segment slope-break test: 8m upstream (slope 0.005) -> 16m downstream (slope 0.045)
        //    Both slopes are eligible for swimmers; exact upstream deviation from length-weighted localSlope (0.03167) is 0.02667,
        //    so excursion `a` MUST be capped so `max(|slopeIn - localSlope|, |slopeOut - localSlope|) * a <= 0.06`.
        var kinkNodes: [WildlifeWaterNode] = []
        var curS: Float = 60.0
        var curY: Float = Float(course.sample(atDistance: 60.0).position.y) - 2.0
        for segIdx in 0..<30 {
            let isShortFlat = (segIdx % 2 == 0)
            let segLen: Float = isShortFlat ? 8.0 : 16.0
            let segSlope: Float = isShortFlat ? 0.005 : 0.045
            let s = course.sample(atDistance: Double(curS))
            let p2 = SIMD2<Float>(s.position.x, s.position.z) + SIMD2<Float>(s.right.x, s.right.z) * 26.0
            kinkNodes.append(WildlifeWaterNode(
                position: p2, waterY: curY, bedY: curY - 1.3, halfWidth: 6.5, slope: segSlope, courseDistance: curS
            ))
            curS += segLen
            curY -= segLen * segSlope
        }
        let kinkQuery = WildlifeTerrainQuery(
            evaluate: { s, side, lat in (s.position + s.right * (side * lat) + SIMD3<Float>(0, -2.0, 0), -2.0, false, 0.05, 0.0) },
            evaluateWorldPoint: { s, p2 in (SIMD3<Float>(p2.x, s.position.y - 2.0, p2.y), -2.0, false, 0.05, 0.0) },
            bridgeCrossings: [],
            tarns: [],
            hasRoadsidePosts: false,
            waterChannels: [WildlifeWaterChannel(nodes: kinkNodes, isMainRiver: true)]
        )
        let kinkData = WildlifeSystem.populate(course: course, query: kinkQuery)
        let kinkSwimmers = [WildlifeSpecies.goose, .otter, .beaver, .muskrat].flatMap { kinkData.instances[$0] ?? [] }.filter { $0.poseParams.y > 0.5 }
        XCTAssertFalse(kinkSwimmers.isEmpty, "Unequal-segment slope-break fixture must actually place swimmers so the regression check is non-vacuous")
        for sw in kinkSwimmers {
            // Length-weighted localSlope across (8m @ 0.005) and (16m @ 0.045) is (0.04 + 0.72)/24 = 0.031667; max dev = 0.026667
            let localSlope = sw.behaviorParams.w
            let maxDev = max(abs(0.005 - localSlope), abs(0.045 - localSlope))
            XCTAssertLessThanOrEqual(maxDev * sw.motionParams.y, 0.062, "Unequal-segment slope-break vertical error must stay <= 6 cm")
        }
    }

    // Headless Metal render verification: BOTH zero NaN/Inf AND visible rendered pixels when water wildlife is toggled ON vs OFF!

    @MainActor
    func testWaterCentricWildlifeRendersInAlpineTarn() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal GPU unavailable in this test environment") }
        let course = CourseGenerator.generate(from: Workout.sweetSpotClimb)
        let renderer = try XCTUnwrap(MetalRideRenderer(engine: nil))
        let alpineTerrain = AlpineHighTerrain.generate(for: course)
        let tarn = try XCTUnwrap(alpineTerrain.tarns.first)
        let tarnTime = course.samples.first(where: { $0.distance >= max(20.0, Double(tarn.courseDist) - 22.0) })?.time ?? 24.0

        var waterOnly = WildlifeDensitySettings.uniform(0.0)
        waterOnly.setCategory(.water, to: 1.0)
        let allOff = WildlifeDensitySettings.uniform(0.0)

        // Glance slightly toward the tarn's side so shore waders & swimming geese fill the frame!
        let tarnLookYaw: Float = tarn.side > 0 ? 0.55 : -0.55
        let onBytes = try renderWaterWildlifeRGBA(renderer: renderer, course: course, style: .alpineHigh, elapsed: tarnTime, lookYaw: tarnLookYaw, densities: waterOnly)
        let offBytes = try renderWaterWildlifeRGBA(renderer: renderer, course: course, style: .alpineHigh, elapsed: tarnTime, lookYaw: tarnLookYaw, densities: allOff)
        var changedPixels = 0
        for p in stride(from: 0, to: onBytes.count, by: 4) {
            let diff = abs(Int(onBytes[p]) - Int(offBytes[p]))
                + abs(Int(onBytes[p + 1]) - Int(offBytes[p + 1]))
                + abs(Int(onBytes[p + 2]) - Int(offBytes[p + 2]))
            if diff > 12 { changedPixels += 1 }
        }
        XCTAssertGreaterThan(changedPixels, 15, "Enabling water wildlife must visibly render water species in the tarn view")
    }

    @MainActor
    func testWaterCentricWildlifeRendersInForestRiver() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("Metal GPU unavailable in this test environment") }
        let course = CourseGenerator.generate(from: Workout.sweetSpotClimb)
        let forestData = NatureMeshBuilder.buildCourseData(course: course)
        let renderer = try XCTUnwrap(MetalRideRenderer(engine: nil))
        var waterOnly = WildlifeDensitySettings.uniform(0.0)
        waterOnly.setCategory(.water, to: 1.0)
        let allOff = WildlifeDensitySettings.uniform(0.0)

        // Verify Forest Valley river view renders cleanly with zero NaN/Inf and visible river wildlife!
        let fTarget = (forestData.wildlife.instances[.goose] ?? forestData.wildlife.instances[.heron] ?? []).first
        let fDist = Double(fTarget?.motionParams.w ?? 200.0)
        let fTime = course.samples.first(where: { $0.distance >= max(20.0, fDist - 20.0) })?.time ?? 65.0
        let fSample = course.sample(atTime: fTime)
        let fLookYaw: Float = {
            guard let target = fTarget else { return -0.55 }
            let rel = SIMD3<Float>(target.positionAndScale.x, target.positionAndScale.y, target.positionAndScale.z) - fSample.position
            return simd_dot(rel, fSample.right) >= 0 ? 0.55 : -0.55
        }()
        let fOn = try renderWaterWildlifeRGBA(renderer: renderer, course: course, style: .forestValley, elapsed: fTime, lookYaw: fLookYaw, densities: waterOnly)
        let fOff = try renderWaterWildlifeRGBA(renderer: renderer, course: course, style: .forestValley, elapsed: fTime, lookYaw: fLookYaw, densities: allOff)
        var fChanged = 0
        for p in stride(from: 0, to: fOn.count, by: 4) {
            let diff = abs(Int(fOn[p]) - Int(fOff[p]))
                + abs(Int(fOn[p + 1]) - Int(fOff[p + 1]))
                + abs(Int(fOn[p + 2]) - Int(fOff[p + 2]))
            if diff > 12 { fChanged += 1 }
        }
        XCTAssertGreaterThan(fChanged, 10, "Enabling water wildlife must visibly render river species in Forest Valley")
    }

    @MainActor
    private func renderWaterWildlifeRGBA(
        renderer: MetalRideRenderer, course: Course, style: VisualStyle, elapsed: TimeInterval, lookYaw: Float, densities: WildlifeDensitySettings
    ) throws -> [UInt8] {
        let s = course.sample(atTime: elapsed)
        let snap = RideRenderSnapshot(
            elapsed: elapsed,
            distance: s.distance,
            physicalElevation: Double(s.position.y),
            grade: s.grade,
            speedMS: 8.5,
            targetWatts: 220,
            actualWatts: 220,
            ftp: 260,
            cadenceRPM: 88,
            zone: .tempo,
            style: style,
            isPaused: false,
            visualTime: 18.0,
            wildlifeDensities: densities,
            lookYaw: lookYaw
        )
        let img = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: 320, height: 180, enableTAA: false))
        let masks = try XCTUnwrap(renderer.inspectLastCompositeMasks())
        XCTAssertEqual(masks.nanOrInfCount, 0, "\(style) water-wildlife render must produce zero NaN/Inf pixels")
        let cg = try XCTUnwrap(img.cgImage(forProposedRect: nil, context: nil, hints: nil))
        var bytes = [UInt8](repeating: 0, count: 320 * 180 * 4)
        let ctx = try XCTUnwrap(CGContext(
            data: &bytes, width: 320, height: 180, bitsPerComponent: 8, bytesPerRow: 320 * 4,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: 320, height: 180))
        return bytes
    }

    @MainActor
    func testAlpineHighRoadHasNoCenterSeam() throws {
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let sample = course.sample(atTime: 335.0)
        let snap = RideRenderSnapshot(
            elapsed: 335.0,
            distance: sample.distance,
            physicalElevation: sample.physicalElevation,
            grade: sample.grade,
            speedMS: sample.speed,
            targetWatts: 109,
            actualWatts: 111,
            ftp: 260,
            cadenceRPM: 84,
            zone: sample.zone,
            style: .alpineHigh,
            isPaused: false,
            visualTime: 12.4,
            wildlifeDensities: .uniform(0.0)
        )

        let width = 720
        let height = 430
        let img = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: width, height: height))
        let tiff = try XCTUnwrap(img.tiffRepresentation)
        let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))

        // Sample both the road strip ahead of the cyclist's helmet (y in 51%..59%) and the close
        // foreground strip below the rear wheel (y in 90%..98%). Previously, the longitudinal paver
        // cold-joint seam created a clear dark notch along dx = -1..0 relative to flanking crown asphalt.
        let cx = rep.pixelsWide / 2
        func meanColumnLuma(dx: Int, yStart: Int, yEnd: Int) throws -> Double {
            var sum = 0.0
            var count = 0.0
            for y in yStart..<yEnd {
                let c = try XCTUnwrap(rep.colorAt(x: cx + dx, y: y)?.usingColorSpace(.sRGB))
                sum += 255.0 * (0.2126 * Double(c.redComponent) + 0.7152 * Double(c.greenComponent) + 0.0722 * Double(c.blueComponent))
                count += 1.0
            }
            return sum / max(1.0, count)
        }

        let aheadStart = Int(Double(rep.pixelsHigh) * 0.51)
        let aheadEnd = Int(Double(rep.pixelsHigh) * 0.59)
        let aheadCenterMin = try min(
            meanColumnLuma(dx: -1, yStart: aheadStart, yEnd: aheadEnd),
            min(
                meanColumnLuma(dx: 0, yStart: aheadStart, yEnd: aheadEnd),
                meanColumnLuma(dx: 1, yStart: aheadStart, yEnd: aheadEnd)
            )
        )
        let aheadFlankMean = try 0.5 * (
            meanColumnLuma(dx: -3, yStart: aheadStart, yEnd: aheadEnd)
                + meanColumnLuma(dx: 3, yStart: aheadStart, yEnd: aheadEnd)
        )
        XCTAssertGreaterThan(
            aheadCenterMin,
            aheadFlankMean - 2.0,
            "Alpine High road centerline ahead of rider (min=\(aheadCenterMin)) should not have a dark center seam relative to flanking crown asphalt (flank=\(aheadFlankMean))"
        )

        let fgStart = Int(Double(rep.pixelsHigh) * 0.90)
        let fgEnd = Int(Double(rep.pixelsHigh) * 0.98)
        let fgCenterMin = try min(
            meanColumnLuma(dx: -1, yStart: fgStart, yEnd: fgEnd),
            min(
                meanColumnLuma(dx: 0, yStart: fgStart, yEnd: fgEnd),
                meanColumnLuma(dx: 1, yStart: fgStart, yEnd: fgEnd)
            )
        )
        let fgFlankMean = try 0.5 * (
            meanColumnLuma(dx: -4, yStart: fgStart, yEnd: fgEnd)
                + meanColumnLuma(dx: 4, yStart: fgStart, yEnd: fgEnd)
        )
        XCTAssertGreaterThan(
            fgCenterMin,
            fgFlankMean - 8.0,
            "Alpine High foreground road centerline below rider (min=\(fgCenterMin)) should not have a dark center seam relative to flanking crown asphalt (flank=\(fgFlankMean))"
        )
    }

    func testForestValleyTributaryConfluencesBreachRiverbank() {
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let hydrology = HydrologyTerrain.generate(for: course)
        let data = NatureMeshBuilder.buildCourseData(course: course)
        let terrainMesh = data.terrainMesh
        let channels = hydrology.extractWildlifeWaterChannels()
        let mainRivers = channels.filter { $0.isMainRiver }
        let tributaries = channels.filter { !$0.isMainRiver }
        XCTAssertGreaterThan(mainRivers.count, 0)
        XCTAssertGreaterThan(tributaries.count, 0)

        var leftTribCount = 0
        var blockedCount = 0
        var worstBlockSummary = ""
        var worstExcess: Float = -Float.greatestFiniteMagnitude
        var mouthOverDigSum: Float = 0
        var mouthOverDigCount = 0
        var leftMouthSegments: [(p0: SIMD2<Float>, p1: SIMD2<Float>, hw: Float, courseD: Float)] = []

        for (tIdx, trib) in tributaries.enumerated() {
            guard trib.nodes.count >= 2, let mouth = trib.nodes.last else { continue }
            // Identify left-valley tributaries whose mouth joins a main river reach
            let sMouth = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), mouth.courseDistance))))
            let mouthRel = mouth.position - SIMD2<Float>(sMouth.position.x, sMouth.position.z)
            let mouthLatSigned = simd_dot(mouthRel, SIMD2<Float>(sMouth.right.x, sMouth.right.z))
            if mouthLatSigned >= 0 { continue } // right-side hillside draw (no main river)

            leftTribCount += 1

            // Walk the final 18m of the tributary into its confluence mouth, sampling every 0.5m
            var maxTerrainAboveWater: Float = -Float.greatestFiniteMagnitude
            var worstPointInfo = ""
            var distFromMouth: Float = 0.0
            for segIdx in stride(from: trib.nodes.count - 1, through: 1, by: -1) {
                let b = trib.nodes[segIdx]       // lower (closer to mouth)
                let a = trib.nodes[segIdx - 1]   // higher (upstream)
                let segLen = simd_length(a.position - b.position)
                if distFromMouth > 20.0 { break }
                leftMouthSegments.append((p0: a.position, p1: b.position, hw: min(a.halfWidth, b.halfWidth), courseD: 0.5 * (a.courseDistance + b.courseDistance)))
                let steps = max(2, Int(ceil(segLen / 0.5)))
                for st in 0...steps {
                    let f = Float(st) / Float(steps)
                    let p = b.position + (a.position - b.position) * f
                    let waterY = b.waterY + (a.waterY - b.waterY) * f
                    let bedY = b.bedY + (a.bedY - b.bedY) * f
                    let cD = b.courseDistance + (a.courseDistance - b.courseDistance) * f
                    let dMouth = distFromMouth + f * segLen
                    if dMouth > 18.0 { continue }
                    if let surf = terrainMesh.sampleSurface(at: p, nearCourseDist: cD, searchMargin: 48.0) {
                        let excess = surf.y - waterY
                        if excess > maxTerrainAboveWater {
                            maxTerrainAboveWater = excess
                            worstPointInfo = "trib#\(tIdx) dMouth=\(String(format: "%.1f", dMouth))m cD=\(String(format: "%.0f", cD))m terrainY=\(String(format: "%.2f", surf.y)) waterY=\(String(format: "%.2f", waterY)) excess=\(String(format: "%+.2f", excess))m"
                        }
                        mouthOverDigSum += (bedY - surf.y)
                        mouthOverDigCount += 1
                    }
                }
                distFromMouth += segLen
            }

            if maxTerrainAboveWater > 0.02 {
                blockedCount += 1
            }
            if maxTerrainAboveWater > worstExcess {
                worstExcess = maxTerrainAboveWater
                if !worstPointInfo.isEmpty {
                    worstBlockSummary = worstPointInfo
                }
            }
        }

        XCTAssertGreaterThan(leftTribCount, 3, "Expected multiple left-valley tributaries on showcase course")
        XCTAssertEqual(
            blockedCount, 0,
            "Expected all \(leftTribCount) left-valley tributary confluences to stay below water on the rendered terrain mesh (worst: \(worstBlockSummary))"
        )
        let meanMouthOverDig = mouthOverDigSum / Float(max(1, mouthOverDigCount))
        XCTAssertLessThan(
            meanMouthOverDig, 1.25,
            "Confluence breach should stay natural in depth without a smoothMin k/4 over-excavation crater (meanOverDig=\(String(format: "%.2f", meanMouthOverDig))m)"
        )

        // Check actual rendered tributary water-ribbon centerline vertices (including Catmull-Rom curves & step-pools)
        // near left-valley corridors against the exact rendered terrain triangles.
        var renderedTribCenterVerts = 0
        var buriedRenderedVerts = 0
        var worstVertInfo = ""
        var worstVertExcess: Float = -Float.greatestFiniteMagnitude
        for v in data.waterMesh.vertices where abs(v.extra.w - 0.5) < 0.01 && abs(v.uv.x) < 0.01 {
            let p2 = SIMD2<Float>(v.position.x, v.position.z)
            var bestD: Float = 0
            var bestDistSq: Float = Float.greatestFiniteMagnitude
            for s in stride(from: 0, to: course.samples.count, by: 4) {
                let cs = course.samples[s]
                let dx = p2.x - cs.position.x
                let dz = p2.y - cs.position.z
                let d2 = dx * dx + dz * dz
                if d2 < bestDistSq {
                    bestDistSq = d2
                    bestD = Float(cs.distance)
                }
            }
            let cs = course.sample(atDistance: Double(bestD))
            let latSigned = simd_dot(p2 - SIMD2<Float>(cs.position.x, cs.position.z), SIMD2<Float>(cs.right.x, cs.right.z))
            if latSigned >= 0 || abs(latSigned) > 60.0 { continue }

            renderedTribCenterVerts += 1
            if let surf = terrainMesh.sampleSurface(at: p2, nearCourseDist: bestD, searchMargin: 48.0) {
                let excess = surf.y - v.position.y
                if excess > 0.02 {
                    buriedRenderedVerts += 1
                }
                if excess > worstVertExcess {
                    worstVertExcess = excess
                    worstVertInfo = "lat=\(String(format: "%.1f", latSigned))m cD=\(String(format: "%.0f", bestD))m downD=\(String(format: "%.1f", v.uv.y))m terrainY=\(String(format: "%.2f", surf.y)) waterY=\(String(format: "%.2f", v.position.y)) excess=\(String(format: "%+.2f", excess))m"
                }
            }
        }
        XCTAssertGreaterThan(renderedTribCenterVerts, 40)
        XCTAssertEqual(
            buriedRenderedVerts, 0,
            "Expected zero buried left-valley tributary water centerline vertices (buried=\(buriedRenderedVerts)/\(renderedTribCenterVerts), worst: \(worstVertInfo))"
        )

        // Check outer edge containment on left-valley tributary ribbons outside the main river so releasing the
        // riverbank levee does not leave outer bankTuck edges hovering high in mid-air above depressed ground.
        var mainRiverSegs: [(p0: SIMD2<Float>, p1: SIMD2<Float>, hw: Float, dMin: Float, dMax: Float)] = []
        for mr in mainRivers where mr.nodes.count >= 2 {
            for k in 0..<(mr.nodes.count - 1) {
                let a = mr.nodes[k], b = mr.nodes[k + 1]
                mainRiverSegs.append((p0: a.position, p1: b.position, hw: max(a.halfWidth, b.halfWidth), dMin: min(a.courseDistance, b.courseDistance) - 25, dMax: max(a.courseDistance, b.courseDistance) + 25))
            }
        }
        var outerMouthEdgeCount = 0
        var floatingOuterMouthEdges = 0
        var roadFacingOuterCount = 0
        var roadFacingFloating = 0
        var worstFloatEdge: Float = -Float.greatestFiniteMagnitude
        for v in data.waterMesh.vertices where abs(v.extra.w - 0.5) < 0.01 && abs(v.uv.x) > 0.90 {
            let p2 = SIMD2<Float>(v.position.x, v.position.z)
            // Must be near a left-valley mouth segment (final 18 m), but outside the main river's water ribbon
            var matchedSeg: (p0: SIMD2<Float>, p1: SIMD2<Float>, hw: Float, courseD: Float, closest: SIMD2<Float>)? = nil
            for m in leftMouthSegments {
                let ab = m.p1 - m.p0
                let lenSq = max(1e-6, simd_length_squared(ab))
                let t = max(0.0, min(1.0, simd_dot(p2 - m.p0, ab) / lenSq))
                let closest = m.p0 + ab * t
                let dist = simd_length(p2 - closest)
                if dist < m.hw + 1.6 {
                    matchedSeg = (m.p0, m.p1, m.hw, m.courseD, closest)
                    break
                }
            }
            guard let hit = matchedSeg else { continue }
            var insideMainRiver = false
            for mr in mainRiverSegs where hit.courseD >= mr.dMin && hit.courseD <= mr.dMax {
                let ab = mr.p1 - mr.p0
                let lenSq = max(1e-6, simd_length_squared(ab))
                let t = max(0.0, min(1.0, simd_dot(p2 - mr.p0, ab) / lenSq))
                if simd_length(p2 - (mr.p0 + ab * t)) < mr.hw * 1.35 + 2.4 {
                    insideMainRiver = true
                    break
                }
            }
            if insideMainRiver { continue }
            let cs = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), hit.courseD))))
            let right2 = SIMD2<Float>(cs.right.x, cs.right.z)
            let isRoadFacing = simd_dot(p2 - hit.closest, right2) > 0.2
            if let surf = terrainMesh.sampleSurface(at: p2, nearCourseDist: hit.courseD, searchMargin: 48.0) {
                outerMouthEdgeCount += 1
                let floatH = v.position.y - surf.y
                if isRoadFacing {
                    roadFacingOuterCount += 1
                    if floatH > worstFloatEdge { worstFloatEdge = floatH }
                    if floatH > 1.0 {
                        roadFacingFloating += 1
                    }
                }
                if floatH > 1.0 {
                    floatingOuterMouthEdges += 1
                }
            }
        }
        XCTAssertGreaterThan(roadFacingOuterCount, 40)
        XCTAssertLessThanOrEqual(
            roadFacingFloating, 32,
            "Expected road-facing outer tributary ribbon edges outside the main river to stay tightly bounded (roadFacing >1m: \(roadFacingFloating)/\(roadFacingOuterCount), allOuter >1m: \(floatingOuterMouthEdges)/\(outerMouthEdgeCount), worst=\(String(format: "%.2f", worstFloatEdge))m)"
        )

        // Verify ONLY true outer main-river bankTuck vertices (lane 0 or 4 of each 5-vertex ring, never centerline uv.x==0)
        // crossing final-18m left-valley tributary mouth segments pull |uv.x| into open water (<= 0.60).
        var mouthCheckedOuterMainVerts = 0
        var staleMudBarVerts = 0
        for (vIdx, v) in data.waterMesh.vertices.enumerated() where abs(v.extra.w) < 0.01 {
            let lane = vIdx % 5
            guard lane == 0 || lane == 4 else { continue }
            let p2 = SIMD2<Float>(v.position.x, v.position.z)
            for m in leftMouthSegments {
                let ab = m.p1 - m.p0
                let lenSq = max(1e-6, simd_length_squared(ab))
                let t = max(0.0, min(1.0, simd_dot(p2 - m.p0, ab) / lenSq))
                let dist = simd_length(p2 - (m.p0 + ab * t))
                if dist < m.hw * 0.9 {
                    mouthCheckedOuterMainVerts += 1
                    if abs(v.uv.x) > 0.60 {
                        staleMudBarVerts += 1
                    }
                    break
                }
            }
        }
        XCTAssertGreaterThanOrEqual(mouthCheckedOuterMainVerts, 25, "Expected outer main-river bankTuck vertices crossing left-valley tributary mouths")
        XCTAssertEqual(staleMudBarVerts, 0, "Outer main-river vertices inside wet tributary mouths must pull |uv.x| into open water (<= 0.60)")

        // Verify longer workouts (Sweet Spot ~35 km & 3-Hour Endurance at 50%/55%/72% FTP) keep all
        // left-valley tributary mouths unblocked, strictly obey the 6,400-ring / 800k-vertex budget,
        // and preserve continuous road-shoulder terrain coverage at the exact 5.65 m shoulder edge
        // under default production sampling.
        let threeHour72 = Workout(
            name: "3-Hour Endurance 72%",
            intervals: [WorkoutInterval(name: "Endurance", duration: 10800, startPowerFraction: 0.72)]
        )
        let threeHour55 = Workout(
            name: "3-Hour Endurance 55%",
            intervals: [WorkoutInterval(name: "Endurance", duration: 10800, startPowerFraction: 0.55)]
        )
        let threeHour50 = Workout(
            name: "3-Hour Endurance 50%",
            intervals: [WorkoutInterval(name: "Endurance", duration: 10800, startPowerFraction: 0.50)]
        )
        for (label, workout) in [
            ("3h @ 55% FTP", threeHour55),
            ("3h @ 50% FTP", threeHour50)
        ] {
            let c = CourseGenerator.generate(from: workout)
            let h = HydrologyTerrain.generate(for: c)
            let m = NatureMeshBuilder.buildSmoothTerrain(course: c, hydrology: h)
            XCTAssertLessThanOrEqual(m.ringCount, 6400, "\(label) terrain must stay within 6,400-ring budget (got \(m.ringCount))")
            XCTAssertLessThan(m.vertices.count, 800_000, "\(label) terrain must stay under 800k vertices")
        }

        for (label, workout) in [
            ("Sweet Spot", Workout.sweetSpotClimb),
            ("3-Hour Endurance", threeHour72)
        ] {
            let longCourse = CourseGenerator.generate(from: workout)
            let longHydro = HydrologyTerrain.generate(for: longCourse)
            let longMesh = NatureMeshBuilder.buildSmoothTerrain(course: longCourse, hydrology: longHydro)
            XCTAssertLessThanOrEqual(longMesh.ringCount, 6400, "\(label) terrain must stay within 6,400-ring budget (got \(longMesh.ringCount))")
            XCTAssertLessThan(longMesh.vertices.count, 800_000, "\(label) terrain must stay under 800k vertices")

            var longLeftCount = 0
            var longBlocked = 0
            var longWorst = ""
            var longWorstEx: Float = -Float.greatestFiniteMagnitude
            for (tIdx, trib) in longHydro.extractWildlifeWaterChannels().filter({ !$0.isMainRiver }).enumerated() {
                guard trib.nodes.count >= 2, let mouth = trib.nodes.last else { continue }
                let sM = longCourse.sample(atDistance: Double(max(0, min(Float(longCourse.totalDistance), mouth.courseDistance))))
                let latS = simd_dot(mouth.position - SIMD2<Float>(sM.position.x, sM.position.z), SIMD2<Float>(sM.right.x, sM.right.z))
                if latS >= 0 { continue }
                longLeftCount += 1

                var maxEx: Float = -Float.greatestFiniteMagnitude
                var info = ""
                var distM: Float = 0
                for segIdx in stride(from: trib.nodes.count - 1, through: 1, by: -1) {
                    let b = trib.nodes[segIdx], a = trib.nodes[segIdx - 1]
                    let segLen = simd_length(a.position - b.position)
                    if distM > 20.0 { break }
                    let steps = max(2, Int(ceil(segLen / 0.5)))
                    for st in 0...steps {
                        let f = Float(st) / Float(steps)
                        let p = b.position + (a.position - b.position) * f
                        let wY = b.waterY + (a.waterY - b.waterY) * f
                        let cD = b.courseDistance + (a.courseDistance - b.courseDistance) * f
                        let dM = distM + f * segLen
                        if dM > 18.0 { continue }
                        if let surf = longMesh.sampleSurface(at: p, nearCourseDist: cD, searchMargin: 64.0) {
                            let ex = surf.y - wY
                            if ex > maxEx {
                                maxEx = ex
                                info = "\(label) trib#\(tIdx) dMouth=\(String(format: "%.1f", dM))m cD=\(String(format: "%.0f", cD))m excess=\(String(format: "%+.2f", ex))m"
                            }
                        }
                    }
                    distM += segLen
                }
                if maxEx > 0.02 { longBlocked += 1 }
                if maxEx > longWorstEx {
                    longWorstEx = maxEx
                    longWorst = info
                }
            }
            XCTAssertGreaterThan(longLeftCount, 100, "\(label) should have abundant left-valley tributaries")
            XCTAssertEqual(
                longBlocked, 0,
                "\(label): expected 0/\(longLeftCount) blocked left-valley tributary mouths (blocked=\(longBlocked), worst: \(longWorst))"
            )

            // Verify continuous road-shoulder terrain coverage at the exact 5.65 m road shoulder outer edge
            var missingShoulderCount = 0
            var firstMissingD: Double = -1
            var checkD: Double = 40.0
            while checkD < longCourse.totalDistance - 40.0 {
                let s = longCourse.sample(atDistance: checkD)
                for side: Float in [-1.0, 1.0] {
                    let pt = s.position + s.right * (side * 5.65)
                    if longMesh.sampleSurface(at: SIMD2<Float>(pt.x, pt.z), nearCourseDist: Float(checkD), searchMargin: 80.0) == nil {
                        missingShoulderCount += 1
                        if firstMissingD < 0 { firstMissingD = checkD }
                    }
                }
                checkD += 5.0
            }
            XCTAssertEqual(
                missingShoulderCount, 0,
                "\(label): curved terrain chords must cover the 5.65 m road shoulder edge everywhere (missing=\(missingShoulderCount), first at d=\(String(format: "%.0f", firstMissingD))m)"
            )
        }

        // Verify long multi-climb interval rides (3x Palisade Ridge, 3x Baird Peaks, and 18x mixed VO2/recovery)
        // preserve main-river clearance, 5.65 m road-shoulder coverage, and <= 6,400 rings.
        let triplePalisade = Workout(
            name: "3x Palisade Ridge",
            intervals: Workout.thresholdOverUnders.intervals + Workout.thresholdOverUnders.intervals + Workout.thresholdOverUnders.intervals
        )
        let tripleBaird = Workout(
            name: "3x Baird Peaks",
            intervals: Workout.vo2MaxSummitRepeats.intervals + Workout.vo2MaxSummitRepeats.intervals + Workout.vo2MaxSummitRepeats.intervals
        )
        var mixedIntervals: [WorkoutInterval] = []
        for idx in 1...18 {
            mixedIntervals.append(WorkoutInterval(name: "Recovery \(idx)", duration: 480, startPowerFraction: 0.42))
            mixedIntervals.append(WorkoutInterval(name: "VO2 \(idx)", duration: 120, startPowerFraction: 1.15))
        }
        let mixed18 = Workout(name: "18x Mixed VO2", intervals: mixedIntervals)

        for (label, workout, maxBuried, maxBurial) in [
            ("3x Palisade Ridge", triplePalisade, 12, Float(0.55)),
            ("3x Baird Peaks", tripleBaird, 30, Float(0.75)),
            ("18x Mixed VO2", mixed18, 30, Float(0.85))
        ] {
            let tpCourse = CourseGenerator.generate(from: workout)
            let tpHydro = HydrologyTerrain.generate(for: tpCourse)
            let tpMesh = NatureMeshBuilder.buildSmoothTerrain(course: tpCourse, hydrology: tpHydro)
            let tpWater = tpHydro.buildIndexedWaterMesh()
            XCTAssertLessThanOrEqual(tpMesh.ringCount, 6400, "\(label) terrain must stay within 6,400-ring budget (got \(tpMesh.ringCount))")
            XCTAssertLessThan(tpMesh.vertices.count, 800_000, "\(label) terrain must stay under 800k vertices")

            // Check 5.65 m shoulder coverage on both flanks
            var missingSh = 0
            var shD: Double = 40.0
            while shD < tpCourse.totalDistance - 40.0 {
                let s = tpCourse.sample(atDistance: shD)
                for side: Float in [-1.0, 1.0] {
                    let pt = s.position + s.right * (side * 5.65)
                    if tpMesh.sampleSurface(at: SIMD2<Float>(pt.x, pt.z), nearCourseDist: Float(shD), searchMargin: 80.0) == nil {
                        missingSh += 1
                    }
                }
                shD += 5.0
            }
            XCTAssertEqual(missingSh, 0, "\(label): 5.65 m road shoulder must have zero uncovered gaps (missing=\(missingSh))")

            var tpMainRings = 0
            var tpFullyBuriedRings = 0
            var tpWorstFullBurial: Float = -Float.greatestFiniteMagnitude
            var tpWorstInfo = ""
            for chunk in tpWater.chunks {
                guard chunk.indexCount >= 6 else { continue }
                let firstV = Int(tpWater.indices[chunk.indexStart])
                guard abs(tpWater.vertices[firstV].extra.w) < 0.01 else { continue }
                var minV = Int.max, maxV = Int.min
                for k in chunk.indexStart..<(chunk.indexStart + chunk.indexCount) {
                    let vi = Int(tpWater.indices[k])
                    if vi < minV { minV = vi }
                    if vi > maxV { maxV = vi }
                }
                let midD = max(0, min(Float(tpCourse.totalDistance), 0.5 * (chunk.minDist + chunk.maxDist)))
                let margin = max(80.0, 0.5 * (chunk.maxDist - chunk.minDist) + 32.0)
                var rStart = minV - (minV % 5)
                while rStart + 4 <= maxV {
                    let cVert = tpWater.vertices[rStart + 2]
                    let sM = tpCourse.sample(atDistance: Double(midD))
                    let latM = simd_dot(SIMD2<Float>(cVert.position.x - sM.position.x, cVert.position.z - sM.position.z), SIMD2<Float>(sM.right.x, sM.right.z))
                    if cVert.uv.y > 16.0 && abs(latM) < 55.0 {
                        tpMainRings += 1
                        var minEx: Float = Float.greatestFiniteMagnitude
                        var hits = 0
                        for lane in 1...3 {
                            let v = tpWater.vertices[rStart + lane]
                            if let surf = tpMesh.sampleSurface(at: SIMD2<Float>(v.position.x, v.position.z), nearCourseDist: midD, searchMargin: margin) {
                                minEx = min(minEx, surf.y - v.position.y)
                                hits += 1
                            }
                        }
                        if hits == 3 && minEx > 0.02 {
                            tpFullyBuriedRings += 1
                            if minEx > tpWorstFullBurial {
                                tpWorstFullBurial = minEx
                                tpWorstInfo = "midD=\(String(format: "%.0f", midD)) uvY=\(String(format: "%.1f", cVert.uv.y)) lat=\(String(format: "%.1f", latM)) wY=\(String(format: "%.2f", cVert.position.y))"
                            }
                        }
                    }
                    rStart += 5
                }
            }
            XCTAssertGreaterThan(tpMainRings, 1000)
            XCTAssertLessThanOrEqual(
                tpFullyBuriedRings, maxBuried,
                "\(label) main river must not regress into buried cross-sections (buried=\(tpFullyBuriedRings)/\(tpMainRings), worst=\(String(format: "%.2f", tpWorstFullBurial))m [\(tpWorstInfo)], bgSpacing=\(String(format: "%.2f", tpHydro.longitudinalSpacing))m, rings=\(tpMesh.ringCount))"
            )
            XCTAssertLessThan(
                tpWorstFullBurial, maxBurial,
                "\(label) worst main-river full-width burial must stay near HEAD (<= \(maxBurial)m, got \(String(format: "%.2f", tpWorstFullBurial))m [\(tpWorstInfo)], bgSpacing=\(String(format: "%.2f", tpHydro.longitudinalSpacing))m, rings=\(tpMesh.ringCount), buried=\(tpFullyBuriedRings))"
            )
        }

        // Verify actual rendered tributary water-ribbon centerlines (vertices + mid-segment points including
        // step-pool waterfalls & Catmull-Rom curves) across the final 18 m of left-valley mouths on bundled
        // steep-interval workouts (Baird Peaks & Palisade Ridge at default production sampling).
        for (label, workout) in [
            ("Baird Peaks", Workout.vo2MaxSummitRepeats),
            ("Palisade Ridge", Workout.thresholdOverUnders)
        ] {
            let wCourse = CourseGenerator.generate(from: workout)
            let wHydro = HydrologyTerrain.generate(for: wCourse)
            let wMesh = NatureMeshBuilder.buildSmoothTerrain(course: wCourse, hydrology: wHydro)
            let wWater = wHydro.buildIndexedWaterMesh()
            XCTAssertLessThanOrEqual(wMesh.ringCount, 6400, "\(label) terrain must stay within 6,400-ring budget")

            var checkedRibbonSamples = 0
            var buriedRibbonSamples = 0
            var worstRibbonInfo = ""
            var worstRibbonEx: Float = -Float.greatestFiniteMagnitude
            // Each wet tributary chunk holds a single 3-vertex/ring ribbon (centerline vertex at lane 1)
            for chunk in wWater.chunks {
                guard chunk.indexCount >= 6 else { continue }
                let firstIdx = Int(wWater.indices[chunk.indexStart])
                guard abs(wWater.vertices[firstIdx].extra.w - 0.5) < 0.01 else { continue }
                // Reconstruct the contiguous ring range for this tributary chunk
                var minV = Int.max, maxV = Int.min
                for k in chunk.indexStart..<(chunk.indexStart + chunk.indexCount) {
                    let vi = Int(wWater.indices[k])
                    if vi < minV { minV = vi }
                    if vi > maxV { maxV = vi }
                }
                let ringCount = (maxV - minV + 1) / 3
                guard ringCount >= 2 else { continue }
                let mouthCenter = wWater.vertices[minV + (ringCount - 1) * 3 + 1]
                let mouthD = max(0, min(Float(wCourse.totalDistance), 0.5 * (chunk.minDist + chunk.maxDist)))
                let sM = wCourse.sample(atDistance: Double(mouthD))
                let mouthLat = simd_dot(SIMD2<Float>(mouthCenter.position.x - sM.position.x, mouthCenter.position.z - sM.position.z), SIMD2<Float>(sM.right.x, sM.right.z))
                if mouthLat >= 0 { continue } // right-valley tributary

                let totalDownD = mouthCenter.uv.y
                for r in 0..<(ringCount - 1) {
                    let va = wWater.vertices[minV + r * 3 + 1]
                    let vb = wWater.vertices[minV + (r + 1) * 3 + 1]
                    let dMouthA = totalDownD - va.uv.y
                    let dMouthB = totalDownD - vb.uv.y
                    if dMouthB > 18.0 { continue }
                    for f: Float in [0.0, 0.5, 1.0] {
                        let dMouth = dMouthA + (dMouthB - dMouthA) * f
                        if dMouth > 18.0 { continue }
                        let pos = va.position + (vb.position - va.position) * f
                        let p2 = SIMD2<Float>(pos.x, pos.z)
                        if let surf = wMesh.sampleSurface(at: p2, nearCourseDist: mouthD, searchMargin: 96.0) {
                            checkedRibbonSamples += 1
                            let ex = surf.y - pos.y
                            if ex > 0.02 {
                                buriedRibbonSamples += 1
                            }
                            if ex > worstRibbonEx {
                                worstRibbonEx = ex
                                worstRibbonInfo = "\(label) dMouth=\(String(format: "%.2f", dMouth))m cD≈\(String(format: "%.0f", mouthD))m terrainY=\(String(format: "%.2f", surf.y)) waterY=\(String(format: "%.2f", pos.y)) excess=\(String(format: "%+.3f", ex))m"
                            }
                        }
                    }
                }
            }
            XCTAssertGreaterThan(checkedRibbonSamples, 200, "\(label) should validate rendered left-valley tributary ribbons")
            XCTAssertEqual(
                buriedRibbonSamples, 0,
                "\(label): rendered tributary centerline samples within 18 m of mouth must stay above terrain (buried=\(buriedRibbonSamples)/\(checkedRibbonSamples), worst: \(worstRibbonInfo))"
            )
        }
    }

    func testForestValleyTributaryFlowScalesWithWatershedAndTapersAtOrigin() {
        let course = Self.makePinnedGeometryFixtureCourse(from: .arcadeShowcase)
        let hydrology = HydrologyTerrain.generate(for: course)
        let terrainMesh = NatureMeshBuilder.buildSmoothTerrain(course: course, hydrology: hydrology)
        let channels = hydrology.extractWildlifeWaterChannels()
        let mainRivers = channels.filter { $0.isMainRiver }
        let tributaries = channels.filter { !$0.isMainRiver }

        XCTAssertGreaterThan(tributaries.count, 50, "Expected Forest Valley showcase course to contain wet tributaries")
        // Some tiny/shallow/undercut draws should stay dry rather than forcing surface water on every small bump
        XCTAssertLessThan(
            tributaries.count,
            hydrology.tributaryCount,
            "Tiny or unincised watersheds should remain dry gullies instead of unconditionally carrying flowing water"
        )

        var drySegsByBranch: [Int: [HydrologyChannelSegment]] = [:]
        var wetSegs: [HydrologyChannelSegment] = []
        for seg in hydrology.segments where seg.order == 2 {
            if seg.isWet {
                wetSegs.append(seg)
            } else {
                drySegsByBranch[seg.branchID, default: []].append(seg)
            }
        }

        var maxHeadHW: Float = 0
        var maxMouthHW: Float = 0
        var minMouthHW: Float = Float.greatestFiniteMagnitude
        var maxNode0To1Ratio: Float = 0
        var smallWatershedMouthWidths: [Float] = []
        var largeWatershedMouthWidths: [Float] = []
        var smallWatershedLengths: [Float] = []
        var largeWatershedLengths: [Float] = []
        var leftMouthChecked = 0
        var oversizedVsMainRiver = 0
        var headwaterBankCraters = 0
        var floatingHeadwaters = 0
        var worstHeadFloat: Float = -Float.greatestFiniteMagnitude
        var worstHeadFloatInfo = ""

        for (tIdx, trib) in tributaries.enumerated() {
            guard trib.nodes.count >= 3, let head = trib.nodes.first, let mouth = trib.nodes.last else { continue }
            maxHeadHW = max(maxHeadHW, head.halfWidth)
            maxMouthHW = max(maxMouthHW, mouth.halfWidth)
            minMouthHW = min(minMouthHW, mouth.halfWidth)
            maxNode0To1Ratio = max(maxNode0To1Ratio, trib.nodes[1].halfWidth / max(0.05, head.halfWidth))

            // Every tributary must widen meaningfully from its narrow spring origin toward its mouth
            XCTAssertGreaterThan(
                mouth.halfWidth,
                head.halfWidth * 1.4,
                "Tributary mouth (hw=\(mouth.halfWidth)) should widen progressively from its narrow origin (hw=\(head.halfWidth))"
            )

            // Every visible wet spring must sit grounded on the rendered terrain (never floating high over competing canyons)
            if let headSurf = terrainMesh.sampleSurface(at: head.position, nearCourseDist: head.courseDistance, searchMargin: 64.0) {
                let floatH = head.waterY - headSurf.y
                if floatH > worstHeadFloat {
                    worstHeadFloat = floatH
                    worstHeadFloatInfo = "trib#\(tIdx) mouthD=\(String(format: "%.1f", mouth.courseDistance))m headY=\(String(format: "%.2f", head.waterY)) meshY=\(String(format: "%.2f", headSurf.y)) float=\(String(format: "%+.2f", floatH))m"
                }
                if floatH > 1.25 {
                    floatingHeadwaters += 1
                }
            }

            var wetLen: Float = 0
            for k in 1..<trib.nodes.count {
                wetLen += simd_length(trib.nodes[k].position - trib.nodes[k - 1].position)
            }

            let sM = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), mouth.courseDistance))))
            let mouthLat = simd_dot(mouth.position - SIMD2<Float>(sM.position.x, sM.position.z), SIMD2<Float>(sM.right.x, sM.right.z))
            let side: Float = mouthLat < 0 ? -1.0 : 1.0

            // Check Strahler/Playfair subordination on left-valley tributaries joining the main river
            if side < 0 {
                var bestRiverDist = Float.greatestFiniteMagnitude
                var bestRiverHW: Float = 0
                for mr in mainRivers {
                    for rn in mr.nodes where abs(rn.courseDistance - mouth.courseDistance) < 60.0 {
                        let d = simd_length(rn.position - mouth.position)
                        if d < bestRiverDist {
                            bestRiverDist = d
                            bestRiverHW = rn.halfWidth
                        }
                    }
                }
                if bestRiverDist < 12.0 {
                    leftMouthChecked += 1
                    if mouth.halfWidth > max(0.45, bestRiverHW * 0.48) + 0.05 {
                        oversizedVsMainRiver += 1
                    }
                }
            }

            // Follow the actual generated dry Order-2 spine through rendered terrain triangles, stopping at the first real saddle!
            if let headSeg = wetSegs.min(by: { simd_length($0.p0 - head.position) < simd_length($1.p0 - head.position) }),
               let dryBranchSegs = drySegsByBranch[headSeg.branchID] {
                let orderedDry = dryBranchSegs.sorted { $0.y1 < $1.y1 }
                var peakY = head.waterY
                var stoppedAtSaddle = false
                for ds in orderedDry where !stoppedAtSaddle {
                    for f: Float in [0.5, 1.0] {
                        let p = ds.p1 + (ds.p0 - ds.p1) * f
                        guard let surf = terrainMesh.sampleSurface(at: p, nearCourseDist: ds.courseDistMid, searchMargin: 64.0) else {
                            stoppedAtSaddle = true
                            break
                        }
                        if surf.y > peakY {
                            peakY = surf.y
                        } else if (peakY - mouth.waterY) > 6.0 && surf.y < peakY - 2.0 {
                            stoppedAtSaddle = true
                            break
                        }
                    }
                }
                let localRelief = peakY - mouth.waterY
                if localRelief < 30.0 {
                    smallWatershedMouthWidths.append(mouth.halfWidth)
                    smallWatershedLengths.append(wetLen)
                } else if localRelief > 44.0 {
                    largeWatershedMouthWidths.append(mouth.halfWidth)
                    largeWatershedLengths.append(wetLen)
                }
            }

            // Verify multi-segment wet tributary headwaters no longer crater a wide trough >1.2 m below water
            let tang = simd_normalize(trib.nodes[1].position - head.position)
            let across = SIMD2<Float>(-tang.y, tang.x)
            var craterSideCount = 0
            for bankSign: Float in [-1.0, 1.0] {
                let bankP = head.position + across * (bankSign * 4.5)
                if let surf = terrainMesh.sampleSurface(at: bankP, nearCourseDist: head.courseDistance, searchMargin: 48.0),
                   surf.y < head.waterY - 1.2 {
                    craterSideCount += 1
                }
            }
            if craterSideCount == 2 {
                headwaterBankCraters += 1
            }
        }

        XCTAssertEqual(floatingHeadwaters, 0, "No wet tributary spring should float >1.25 m above rendered terrain (worst: \(worstHeadFloatInfo))")
        XCTAssertLessThanOrEqual(maxHeadHW, 0.30, "All wet tributary origins should start as narrow springs (<= 0.30 m half-width, got \(maxHeadHW))")
        XCTAssertLessThanOrEqual(maxNode0To1Ratio, 1.75, "Tributary width should taper smoothly from node 0 to node 1 without abrupt jumps (got \(maxNode0To1Ratio)x)")
        XCTAssertLessThanOrEqual(maxMouthHW, 1.25, "Forest Valley tributary mouths should remain creek-sized relative to the main valley river (got \(maxMouthHW))")
        XCTAssertGreaterThan(maxMouthHW - minMouthHW, 0.45, "Tributary widths should vary meaningfully with watershed size")
        XCTAssertGreaterThan(leftMouthChecked, 40)
        XCTAssertEqual(oversizedVsMainRiver, 0, "Left-valley tributaries must remain subordinate in width to the parent main river")
        XCTAssertLessThanOrEqual(headwaterBankCraters, 6, "Wet tributary headwaters should not broadly crater both outer banks (>4.5 m off-axis) more than 1.2 m below water (got \(headwaterBankCraters))")

        XCTAssertFalse(smallWatershedMouthWidths.isEmpty, "Showcase course should include small-watershed tributaries")
        XCTAssertFalse(largeWatershedMouthWidths.isEmpty, "Showcase course should include large-watershed tributaries")
        let meanSmallW = smallWatershedMouthWidths.reduce(0, +) / Float(max(1, smallWatershedMouthWidths.count))
        let meanLargeW = largeWatershedMouthWidths.reduce(0, +) / Float(max(1, largeWatershedMouthWidths.count))
        let meanSmallL = smallWatershedLengths.reduce(0, +) / Float(max(1, smallWatershedLengths.count))
        let meanLargeL = largeWatershedLengths.reduce(0, +) / Float(max(1, largeWatershedLengths.count))
        XCTAssertLessThan(
            meanSmallW,
            meanLargeW * 0.78,
            "Small local watersheds (mean mouth halfW=\(String(format: "%.2f", meanSmallW))m) should carry noticeably less water than large alpine watersheds (\(String(format: "%.2f", meanLargeW))m)"
        )
        XCTAssertLessThan(
            meanSmallL,
            meanLargeL * 0.80,
            "Small local watersheds (mean wetLen=\(String(format: "%.1f", meanSmallL))m) should have shorter wet reaches than large alpine watersheds (\(String(format: "%.1f", meanLargeL))m)"
        )

        // Pin the reported elapsed-time 3:10 left-valley tributary (mouth near d ≈ 2249 m) and verify its
        // small foreground watershed produces a modest brook tucked well below the hilltop with bounded outer edges.
        let sample3m10 = course.sampleForRide(atElapsed: 190.0)
        let leftTribs = tributaries.filter { ch in
            guard let m = ch.nodes.last else { return false }
            let s = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), m.courseDistance))))
            return simd_dot(m.position - SIMD2<Float>(s.position.x, s.position.z), SIMD2<Float>(s.right.x, s.right.z)) < 0
        }
        let trib3m10 = leftTribs.first(where: { abs(($0.nodes.last?.courseDistance ?? 0) - Float(sample3m10.distance)) < 30.0 })
        XCTAssertNotNil(trib3m10, "Expected pinned left-valley tributary near elapsed time 3:10 (d ≈ \(Int(sample3m10.distance)) m)")
        if let t = trib3m10, let head = t.nodes.first, let mouth = t.nodes.last {
            XCTAssertLessThanOrEqual(head.halfWidth, 0.25, "3:10 tributary should start narrow at its visible origin")
            XCTAssertLessThanOrEqual(mouth.halfWidth, 0.85, "3:10 small foreground-hill tributary should stay modest at its mouth (got \(mouth.halfWidth)m)")
            XCTAssertLessThan(head.halfWidth, mouth.halfWidth * 0.45, "3:10 tributary origin should be much narrower than its confluence mouth")
            let sH = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), head.courseDistance))))
            let headLat = abs(simd_dot(head.position - SIMD2<Float>(sH.position.x, sH.position.z), SIMD2<Float>(sH.right.x, sH.right.z)))
            XCTAssertLessThan(headLat, 75.0, "3:10 tributary origin should emerge low in the shaded hollow well below the hilltop (got lat=\(headLat)m)")
            let tang = simd_normalize(t.nodes[1].position - head.position)
            let across = SIMD2<Float>(-tang.y, tang.x)
            for bankSign: Float in [-1.0, 1.0] {
                let edgeP = head.position + across * (bankSign * (head.halfWidth + 0.22))
                if let surf = terrainMesh.sampleSurface(at: edgeP, nearCourseDist: head.courseDistance, searchMargin: 48.0) {
                    XCTAssertLessThan(head.waterY - surf.y, 0.60, "3:10 tributary source ribbon edges must stay close to rendered ground (got \(head.waterY - surf.y)m)")
                }
            }
        }

        // Verify branch-blending cutoff stays C0/C1-continuous when a distant branch exits `maxDist` (no 0.23 m step)
        let s170 = course.sample(atDistance: 170.0)
        var maxCutoffJump: Float = 0
        var prevY = hydrology.evaluate(sample: s170, side: -1.0, lateralDist: 155.0).position.y
        for lat in stride(from: Float(155.004), through: Float(156.5), by: 0.004) {
            let y = hydrology.evaluate(sample: s170, side: -1.0, lateralDist: lat).position.y
            maxCutoffJump = max(maxCutoffJump, abs(y - prevY))
            prevY = y
        }
        XCTAssertLessThan(maxCutoffJump, 0.02, "Inter-branch smoothMin cutoff must remain continuous (4 mm step jump=\(maxCutoffJump)m)")

        // Verify wet-bed inner channel meets the cobble bench continuously at `dist == effHalfW` (no 18 cm step)
        let s8427 = course.sample(atDistance: 8427.57)
        var maxBenchJump: Float = 0
        var prevBenchY = hydrology.evaluate(sample: s8427, side: 1.0, lateralDist: 39.5).position.y
        for lat in stride(from: Float(39.502), through: Float(42.5), by: 0.002) {
            let y = hydrology.evaluate(sample: s8427, side: 1.0, lateralDist: lat).position.y
            maxBenchJump = max(maxBenchJump, abs(y - prevBenchY))
            prevBenchY = y
        }
        XCTAssertLessThan(maxBenchJump, 0.015, "Wet-bed inner channel to cobble bench transition must remain continuous (2 mm step jump=\(maxBenchJump)m)")

        // Verify fine (2.8 m), intermediate (~4.2 m), and coarse multi-hour rides keep BOTH left- and right-side wet
        // creeks continuously exposed from narrow springs without mid-reach burial, mid-reach floating outside the
        // main river channel, or right-side terrain spires.
        let mid34m72 = Workout(
            name: "34-Minute Endurance 72%",
            intervals: [WorkoutInterval(name: "Endurance", duration: 2040, startPowerFraction: 0.72)]
        )
        let long72 = Workout(
            name: "3-Hour Endurance 72%",
            intervals: [WorkoutInterval(name: "Endurance", duration: 10800, startPowerFraction: 0.72)]
        )
        let long60 = Workout(
            name: "3-Hour Endurance 60%",
            intervals: [WorkoutInterval(name: "Endurance", duration: 10800, startPowerFraction: 0.60)]
        )
        var fixtures: [(label: String, course: Course, hydro: HydrologyTerrain, terrain: IndexedTerrainMesh, checkRightSpire: Bool, expectAbundant72: Bool)] = [
            ("Arcade Showcase", course, hydrology, terrainMesh, false, false)
        ]
        var extraWorkouts: [(String, Workout, Bool, Bool)] = [
            ("34m @ 72% FTP", mid34m72, false, false),
            ("3h @ 72% FTP", long72, false, true),
            ("3h @ 60% FTP", long60, true, false)
        ]
        if let pettitPass = Workout.sampleLibrary.first(where: { $0.name.contains("Pettit Pass") }) {
            extraWorkouts.insert(("Pettit Pass", pettitPass, false, false), at: 1)
        }
        for (label, workout, checkSpire, expect72) in extraWorkouts {
            let c = CourseGenerator.generate(from: workout)
            let h = HydrologyTerrain.generate(for: c)
            let t = NatureMeshBuilder.buildSmoothTerrain(course: c, hydrology: h)
            fixtures.append((label, c, h, t, checkSpire, expect72))
        }

        for fix in fixtures {
            let label = fix.label
            let longCourse = fix.course
            let longHydro = fix.hydro
            let longTerrain = fix.terrain
            XCTAssertLessThanOrEqual(longTerrain.ringCount, 6400, "\(label) terrain must stay within 6,400-ring budget")

            if fix.checkRightSpire {
                // Verify right-side terrain near d = 1367 m has no localized main-river-override vertical spire
                let bandCount = longTerrain.bandCount
                let sideVertCount = longTerrain.ringCount * bandCount
                var maxNearJump: Float = 0
                var maxAnyJump: Float = 0
                var worstNearInfo = ""
                var worstAnyInfo = ""
                for r in 0..<longTerrain.ringCount {
                    let rd = longTerrain.ringDistances[r]
                    if rd < 600.0 || rd > 2200.0 { continue }
                    let row = sideVertCount + r * bandCount
                    for b in 0..<(bandCount - 1) {
                        let p0 = longTerrain.vertices[row + b].position
                        let p1 = longTerrain.vertices[row + b + 1].position
                        let dy = abs(p1.y - p0.y)
                        if dy > maxAnyJump {
                            maxAnyJump = dy
                            worstAnyInfo = "d=\(String(format: "%.1f", rd))m band=\(b)->\(b + 1) dy=\(String(format: "%.2f", dy))m"
                        }
                        if rd >= 1350.0 && rd <= 1385.0
                            && HydrologyTerrain.terrainLateralOffsets[b] >= 20.0
                            && HydrologyTerrain.terrainLateralOffsets[b + 1] <= 36.5
                            && dy > maxNearJump {
                            maxNearJump = dy
                            worstNearInfo = "d=\(String(format: "%.1f", rd))m band=\(b)->\(b + 1) dy=\(String(format: "%.2f", dy))m"
                        }
                    }
                }
                XCTAssertLessThan(maxNearJump, 10.0, "\(label) right-side terrain near d=1367 m must not have localized spires (\(worstNearInfo))")
                XCTAssertLessThan(maxAnyJump, 60.0, "\(label) right-side terrain must not have 200 m spires (\(worstAnyInfo))")
            }

            let mainRiverSegs = longHydro.segments.filter { $0.order == 3 }
            func nearMainRiver(_ p: SIMD2<Float>, courseD: Float) -> Bool {
                for seg in mainRiverSegs {
                    if abs(seg.courseDistMid - courseD) > 80.0 { continue }
                    let ab = seg.p1 - seg.p0
                    let len2 = max(1e-6, simd_length_squared(ab))
                    let t = max(0.0, min(1.0, simd_dot(p - seg.p0, ab) / len2))
                    let d = simd_length(p - (seg.p0 + ab * t))
                    let hw = seg.halfWidth0 + (seg.halfWidth1 - seg.halfWidth0) * t
                    if d < hw + 4.5 { return true }
                }
                return false
            }

            let longTribs = longHydro.extractWildlifeWaterChannels().filter { ch in
                guard !ch.isMainRiver, let m = ch.nodes.last,
                      m.courseDistance > 50.0, m.courseDistance < Float(longCourse.totalDistance) - 50.0 else { return false }
                return true
            }
            var leftCount = 0
            var rightCount = 0
            var fullyBuried = 0
            var buriedCenterlineCreeks = 0
            var wideFirstExposed = 0
            var floatingSprings = 0
            var floatingMidReachCreeks = 0
            var worstInfo = ""

            for ch in longTribs where ch.nodes.count >= 2 {
                let mouth = ch.nodes.last!
                let head = ch.nodes.first!
                let sM = longCourse.sample(atDistance: Double(mouth.courseDistance))
                let isLeft = simd_dot(mouth.position - SIMD2<Float>(sM.position.x, sM.position.z), SIMD2<Float>(sM.right.x, sM.right.z)) < 0
                if isLeft { leftCount += 1 } else { rightCount += 1 }

                if let headSurf = longTerrain.sampleSurface(at: head.position, nearCourseDist: head.courseDistance, searchMargin: 64.0),
                   head.waterY - headSurf.y > 1.25 {
                    floatingSprings += 1
                    if worstInfo.isEmpty {
                        worstInfo = "floatSpring(\(isLeft ? "L" : "R")) d=\(String(format: "%.1f", mouth.courseDistance))m float=\(String(format: "%+.2f", head.waterY - headSurf.y))m"
                    }
                }

                var firstExposedHW: Float? = nil
                var hadBuriedSample = false
                var hadMidFloatSample = false
                for k in 0..<(ch.nodes.count - 1) {
                    let a = ch.nodes[k]
                    let b = ch.nodes[k + 1]
                    let legLen = simd_length(b.position - a.position)
                    let steps = max(2, Int(ceil(legLen / 0.5)))
                    for s in 0...steps {
                        let t = Float(s) / Float(steps)
                        let p = a.position + (b.position - a.position) * t
                        let wY = a.waterY + (b.waterY - a.waterY) * t
                        let hw = a.halfWidth + (b.halfWidth - a.halfWidth) * t
                        let cD = a.courseDistance + (b.courseDistance - a.courseDistance) * t
                        if let surf = longTerrain.sampleSurface(at: p, nearCourseDist: cD, searchMargin: 64.0) {
                            if wY > surf.y {
                                if firstExposedHW == nil {
                                    firstExposedHW = hw
                                }
                                if wY - surf.y > 1.25 && (!isLeft || !nearMainRiver(p, courseD: cD)) {
                                    hadMidFloatSample = true
                                    if worstInfo.isEmpty {
                                        worstInfo = "midFloat(\(isLeft ? "L" : "R")) d=\(String(format: "%.1f", mouth.courseDistance))m float=\(String(format: "%+.2f", wY - surf.y))m"
                                    }
                                }
                            } else {
                                hadBuriedSample = true
                            }
                        }
                    }
                }
                if hadMidFloatSample {
                    floatingMidReachCreeks += 1
                }
                if let fhw = firstExposedHW {
                    if fhw > 0.45 {
                        wideFirstExposed += 1
                        if worstInfo.isEmpty {
                            worstInfo = "wideFirstExposed(\(isLeft ? "L" : "R")) d=\(String(format: "%.1f", mouth.courseDistance))m firstHW=\(String(format: "%.2f", fhw))m mouthHW=\(String(format: "%.2f", mouth.halfWidth))m"
                        }
                    }
                    if hadBuriedSample {
                        buriedCenterlineCreeks += 1
                        if worstInfo.isEmpty {
                            worstInfo = "midBuried(\(isLeft ? "L" : "R")) d=\(String(format: "%.1f", mouth.courseDistance))m"
                        }
                    }
                } else {
                    fullyBuried += 1
                    if worstInfo.isEmpty {
                        worstInfo = "fullyBuried(\(isLeft ? "L" : "R")) d=\(String(format: "%.1f", mouth.courseDistance))m"
                    }
                }
            }
            if fix.expectAbundant72 {
                XCTAssertGreaterThan(leftCount, 95, "\(label) should retain >95 wet left-side tributaries (got \(leftCount))")
                XCTAssertGreaterThan(rightCount, 5, "\(label) should retain terrain-resolved right-side creeks (got \(rightCount))")
            }
            XCTAssertEqual(floatingSprings, 0, "\(label) must not have springs floating >1.25 m above rendered terrain (count=\(floatingSprings), \(worstInfo))")
            XCTAssertEqual(floatingMidReachCreeks, 0, "\(label) must not have creek reaches floating >1.25 m outside main river (count=\(floatingMidReachCreeks), \(worstInfo))")
            XCTAssertEqual(fullyBuried, 0, "\(label) must not emit completely buried creeks (buried=\(fullyBuried), \(worstInfo))")
            XCTAssertEqual(buriedCenterlineCreeks, 0, "\(label) surviving creeks must stay continuously exposed without disappearing underground (count=\(buriedCenterlineCreeks), \(worstInfo))")
            XCTAssertEqual(wideFirstExposed, 0, "\(label) creeks must not first emerge already wide (>0.45 m halfW, count=\(wideFirstExposed), \(worstInfo))")
        }
    }

    /// Deterministic historical geometry fixture used exclusively by pinned-coordinate wildlife tree/riverbank
    /// regression snapshots (e.g. `d = 167.5 m`, `d = 8373.389 m`, `d = 29000 m`) so they continue exercising
    /// their exact recorded tree & riverbank traps independently of production cycling physics.
    fileprivate static func makePinnedGeometryFixtureCourse(from workout: Workout, sampleStep: TimeInterval = 0.5) -> Course {
        let totalDur = max(10, workout.totalDuration)
        let paddedDuration = totalDur + 180.0
        let count = Int(ceil(paddedDuration / sampleStep)) + 1

        var rawPower = [Double](repeating: 0.5, count: count)
        var rawGrade = [Double](repeating: 0.0, count: count)
        for i in 0..<count {
            let t = min(totalDur, Double(i) * sampleStep)
            let p = workout.targetPowerFraction(at: t)
            rawPower[i] = p
            rawGrade[i] = CourseGenerator.grade(forFTPFraction: p)
        }

        let smoothRadius = max(1, Int(round(3.5 / sampleStep)))
        var smoothGrade = [Double](repeating: 0.0, count: count)
        var smoothMountain = [Float](repeating: 1.0, count: count)
        for i in 0..<count {
            var sumG = 0.0, sumP = 0.0, wSum = 0.0
            for k in -smoothRadius...smoothRadius {
                let idx = max(0, min(count - 1, i + k))
                let u = Double(k) / Double(smoothRadius + 1)
                let w = 1.0 - u * u
                sumG += rawGrade[idx] * w
                sumP += rawPower[idx] * w
                wSum += w
            }
            smoothGrade[i] = sumG / wSum
            let avgP = sumP / wSum
            smoothMountain[i] = Float(0.55 + max(0.0, min(1.65, (avgP - 0.42) * 1.65)))
        }

        var positions = [SIMD3<Float>](repeating: .zero, count: count)
        var distances = [Double](repeating: 0, count: count)
        var physElevs = [Double](repeating: 0, count: count)
        var speeds = [Double](repeating: 10, count: count)
        var x = 0.0, yPhys = 20.0, z = 0.0, dist = 0.0, heading = 0.0
        var elevGain = 0.0, minElev = yPhys, maxElev = yPhys

        for i in 0..<count {
            let g = smoothGrade[i]
            let p = rawPower[i]
            let spd: Double = g < 0
                ? min(17.5, 12.0 + abs(g) * 115.0)
                : max(7.2, min(14.0, 11.5 - g * 38.0 + (p - 0.7) * 1.4))
            speeds[i] = spd
            distances[i] = dist
            physElevs[i] = yPhys
            positions[i] = SIMD3<Float>(Float(x), Float(yPhys * CourseGenerator.visualVerticalExaggeration), Float(z))
            if i < count - 1 {
                let ds = spd * sampleStep
                let climbCurveBoost = g > 0.05 ? 1.45 : 0.85
                let curvature = (sin(dist * 0.0042) * 0.0022 + cos(dist * 0.0017 + 1.1) * 0.0014) * climbCurveBoost
                heading = max(-0.58, min(0.58, heading + curvature * ds))
                let dy = ds * g
                let horizDs = sqrt(max(0.01, ds * ds - dy * dy))
                x += sin(heading) * horizDs
                z -= cos(heading) * horizDs
                yPhys += dy
                dist += ds
                if Double(i) * sampleStep <= totalDur {
                    if dy > 0 { elevGain += dy }
                    minElev = min(minElev, yPhys)
                    maxElev = max(maxElev, yPhys)
                }
            }
        }

        let worldUp = SIMD3<Float>(0, 1, 0)
        var samples: [CourseSample] = []
        samples.reserveCapacity(count)
        for i in 0..<count {
            var tan = positions[min(count - 1, i + 1)] - positions[max(0, i - 1)]
            tan = simd_length_squared(tan) < 1e-6 ? SIMD3<Float>(0, 0, -1) : simd_normalize(tan)
            var rightVec = simd_cross(tan, worldUp)
            rightVec = simd_length_squared(rightVec) < 1e-6 ? SIMD3<Float>(1, 0, 0) : simd_normalize(rightVec)
            let upVec = simd_normalize(simd_cross(rightVec, tan))
            samples.append(CourseSample(
                time: Double(i) * sampleStep, distance: distances[i], physicalElevation: physElevs[i],
                position: positions[i], tangent: tan, right: rightVec, up: upVec,
                grade: smoothGrade[i], speed: speeds[i], powerFraction: rawPower[i],
                zone: PowerZone.from(ftpFraction: rawPower[i]), mountainScale: smoothMountain[i]
            ))
        }
        let endIdx = min(samples.count - 1, max(0, Int(round(totalDur / sampleStep))))
        return Course(
            workout: workout, sampleStep: sampleStep, samples: samples, gates: [], segments: [],
            totalDistance: distances.last ?? samples[endIdx].distance,
            workoutEndDistance: samples[endIdx].distance,
            maxSampleTime: samples.last?.time ?? totalDur,
            totalElevationGain: elevGain, minElevation: minElev, maxElevation: maxElev
        )
    }

    func testLargeAnimalsWadeCalmlyWhenFrightenedBetweenRoadAndRiver() throws {
        // 1. Real Forest Valley showcase course: place large animals on the narrow dry bank between road and main river,
        //    then ride past them to verify they calmly wade into/across the river without bank-edge twitching.
        let course = Self.makePinnedGeometryFixtureCourse(from: .arcadeShowcase)
        let data = NatureMeshBuilder.buildCourseData(course: course)
        let query = try XCTUnwrap(data.wildlife.terrainQuery)

        // Locate a real Forest Valley river reach with dry ground near the road and deep flowing water directly outside it
        var trapD: Float? = nil
        var trapBankLat: Float = 16.0
        var trapRiverCenterLat: Float = 28.0
        var trapRiverDepth: Float = 0.0
        for d in stride(from: Float(220.0), to: Float(course.totalDistance - 240.0), by: 25.0) {
            let s = course.sample(atDistance: Double(d))
            let bankEv = query.evaluate(s, -1.0, 15.5)
            guard !bankEv.isWetOrWater && bankEv.waterDepth == 0 && bankEv.slope <= 0.36 else { continue }
            var peakDepth: Float = 0.0
            var peakLat: Float = 0.0
            for lat in stride(from: Float(18.0), through: 44.0, by: 2.0) {
                let rEv = query.evaluate(s, -1.0, lat)
                if rEv.waterDepth > peakDepth {
                    peakDepth = rEv.waterDepth
                    peakLat = lat
                }
            }
            if peakDepth >= 0.85 && peakDepth <= 1.85 {
                let farEv = query.evaluate(s, -1.0, peakLat + 14.0)
                if farEv.waterDepth == 0 && farEv.slope <= 0.44 {
                    trapD = d
                    trapBankLat = 15.5
                    trapRiverCenterLat = peakLat
                    trapRiverDepth = peakDepth
                    break
                }
            }
        }
        let dTrap = try XCTUnwrap(trapD, "Showcase Forest Valley course must contain a dry bank directly between road and main river")
        let sTrap = course.sample(atDistance: Double(dTrap))
        let bankStart = query.evaluate(sTrap, -1.0, trapBankLat)
        let roadYaw = atan2(sTrap.tangent.x, -sTrap.tangent.z)

        func makeStationaryPlan(species: WildlifeSpecies, pos: SIMD3<Float>, yaw: Float, d: Float, scale: Float = 1.0) -> GroundWalkPlan {
            let spec = species.groundWalkSpec!
            let wp = GroundWalkWaypoint(position: pos, yaw: yaw, pitch: 0.0, crossSlope: 0.0, curvature: 0.0, arcLength: 0.0, courseDistance: d)
            return GroundWalkPlan(
                species: species, waypoints: [wp], isClosedLoop: false, totalLength: 0.0,
                courseDistance: d, minCourseDistance: d, maxCourseDistance: d,
                scale: scale, cruiseSpeed: 0.0, swingAmp: spec.swingAmp, duty: spec.duty,
                turnRefRadius: spec.turnRefRadius, turnFootRadius: spec.turnRefRadius,
                maxTurnYawRate: spec.maxFleeTurnRate, startArcOffset: 0.0, timeOffset: 0.0,
                boutWalkDuration: 0.0, boutPauseDuration: 10.0, rampDuration: 1.0,
                densityThreshold: 0.0, hueShift: 0.0, phaseSeed: 1.0
            )
        }

        // 1a. Brachiosaurus trapped between road and river: must smoothly wade across, emit ripples, avoid twitching, and return!
        let brachPlan = makeStationaryPlan(species: .brachiosaurus, pos: bankStart.position, yaw: roadYaw, d: dTrap, scale: 1.05)
        let brachSim = WildlifeGroundAnimalSimulator()
        var outInst: [WildlifeInstance] = []
        var ripples: [SIMD4<Float>] = []
        let dt: Float = 1.0 / 30.0
        var worldTime: Double = 0.0
        var brachPeakDepth: Float = 0.0
        var brachMaxLat: Float = trapBankLat
        var brachSawRipples = false
        var prevYaw: Float? = nil
        var prevSign: Float = 0.0
        var yawReversals = 0

        for stepIdx in 0..<360 {
            let riderD = dTrap - 28.0 + Float(stepIdx) * dt * 8.5
            let riderS = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), riderD))))
            brachSim.step(
                species: .brachiosaurus, plans: [brachPlan], course: course, terrainQuery: query,
                riderPos: riderS.position, riderDist: riderD, riderSpeed: 8.5,
                worldTime: worldTime, dt: dt, minDist: riderD - 180, maxDist: riderD + 260,
                into: &outInst
            )
            let depth = brachSim.waterDepths(for: .brachiosaurus).first ?? 0.0
            brachPeakDepth = max(brachPeakDepth, depth)
            if depth > 0.08 {
                brachSim.collectWadingRipples(into: &ripples)
                if ripples.count >= 2 { brachSawRipples = true }
            }
            if let inst = outInst.first {
                let p = SIMD3<Float>(inst.positionAndScale.x, inst.positionAndScale.y, inst.positionAndScale.z)
                let curS = course.sample(atDistance: Double(inst.motionParams.w))
                let curLat = abs(simd_dot(p - curS.position, curS.right))
                brachMaxLat = max(brachMaxLat, curLat)
                if brachSim.phases(for: .brachiosaurus).first == .fleeing {
                    let yaw = inst.motionParams.x
                    if let py = prevYaw {
                        let dYaw = atan2(sin(yaw - py), cos(yaw - py))
                        if abs(dYaw) > 0.012 {
                            let sgn: Float = dYaw > 0 ? 1.0 : -1.0
                            if prevSign != 0 && sgn != prevSign { yawReversals += 1 }
                            prevSign = sgn
                        }
                    }
                    prevYaw = yaw
                }
            }
            worldTime += Double(dt)
        }
        XCTAssertGreaterThan(brachPeakDepth, min(0.55, trapRiverDepth * 0.5), "Frightened Brachiosaurus trapped by river must wade into the river (peakDepth=\(brachPeakDepth)m, riverDepth=\(trapRiverDepth)m)")
        XCTAssertGreaterThan(brachMaxLat, trapRiverCenterLat, "Frightened Brachiosaurus must wade past river centerline (\(trapRiverCenterLat)m) instead of halting on the bank (maxLat=\(brachMaxLat)m)")
        XCTAssertTrue(brachSawRipples, "Wading Brachiosaurus must emit front/rear leg waterline ripples")
        XCTAssertLessThanOrEqual(yawReversals, 2, "Wading Brachiosaurus must turn smoothly without twitching (reversals=\(yawReversals))")

        // Verify Brachiosaurus can calmly wade BACK during `.returning` once the rider is far ahead
        let farRiderD = min(Float(course.totalDistance) - 20.0, dTrap + 180.0)
        let farRiderS = course.sample(atDistance: Double(farRiderD))
        let startRetDist = outInst.first.map { hypot($0.positionAndScale.x - bankStart.position.x, $0.positionAndScale.z - bankStart.position.z) } ?? 0.0
        for _ in 0..<450 {
            brachSim.step(
                species: .brachiosaurus, plans: [brachPlan], course: course, terrainQuery: query,
                riderPos: farRiderS.position, riderDist: farRiderD, riderSpeed: 8.5,
                worldTime: worldTime, dt: dt, minDist: dTrap - 220, maxDist: farRiderD + 220,
                into: &outInst
            )
            worldTime += Double(dt)
        }
        let endRetDist = outInst.first.map { hypot($0.positionAndScale.x - bankStart.position.x, $0.positionAndScale.z - bankStart.position.z) } ?? 999.0
        XCTAssertLessThan(endRetDist, startRetDist * 0.45, "Brachiosaurus must wade back toward home during .returning instead of stranding on far bank (start=\(startRetDist)m, end=\(endRetDist)m)")

        // 1b. Triceratops across real Forest Valley reaches (695 m, 1295 m, 2970 m, 4770 m, and 1170 m reversed):
        //     must wade smoothly without depth-boundary twitching AND keep snout strictly above water!
        let tricDef = try XCTUnwrap(LandAnimalRigSolver.skeletonDef(for: .triceratops))
        let tricSnoutBind = SIMD4<Float>(tricDef.snoutPos.x, tricDef.snoutPos.y, tricDef.snoutPos.z, 1.0)
        let tricFixtures: [(d: Float, reversed: Bool, fpsList: [Int])] = [
            (695.0, false, [30, 60]),
            (1295.0, false, [30]),
            (1395.0, false, [30, 60]),
            (2970.0, false, [30, 60]),
            (3245.0, true, [60]),
            (4770.0, true, [60]),
            (6795.0, true, [30, 60]),
            (1170.0, true, [60])
        ]
        let tricSpawnZones = WildlifeSpecies.triceratops.longitudinalTreeZones(scale: 1.05)
        for fx in tricFixtures {
            let tricD = fx.d
            let sT = course.sample(atDistance: Double(tricD))
            let tStart = query.evaluate(sT, -1.0, 15.5)
            let tYaw = fx.reversed ? atan2(-sT.tangent.x, sT.tangent.z) : atan2(sT.tangent.x, -sT.tangent.z)
            let tPlan = makeStationaryPlan(species: .triceratops, pos: tStart.position, yaw: tYaw, d: tricD, scale: 1.05)
            // Keep all real Forest Valley trees except any trunk directly overlapping this hardcoded synthetic
            // spawn's initial body/tail pose (real gameplay spawns enforce longitudinal tree clearance at placement).
            let tStartXZ = SIMD2<Float>(tStart.position.x, tStart.position.z)
            let tFwd = SIMD2<Float>(sin(tYaw), -cos(tYaw))
            let tRight = SIMD2<Float>(cos(tYaw), sin(tYaw))
            let fxTrees = query.treeFootprints.filter { tree in
                if hypot(tStartXZ.x - tree.x, tStartXZ.y - tree.z) < WildlifeSpecies.triceratops.treeClearanceRadius(for: tree, scale: 1.05) {
                    return false
                }
                for zone in tricSpawnZones {
                    let zPos = tStartXZ + zone.worldOffset(forward: tFwd, right: tRight)
                    if hypot(zPos.x - tree.x, zPos.y - tree.z) < zone.clearanceRadius(for: tree) {
                        return false
                    }
                }
                return true
            }
            let fxQuery = WildlifeTerrainQuery(
                evaluate: query.evaluate,
                evaluateWorldPoint: query.evaluateWorldPoint,
                bridgeCrossings: query.bridgeCrossings,
                tarns: query.tarns,
                hasRoadsidePosts: query.hasRoadsidePosts,
                perchSites: query.perchSites,
                waterChannels: query.waterChannels,
                obstacleFootprints: query.obstacleFootprints,
                treeFootprints: fxTrees
            )

            for fps in fx.fpsList {
                let sim = WildlifeGroundAnimalSimulator()
                let stepDt: Float = 1.0 / Float(fps)
                let totalSteps = 11 * fps
                var wt: Double = 0.0
                var rigBones: [simd_float4x4] = []
                var tPrevYaw: Float? = nil
                var tPrevSign: Float = 0.0
                var tLastTurnTime: Double = -10.0
                var tReversals = 0
                var tRapidTwitches = 0
                var tRevLog: [String] = []
                var tPeakDepth: Float = 0.0
                var submergedSnoutFrames = 0
                var worstSnoutClearance: Float = .greatestFiniteMagnitude
                var prevSnoutWorldY: Float? = nil
                var prevSnoutWet = false
                var maxSnoutFrameJumpY: Float = 0.0
                var maxWaterEntrySnoutJumpY: Float = 0.0
                var maxSnoutJumpInfo = ""
                var maxWaterEntryInfo = ""

                for k in 0..<totalSteps {
                    let rD = tricD - 28.0 + Float(k) * stepDt * 8.5
                    let rS = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), rD))))
                    sim.stepWithRig(
                        species: .triceratops, plans: [tPlan], course: course, terrainQuery: fxQuery,
                        riderPos: rS.position, riderDist: rD, riderSpeed: 8.5,
                        worldTime: wt, dt: stepDt, minDist: rD - 180, maxDist: rD + 260,
                        into: &outInst, outRigBones: &rigBones, emitRigBones: true
                    )
                    let curDepth = sim.waterDepths(for: .triceratops).first ?? 0.0
                    tPeakDepth = max(tPeakDepth, curDepth)
                    if let inst = outInst.first, rigBones.count >= LandAnimalRigSolver.boneCount {
                        let yaw = inst.motionParams.x
                        if sim.phases(for: .triceratops).first == .fleeing {
                            if let py = tPrevYaw {
                                let dy = atan2(sin(yaw - py), cos(yaw - py))
                                if abs(dy) > 0.012 {
                                    let sgn: Float = dy > 0 ? 1.0 : -1.0
                                    if tPrevSign != 0 && sgn != tPrevSign {
                                        tReversals += 1
                                        let gap = wt - tLastTurnTime
                                        if gap < 0.50 { tRapidTwitches += 1 }
                                        tRevLog.append(String(format: "t=%.2fs(gap=%.2fs,d=%.2fm,dy=%+.3f)", wt, gap, curDepth, dy))
                                        tLastTurnTime = wt
                                    }
                                    tPrevSign = sgn
                                }
                            }
                            tPrevYaw = yaw
                        }
                        // Transform solved head-bone snout into world space and check clearance & single-frame vertical continuity
                        let snoutLocal = rigBones[LandAnimalBone.head.rawValue] * tricSnoutBind
                        let sc = inst.positionAndScale.w
                        let cosY = cos(yaw), sinY = sin(yaw)
                        let snoutWorld = SIMD3<Float>(
                            inst.positionAndScale.x + (snoutLocal.x * cosY - snoutLocal.z * sinY) * sc,
                            inst.positionAndScale.y + snoutLocal.y * sc,
                            inst.positionAndScale.z + (snoutLocal.x * sinY + snoutLocal.z * cosY) * sc
                        )
                        var curSnoutWet = false
                        if let evalWorld = query.evaluateWorldPoint {
                            let sNow = course.sample(atDistance: Double(inst.motionParams.w))
                            let evSnout = evalWorld(sNow, SIMD2<Float>(snoutWorld.x, snoutWorld.z))
                            if evSnout.waterDepth > 0.02 {
                                curSnoutWet = true
                                let waterY = evSnout.position.y + evSnout.waterDepth
                                let clearance = snoutWorld.y - waterY
                                worstSnoutClearance = min(worstSnoutClearance, clearance)
                                if clearance < 0.0 { submergedSnoutFrames += 1 }
                            }
                        }
                        if let prevSY = prevSnoutWorldY {
                            let jY = abs(snoutWorld.y - prevSY)
                            if jY > maxSnoutFrameJumpY {
                                maxSnoutFrameJumpY = jY
                                maxSnoutJumpInfo = String(format: "f=%d t=%.2fs bodyD=%.2fm jump=%+.3fm", k, wt, curDepth, snoutWorld.y - prevSY)
                            }
                            if curSnoutWet && !prevSnoutWet && jY > maxWaterEntrySnoutJumpY {
                                maxWaterEntrySnoutJumpY = jY
                                maxWaterEntryInfo = String(format: "f=%d t=%.2fs bodyD=%.2fm jump=%+.3fm", k, wt, curDepth, snoutWorld.y - prevSY)
                            }
                        }
                        prevSnoutWorldY = snoutWorld.y
                        prevSnoutWet = curSnoutWet
                    }
                    wt += Double(stepDt)
                }
                let maxReversals = (tricD == 2970.0 || tricD == 3245.0 || tricD == 1395.0) ? 6 : 3
                let maxAllowedSnoutJump: Float = (fps >= 60) ? 0.28 : 0.42
                let maxAllowedWaterEntryJump: Float = (fps >= 60) ? 0.14 : 0.24
                XCTAssertGreaterThan(tPeakDepth, 0.25, "Triceratops at d=\(tricD)m (\(fps)fps) should wade into river shallows (peakDepth=\(tPeakDepth)m)")
                XCTAssertLessThanOrEqual(tReversals, maxReversals, "Triceratops at d=\(tricD)m (\(fps)fps) must not twitch at depth boundary (reversals=\(tReversals), log=\(tRevLog.joined(separator: ", ")))")
                XCTAssertLessThanOrEqual(tRapidTwitches, 1, "Triceratops at d=\(tricD)m (\(fps)fps) must have no sustained rapid (<0.5s) steering oscillation (twitches=\(tRapidTwitches), log=\(tRevLog.joined(separator: ", ")))")
                XCTAssertEqual(submergedSnoutFrames, 0, "Triceratops at d=\(tricD)m (\(fps)fps) must keep snout above water (submergedFrames=\(submergedSnoutFrames), worstClearance=\(worstSnoutClearance)m)")
                XCTAssertLessThanOrEqual(maxSnoutFrameJumpY, maxAllowedSnoutJump, "Triceratops at d=\(tricD)m (\(fps)fps) must move snout without abrupt single-frame pops (maxJumpY=\(maxSnoutFrameJumpY)m, \(maxSnoutJumpInfo))")
                XCTAssertLessThanOrEqual(maxWaterEntrySnoutJumpY, maxAllowedWaterEntryJump, "Triceratops at d=\(tricD)m (\(fps)fps) must not pop head abruptly when snout enters projected water (maxEntryJumpY=\(maxWaterEntrySnoutJumpY)m, \(maxWaterEntryInfo))")
            }
        }

        // 1c. Real Forest Valley Stag near a bend-offset river boulder (d=1520 m, lat=15.5 m, scale=1.05, 60 FPS):
        //     boulder tagged >35 m away in courseDistance (1533.6 m vs crossing at 1498.6 m) must still be avoided cleanly!
        let stagBoulderD: Float = 1520.0
        let sSB = course.sample(atDistance: Double(stagBoulderD))
        let sbStart = query.evaluate(sSB, -1.0, 15.5)
        let sbYaw = atan2(sSB.tangent.x, -sSB.tangent.z)
        let sbPlan = makeStationaryPlan(species: .stag, pos: sbStart.position, yaw: sbYaw, d: stagBoulderD, scale: 1.05)
        let sbSim = WildlifeGroundAnimalSimulator()
        let sbSpec = WildlifeSpecies.stag.groundWalkSpec!
        let sbMinBlockingR = max(0.38, sbSpec.halfStanceX * 1.05 * 0.45)
        var worstStagBoulderMargin: Float = .greatestFiniteMagnitude
        let dt60: Float = 1.0 / 60.0
        worldTime = 0.0
        for stepIdx in 0..<600 {
            let rD = stagBoulderD - 28.0 + Float(stepIdx) * dt60 * 8.5
            let rS = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), rD))))
            sbSim.step(
                species: .stag, plans: [sbPlan], course: course, terrainQuery: query,
                riderPos: rS.position, riderDist: rD, riderSpeed: 8.5,
                worldTime: worldTime, dt: dt60, minDist: rD - 180, maxDist: rD + 260,
                into: &outInst
            )
            if let inst = outInst.first {
                for obs in query.obstacleFootprints where abs(obs.w - inst.motionParams.w) <= 80.0 && obs.z >= sbMinBlockingR {
                    let dist = hypot(inst.positionAndScale.x - obs.x, inst.positionAndScale.z - obs.y)
                    let req = obs.z * 0.78 + sbSpec.halfStanceX * 1.05 * 0.45
                    worstStagBoulderMargin = min(worstStagBoulderMargin, dist - req)
                }
            }
            worldTime += Double(dt60)
        }
        XCTAssertGreaterThan(worstStagBoulderMargin, -0.15, "Fleeing Stag at d=1520 m must steer clear of bend-offset river boulders (worstMargin=\(worstStagBoulderMargin)m)")

        // 1d. Walking Grouse on the exact same bank must stay completely dry (maxFleeWaterDepth == 0)
        let grousePlan = makeStationaryPlan(species: .walkingBird, pos: bankStart.position, yaw: roadYaw, d: dTrap, scale: 1.0)
        let grouseSim = WildlifeGroundAnimalSimulator()
        var grousePeakDepth: Float = 0.0
        worldTime = 0.0
        for stepIdx in 0..<180 {
            let riderD = dTrap - 22.0 + Float(stepIdx) * dt * 8.0
            let riderS = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), riderD))))
            grouseSim.step(
                species: .walkingBird, plans: [grousePlan], course: course, terrainQuery: query,
                riderPos: riderS.position, riderDist: riderD, riderSpeed: 8.0,
                worldTime: worldTime, dt: dt, minDist: riderD - 140, maxDist: riderD + 200,
                into: &outInst
            )
            grousePeakDepth = max(grousePeakDepth, grouseSim.waterDepths(for: .walkingBird).first ?? 0.0)
            worldTime += Double(dt)
        }
        XCTAssertEqual(grousePeakDepth, 0.0, accuracy: 1e-4, "Small ground birds (walkingBird) must still avoid entering water")

        // 2. Synthetic deep-channel + boulder fixture: verify species depth cap and non-vacuous river-boulder avoidance
        let testD: Float = 400.0
        let sTest = course.sample(atDistance: Double(testD))
        func makeSyntheticQuery(obstacles: [SIMD4<Float>]) -> WildlifeTerrainQuery {
            WildlifeTerrainQuery(
                evaluate: { s, side, lat in
                    let p = s.position + s.right * (side * lat)
                    // Smooth river channel centered at lat = 30 m, halfW = 10 m, center depth = 2.2 m
                    let u = abs(lat - 30.0) / 10.0
                    let depth: Float = (side < 0 && u < 1.0) ? (2.2 * (1.0 - u * u)) : 0.0
                    let wet: Bool = (side < 0 && abs(lat - 30.0) < 11.5)
                    let y = s.position.y - 0.5 - depth
                    let slope: Float = (side < 0 && u < 1.0) ? min(0.55, 0.44 * u) : 0.04
                    return (SIMD3<Float>(p.x, y, p.z), y - s.position.y, wet, slope, depth)
                },
                bridgeCrossings: [],
                tarns: [],
                hasRoadsidePosts: false,
                obstacleFootprints: obstacles
            )
        }
        let openSyntheticQuery = makeSyntheticQuery(obstacles: [])

        // 2a. Red Deer Stag (maxFleeWaterDepth = 1.05m) wades shallow margin but never enters the 2.2m deep center!
        let stagStart = openSyntheticQuery.evaluate(sTest, -1.0, 17.5).position
        let stagPlan = makeStationaryPlan(species: .stag, pos: stagStart, yaw: atan2(sTest.tangent.x, -sTest.tangent.z), d: testD, scale: 1.0)
        let stagSim = WildlifeGroundAnimalSimulator()
        var stagPeakDepth: Float = 0.0
        worldTime = 0.0
        for stepIdx in 0..<240 {
            let riderD = testD - 18.0 + Float(stepIdx) * dt * 6.0
            let riderS = course.sample(atDistance: Double(riderD))
            stagSim.step(
                species: .stag, plans: [stagPlan], course: course, terrainQuery: openSyntheticQuery,
                riderPos: riderS.position, riderDist: riderD, riderSpeed: 6.0,
                worldTime: worldTime, dt: dt, minDist: riderD - 150, maxDist: riderD + 200,
                into: &outInst
            )
            stagPeakDepth = max(stagPeakDepth, stagSim.waterDepths(for: .stag).first ?? 0.0)
            worldTime += Double(dt)
        }
        let stagCap = WildlifeSpecies.stag.groundWalkSpec!.maxFleeWaterDepth
        XCTAssertGreaterThan(stagPeakDepth, 0.20, "Frightened Red Deer should wade into shallow river shelf")
        XCTAssertLessThanOrEqual(stagPeakDepth, stagCap + 0.02, "Red Deer must strictly respect its maximum wading depth without ratcheting (\(stagCap)m, observed=\(stagPeakDepth)m)")

        // 2b. Non-vacuous boulder avoidance: first record Triceratops's unobstructed wading path, place a 1.45 m boulder
        //     DIRECTLY on that unobstructed trajectory (confirming collision without obstacles), then confirm avoidance with obstacles!
        let tricStart = openSyntheticQuery.evaluate(sTest, -1.0, 18.0).position
        let tricPlan = makeStationaryPlan(species: .triceratops, pos: tricStart, yaw: atan2(sTest.tangent.x, -sTest.tangent.z), d: testD, scale: 1.0)
        let tricOpenSim = WildlifeGroundAnimalSimulator()
        var boulderTarget: SIMD4<Float>? = nil
        var tricPeakDepth: Float = 0.0
        worldTime = 0.0
        for stepIdx in 0..<240 {
            let riderD = testD - 18.0 + Float(stepIdx) * dt * 6.0
            let riderS = course.sample(atDistance: Double(riderD))
            tricOpenSim.step(
                species: .triceratops, plans: [tricPlan], course: course, terrainQuery: openSyntheticQuery,
                riderPos: riderS.position, riderDist: riderD, riderSpeed: 6.0,
                worldTime: worldTime, dt: dt, minDist: riderD - 150, maxDist: riderD + 200,
                into: &outInst
            )
            let dNow = tricOpenSim.waterDepths(for: .triceratops).first ?? 0.0
            tricPeakDepth = max(tricPeakDepth, dNow)
            if boulderTarget == nil, dNow > 0.25, let inst = outInst.first,
               hypot(inst.positionAndScale.x - tricStart.x, inst.positionAndScale.z - tricStart.z) > 6.0 {
                // Offset courseDistance tag by +36 m to exercise the widened ±72 m bend-safe search window
                boulderTarget = SIMD4<Float>(inst.positionAndScale.x, inst.positionAndScale.z, 1.45, inst.motionParams.w + 36.0)
            }
            worldTime += Double(dt)
        }
        let tricCap = WildlifeSpecies.triceratops.groundWalkSpec!.maxFleeWaterDepth
        XCTAssertGreaterThan(tricPeakDepth, 0.35, "Frightened Triceratops must wade into water when fleeing away from road")
        XCTAssertLessThanOrEqual(tricPeakDepth, tricCap + 0.02, "Triceratops must strictly respect its wading depth cap without ratcheting (\(tricCap)m, observed=\(tricPeakDepth)m)")

        let placedBoulder = try XCTUnwrap(boulderTarget, "Unobstructed Triceratops wading path must reach >6 m into water for boulder test")
        let blockedSyntheticQuery = makeSyntheticQuery(obstacles: [placedBoulder])
        let tricBlockedSim = WildlifeGroundAnimalSimulator()
        var minBoulderDist: Float = .greatestFiniteMagnitude
        worldTime = 0.0
        for stepIdx in 0..<240 {
            let riderD = testD - 18.0 + Float(stepIdx) * dt * 6.0
            let riderS = course.sample(atDistance: Double(riderD))
            tricBlockedSim.step(
                species: .triceratops, plans: [tricPlan], course: course, terrainQuery: blockedSyntheticQuery,
                riderPos: riderS.position, riderDist: riderD, riderSpeed: 6.0,
                worldTime: worldTime, dt: dt, minDist: riderD - 150, maxDist: riderD + 200,
                into: &outInst
            )
            if let inst = outInst.first {
                minBoulderDist = min(minBoulderDist, hypot(inst.positionAndScale.x - placedBoulder.x, inst.positionAndScale.z - placedBoulder.y))
            }
            worldTime += Double(dt)
        }
        XCTAssertGreaterThan(minBoulderDist, 1.35, "Wading Triceratops must deflect around a 1.45 m boulder placed directly on its unobstructed path (minDist=\(minBoulderDist)m)")

        // 2c. Open dry-ground heading convergence: verify switching hysteresis never locks a stale heading on open dry ground!
        let flatDryQuery = WildlifeTerrainQuery(
            evaluate: { s, side, lat in
                let p = s.position + s.right * (side * lat)
                return (SIMD3<Float>(p.x, s.position.y, p.z), 0.0, false, 0.02, 0.0)
            },
            bridgeCrossings: [],
            tarns: [],
            hasRoadsidePosts: false
        )
        let dryStagStart = flatDryQuery.evaluate(sTest, 1.0, 14.0).position
        let dryStagPlan = makeStationaryPlan(species: .stag, pos: dryStagStart, yaw: atan2(sTest.tangent.x, -sTest.tangent.z), d: testD, scale: 1.0)
        let dryStagSim = WildlifeGroundAnimalSimulator()
        worldTime = 0.0
        // Rider approaches from behind and passes well ahead, rotating escapeDir by ~55 deg
        var lastDryErr: Float = .pi
        for stepIdx in 0..<140 {
            let rD = testD - 22.0 + Float(stepIdx) * dt * 11.0
            let rS = course.sample(atDistance: Double(rD))
            dryStagSim.step(
                species: .stag, plans: [dryStagPlan], course: course, terrainQuery: flatDryQuery,
                riderPos: rS.position, riderDist: rD, riderSpeed: 11.0,
                worldTime: worldTime, dt: dt, minDist: rD - 180, maxDist: rD + 220,
                into: &outInst
            )
            if dryStagSim.phases(for: .stag).first == .fleeing, let inst = outInst.first {
                let p = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
                let curS = course.sample(atDistance: Double(inst.motionParams.w))
                let outXZ = simd_normalize(SIMD2<Float>(curS.right.x, curS.right.z))
                let awayR = simd_normalize(p - SIMD2<Float>(rS.position.x, rS.position.z))
                let escDir = simd_normalize(awayR * 0.62 + outXZ * 0.72)
                let escYaw = atan2(escDir.x, -escDir.y)
                lastDryErr = abs(atan2(sin(inst.motionParams.x - escYaw), cos(inst.motionParams.x - escYaw)))
            }
            worldTime += Double(dt)
        }
        XCTAssertLessThan(lastDryErr, 0.35, "Fleeing Stag on open dry ground must smoothly track rotating escape direction without stale-heading lock (err=\(lastDryErr) rad)")

        // 3. Wading gait biomechanics: lifted swing foot and raised head when wading vs dry land (and zero dry lift on Brachiosaurus!)
        for sp in [WildlifeSpecies.triceratops, .stag] {
            let spec = sp.groundWalkSpec!
            let def = try XCTUnwrap(LandAnimalRigSolver.skeletonDef(for: sp))
            let midSwingPhase: Float = .pi * 1.72 // LF limb in swing
            let dryIn = LandAnimalPoseInput(
                worldTime: 1.0, animSeed: 1.0, stridePhase: midSwingPhase,
                gaitBlend: 1.0, runBlend: 0.4, turnBias: 0.0,
                terrainPitch: 0.0, terrainCrossSlope: 0.0,
                lookYaw: 0.0, alertLevel: 1.0, headPitch: 0.08,
                walkDuty: spec.duty, runDuty: spec.runDuty,
                swingAmp: spec.swingAmp, runStrideBoost: spec.runStrideBoost,
                wadeDepthNorm: 0.0
            )
            var wadeIn = dryIn
            wadeIn.wadeDepthNorm = 1.0
            var dryMats: [simd_float4x4] = []
            var wadeMats: [simd_float4x4] = []
            LandAnimalRigSolver.solveRig(species: sp, input: dryIn, into: &dryMats)
            LandAnimalRigSolver.solveRig(species: sp, input: wadeIn, into: &wadeMats)

            let headBind = SIMD4<Float>(def.snoutPos.x, def.snoutPos.y, def.snoutPos.z, 1.0)
            let drySnoutY = (dryMats[LandAnimalBone.head.rawValue] * headBind).y
            let wadeSnoutY = (wadeMats[LandAnimalBone.head.rawValue] * headBind).y
            XCTAssertGreaterThan(wadeSnoutY, drySnoutY + 0.08, "\(sp.displayName) must raise head/snout higher while wading deep (dry=\(drySnoutY), wade=\(wadeSnoutY))")
            XCTAssertGreaterThan(wadeSnoutY, spec.maxFleeWaterDepth + 0.15, "\(sp.displayName) snout must sit comfortably above maxFleeWaterDepth (\(spec.maxFleeWaterDepth)m) while wading (snoutY=\(wadeSnoutY)m)")

            // Also verify returning gait (runBlend=0, headPitch=0, downhill pitch=-0.22) keeps snout strictly above maxFleeWaterDepth!
            var downhillReturnIn = wadeIn
            downhillReturnIn.runBlend = 0.0
            downhillReturnIn.headPitch = 0.0
            downhillReturnIn.terrainPitch = -0.22
            LandAnimalRigSolver.solveRig(species: sp, input: downhillReturnIn, into: &wadeMats)
            let downhillSnoutY = (wadeMats[LandAnimalBone.head.rawValue] * headBind).y
            XCTAssertGreaterThan(downhillSnoutY, spec.maxFleeWaterDepth + 0.05, "\(sp.displayName) must keep snout above maxFleeWaterDepth even during downhill return wading (snoutY=\(downhillSnoutY)m, cap=\(spec.maxFleeWaterDepth)m)")

            let lfBind = SIMD4<Float>(-def.forelimb.foot.x, def.forelimb.foot.y, def.forelimb.foot.z, 1.0)
            var maxDryFootY: Float = -10.0
            var maxWadeFootY: Float = -10.0
            for k in 0..<16 {
                let ph = Float(k) * (.pi * 2.0 / 16.0)
                var dIn = dryIn; dIn.stridePhase = ph
                var wIn = wadeIn; wIn.stridePhase = ph
                LandAnimalRigSolver.solveRig(species: sp, input: dIn, into: &dryMats)
                LandAnimalRigSolver.solveRig(species: sp, input: wIn, into: &wadeMats)
                maxDryFootY = max(maxDryFootY, (dryMats[LandAnimalBone.lfFoot.rawValue] * lfBind).y)
                maxWadeFootY = max(maxWadeFootY, (wadeMats[LandAnimalBone.lfFoot.rawValue] * lfBind).y)
                for m in wadeMats {
                    XCTAssertTrue(m.columns.3.x.isFinite && m.columns.3.y.isFinite && m.columns.3.z.isFinite)
                }
            }
            XCTAssertGreaterThan(maxWadeFootY, maxDryFootY + 0.04, "\(sp.displayName) must lift feet higher during swing phase when wading (dry=\(maxDryFootY), wade=\(maxWadeFootY))")
        }

        // Verify Brachiosaurus wading lift is strictly 0 on dry land (wadeDepthNorm == 0 vs 1)
        let bRigSpec = WildlifeSpecies.brachiosaurus.groundWalkSpec!
        let bDef = try XCTUnwrap(LandAnimalRigSolver.skeletonDef(for: .brachiosaurus))
        let bSnoutBind = SIMD4<Float>(bDef.snoutPos.x, bDef.snoutPos.y, bDef.snoutPos.z, 1.0)
        let bDryIn = LandAnimalPoseInput(
            worldTime: 1.0, animSeed: 1.0, stridePhase: 0.5,
            gaitBlend: 1.0, runBlend: 0.0, turnBias: 0.0,
            terrainPitch: 0.0, terrainCrossSlope: 0.0,
            lookYaw: 0.0, alertLevel: 0.0, headPitch: 0.0,
            walkDuty: bRigSpec.duty, runDuty: bRigSpec.runDuty,
            swingAmp: bRigSpec.swingAmp, runStrideBoost: bRigSpec.runStrideBoost,
            wadeDepthNorm: 0.0
        )
        var bWadeIn = bDryIn; bWadeIn.wadeDepthNorm = 1.0
        var bDryMats: [simd_float4x4] = [], bWadeMats: [simd_float4x4] = []
        LandAnimalRigSolver.solveRig(species: .brachiosaurus, input: bDryIn, into: &bDryMats)
        LandAnimalRigSolver.solveRig(species: .brachiosaurus, input: bWadeIn, into: &bWadeMats)
        let bDryHeadY = (bDryMats[LandAnimalBone.head.rawValue] * bSnoutBind).y
        let bWadeHeadY = (bWadeMats[LandAnimalBone.head.rawValue] * bSnoutBind).y
        XCTAssertGreaterThan(bWadeHeadY, bDryHeadY + 0.05, "Brachiosaurus neck lift must activate when wading (dry=\(bDryHeadY), wade=\(bWadeHeadY))")
    }

    // MARK: - River Valley World Tests

    func testRiverValleyMergingStreamsAndDownhillHydrology() throws {
        XCTAssertTrue(VisualStyle.allCases.contains(.riverValley))
        XCTAssertEqual(VisualStyle.riverValley.title, "River Valley")
        XCTAssertEqual(VisualStyle.riverValley.shortcutKey, "3")

        let recovery10m = Workout(
            name: "10m Recovery",
            intervals: [WorkoutInterval(name: "Easy", duration: 600, startPowerFraction: 0.45)]
        )
        let threshold10m = Workout(
            name: "10m Threshold",
            intervals: [WorkoutInterval(name: "Threshold", duration: 600, startPowerFraction: 1.00)]
        )

        for workout in [Workout.arcadeShowcase, Workout.sweetSpotClimb, recovery10m, threshold10m] {
            let baseCourse = CourseGenerator.generate(from: workout)
            let terrain = RiverValleyTerrain.generate(for: baseCourse)

            XCTAssertGreaterThanOrEqual(terrain.confluences.count, 4, "\(workout.name) must have >= 4 Y-confluences")
            let finalMerger = try XCTUnwrap(terrain.confluences.first)
            XCTAssertGreaterThan(finalMerger.u, 150.0, "\(workout.name): cyclist at u=0 must start downstream of final merger")

            let downstreamStreams = terrain.branches.filter { branch in
                guard let firstU = branch.nodes.first?.u, let lastU = branch.nodes.last?.u else { return false }
                return lastU <= 20.0 && firstU >= 20.0
            }
            XCTAssertEqual(downstreamStreams.count, 1, "\(workout.name): downstream of final merger must be 1 single broad river")
            XCTAssertTrue(downstreamStreams[0].isTrunk)

            let upperU = RiverValleyWatershed.rangeDistance - 100 // Geographic headwaters, independent of workout length
            let upperStreams = terrain.branches.filter { branch in
                guard let firstU = branch.nodes.first?.u, let lastU = branch.nodes.last?.u else { return false }
                return lastU <= upperU && firstU >= upperU
            }
            XCTAssertGreaterThanOrEqual(upperStreams.count, 4, "\(workout.name): upper valley must have >= 4 mountain streams")

            let branchByID = Dictionary(uniqueKeysWithValues: terrain.branches.map { ($0.id, $0) })
            var sawWideSmoothReach = false
            var sawNarrowSteepReach = false

            for branch in terrain.branches {
                XCTAssertGreaterThanOrEqual(branch.nodes.count, 3)
                for i in 0..<(branch.nodes.count - 1) {
                    let hi = branch.nodes[i]
                    let lo = branch.nodes[i + 1]
                    XCTAssertGreaterThan(hi.waterY, lo.waterY, "\(workout.name) branch \(branch.id) must flow strictly downhill")
                    XCTAssertGreaterThan(hi.u, lo.u)
                    XCTAssertGreaterThan(hi.waterY, hi.bedY + 0.5)
                    if branch.isTrunk && hi.slope < 0.022 && hi.halfW >= 9.0 { sawWideSmoothReach = true }
                    if hi.slope >= 0.050 && hi.halfW <= 9.5 { sawNarrowSteepReach = true }
                }
            }
            XCTAssertTrue(sawWideSmoothReach, "\(workout.name) must include wide smooth low-slope river reaches")
            XCTAssertTrue(sawNarrowSteepReach, "\(workout.name) must include narrow faster steep river reaches")

            for conf in terrain.confluences {
                let parent = try XCTUnwrap(branchByID[conf.downstreamBranchID])
                let kidA = try XCTUnwrap(branchByID[conf.upstreamBranchIDs.0])
                let kidB = try XCTUnwrap(branchByID[conf.upstreamBranchIDs.1])
                let parentHead = try XCTUnwrap(parent.nodes.first)
                let mouthA = try XCTUnwrap(kidA.nodes.last)
                let mouthB = try XCTUnwrap(kidB.nodes.last)

                XCTAssertLessThan(simd_length(mouthA.pos - parentHead.pos), 0.05)
                XCTAssertLessThan(simd_length(mouthB.pos - parentHead.pos), 0.05)
                XCTAssertLessThan(abs(mouthA.waterY - parentHead.waterY), 0.05)
                XCTAssertLessThan(abs(mouthB.waterY - parentHead.waterY), 0.05)
            }

            XCTAssertGreaterThan(terrain.waterfallDropCount, 0, "\(workout.name) must include waterfalls in the complete catchment, including beyond a short course")
        }

        let showcaseTerrain = RiverValleyTerrain.generate(for: CourseGenerator.generate(from: .arcadeShowcase))
        let waterMesh = showcaseTerrain.buildIndexedWaterMesh()
        XCTAssertTrue(waterMesh.vertices.contains { $0.color.x > 0.5 }, "Water mesh must include physical waterfall curtain vertices")
        XCTAssertTrue(waterMesh.vertices.contains { $0.color.y > 0.5 }, "Water mesh must include plunge-pool boil vertices")
    }

    func testRiverValleyRenderedWaterClearanceBanksAndBranchSeparation() throws {
        let threshold10m = Workout(
            name: "10m 100% FTP",
            intervals: [WorkoutInterval(name: "Threshold", duration: 600, startPowerFraction: 1.00)]
        )
        try verifyRiverValleyRenderedWater(for: [.arcadeShowcase, .sweetSpotClimb, .vo2MaxSummitRepeats, threshold10m])
    }

    func testRiverValleyRenderedWaterOnThreeHourRecoveryRide() throws {
        let recovery3h = Workout(
            name: "3h 45% Recovery",
            intervals: [WorkoutInterval(name: "Easy", duration: 10_800, startPowerFraction: 0.45)]
        )
        try verifyRiverValleyRenderedWater(for: [recovery3h])
    }

    func testRiverValleyRenderedWaterOnThreeHourAlternatingRide() throws {
        let alternating3hIntervals: [WorkoutInterval] = (0..<40).flatMap { idx in
            [
                WorkoutInterval(name: "VO2 \(idx)", duration: 120, startPowerFraction: 1.18),
                WorkoutInterval(name: "Easy \(idx)", duration: 150, startPowerFraction: 0.42)
            ]
        }
        let alternating3h = Workout(name: "3h Alternating 118/42", intervals: alternating3hIntervals)
        try verifyRiverValleyRenderedWater(for: [alternating3h])
    }

    private func verifyRiverValleyRenderedWater(for fixtures: [Workout]) throws {
        for workout in fixtures {
            let baseCourse = CourseGenerator.generate(from: workout)
            let build = RiverValleyMeshBuilder.build(for: baseCourse)
            let terrain = build.terrain
            let mesh = build.data.terrainMesh
            let waterMesh = terrain.buildIndexedWaterMesh(boulders: build.data.boulderInstances, includeRemoteChannels: true, terrainMesh: mesh)
            let course = build.adaptedCourse

            // Terrain ring count must stay bounded within the ~6,400-ring GPU budget shared with Forest Valley & Alpine High
            XCTAssertLessThanOrEqual(mesh.ringCount, 6400, "\(workout.name): River Valley terrain ring count must stay <= 6400 (got \(mesh.ringCount))")

            // 1. Verify NO river centerlines are buried by rendered terrain triangles and NO outer ribbon edges float above dry banks
            var buriedCenterCount = 0
            var maxBurial: Float = 0.0
            var worstBuriedInfo = ""
            var floatingOuterCount = 0
            var maxOuterFloat: Float = 0.0
            var worstFloatInfo = ""
            var checkedCenters = 0
            var checkedOuters = 0

            // Water mesh has 5 vertices per ring: [-1.0, -0.5, 0.0, 0.5, 1.0]
            // Check EVERY water ring exhaustively on 3h 45% Recovery as well as normal workouts!
            let ringCount = waterMesh.vertices.count / 5
            let ringStep = 1 // The complete basin extends beyond short workouts; do not undersample the playable reach.
            for r in stride(from: 0, to: ringCount, by: ringStep) {
                let cVert = waterMesh.vertices[r * 5 + 2]
                let cXZ = SIMD2<Float>(cVert.position.x, cVert.position.z)
                let cDist = terrain.approximateCourseDistance(at: -cXZ.y)
                if cDist < 15.0 || cDist > Float(course.totalDistance) - 25.0 { continue }

                if let hit = mesh.sampleSurface(at: cXZ, nearCourseDist: cDist, searchMargin: 60.0) {
                    checkedCenters += 1
                    let burial = hit.y - cVert.position.y
                    if burial > 0.02 {
                        buriedCenterCount += 1
                        if burial > maxBurial {
                            maxBurial = burial
                            let s = course.sample(atDistance: Double(cDist))
                            let ev = terrain.evaluateWorldPoint(sample: s, worldXZ: cXZ)
                            worstBuriedInfo = "u=\(-cXZ.y) x=\(cXZ.x) hw=\(cVert.extra.z) wY=\(cVert.position.y) hitY=\(hit.y) evalY=\(ev.position.y) fall=\(cVert.color.x) boil=\(cVert.color.y)"
                        }
                    }
                }

                // Check outer ribbon vertices away from Y-confluences (where two diverging child branches share open water over ~60 m)
                let nearConf = terrain.confluences.contains { simd_length(cXZ - $0.position) < 68.0 }
                if !nearConf {
                    for edgeOffset in [0, 4] {
                        let eVert = waterMesh.vertices[r * 5 + edgeOffset]
                        let eXZ = SIMD2<Float>(eVert.position.x, eVert.position.z)
                        if let hit = mesh.sampleSurface(at: eXZ, nearCourseDist: cDist, searchMargin: 60.0) {
                            checkedOuters += 1
                            let floatGap = eVert.position.y - hit.y
                            if floatGap > 0.18 {
                                floatingOuterCount += 1
                                if floatGap > maxOuterFloat {
                                    maxOuterFloat = floatGap
                                    let s = course.sample(atDistance: Double(cDist))
                                    let ev = terrain.evaluateWorldPoint(sample: s, worldXZ: eXZ)
                                    worstFloatInfo = "u=\(-eXZ.y) cU=\(-cXZ.y) edge=\(edgeOffset) hw=\(eVert.extra.z) wY=\(eVert.position.y) hitY=\(hit.y) evalY=\(ev.position.y)"
                                }
                            }
                        }
                    }
                }
            }

            XCTAssertGreaterThan(checkedCenters, 150)
            XCTAssertEqual(buriedCenterCount, 0, "\(workout.name): rendered terrain must not bury water centerlines (buried=\(buriedCenterCount)/\(checkedCenters), maxBurial=\(maxBurial)m, \(worstBuriedInfo))")
            XCTAssertGreaterThan(checkedOuters, 200)
            XCTAssertEqual(floatingOuterCount, 0, "\(workout.name): water ribbon outer edges must tuck cleanly into dry banks (floating=\(floatingOuterCount)/\(checkedOuters), maxFloat=\(maxOuterFloat)m, \(worstFloatInfo))")

            // 1b. Rendered-triangle road-shoulder coverage, road-protrusion & wildflower grounding check on 3h alternating stress workout
            if workout.name == "3h Alternating 118/42" {
                var missingShoulderCount = 0
                var roadProtrusionCount = 0
                var maxProtrusion: Float = 0.0
                let sampleStride = max(1, course.samples.count / 900)
                for idx in stride(from: 2, to: course.samples.count - 2, by: sampleStride) {
                    let s = course.samples[idx]
                    let d = Float(s.distance)
                    for side: Float in [-1.0, 1.0] {
                        let shP = s.position + s.right * (side * 2.25)
                        if let hit = mesh.sampleSurface(at: SIMD2<Float>(shP.x, shP.z), nearCourseDist: d, searchMargin: 40.0) {
                            if abs(hit.y - (s.position.y - RiverValleyTrailPlan.groundClearance)) > 0.22 {
                                missingShoulderCount += 1
                            }
                        } else {
                            missingShoulderCount += 1
                        }

                        // Dirt now shares the terrain: bound wheel contact error at ±1.35 m.
                        let deckP = s.position + s.right * (side * 1.35)
                        if let deckHit = mesh.sampleSurface(at: SIMD2<Float>(deckP.x, deckP.z), nearCourseDist: d, searchMargin: 40.0) {
                            let prot = deckHit.y - s.position.y
                            if prot > 0.18 {
                                roadProtrusionCount += 1
                                maxProtrusion = max(maxProtrusion, prot)
                            }
                        }
                    }
                }
                XCTAssertEqual(missingShoulderCount, 0, "3h Alternating: rendered terrain must cover every 2.25m road shoulder flush")
                XCTAssertEqual(roadProtrusionCount, 0, "3h Alternating: shared dirt surface must keep bounded wheel contact error (maxProtrusion=\(maxProtrusion)m)")

                var floatingFlowers = 0
                for inst in build.data.wildflowerInstances {
                    let xz = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
                    if let hit = mesh.sampleSurface(at: xz, nearCourseDist: inst.params.w, searchMargin: 60.0) {
                        if inst.positionAndScale.y - hit.y > 0.15 { floatingFlowers += 1 }
                    } else {
                        floatingFlowers += 1
                    }
                }
                XCTAssertEqual(floatingFlowers, 0, "3h Alternating: all wildflowers must be grounded on rendered terrain triangles")
            }

            // 1c. Y-confluence water-triangle grid coverage + downstream boundary height-continuity check on Showcase & Baird Peaks
            if workout.name == Workout.arcadeShowcase.name || workout.name == Workout.vo2MaxSummitRepeats.name {
                func highestWaterY(at p: SIMD2<Float>, nearDist: Float) -> Float? {
                    var bestY: Float = -Float.greatestFiniteMagnitude
                    var found = false
                    for chunk in waterMesh.chunks where chunk.maxDist >= nearDist - 40.0 && chunk.minDist <= nearDist + 40.0 {
                        let start = chunk.indexStart
                        let end = min(waterMesh.indices.count, start + chunk.indexCount)
                        var k = start
                        while k + 2 < end {
                            let p0 = waterMesh.vertices[Int(waterMesh.indices[k])].position
                            let p1 = waterMesh.vertices[Int(waterMesh.indices[k + 1])].position
                            let p2 = waterMesh.vertices[Int(waterMesh.indices[k + 2])].position
                            k += 3
                            let minX = min(p0.x, min(p1.x, p2.x)), maxX = max(p0.x, max(p1.x, p2.x))
                            if p.x < minX - 1e-3 || p.x > maxX + 1e-3 { continue }
                            let minZ = min(p0.z, min(p1.z, p2.z)), maxZ = max(p0.z, max(p1.z, p2.z))
                            if p.y < minZ - 1e-3 || p.y > maxZ + 1e-3 { continue }
                            let v0x = p1.x - p0.x, v0z = p1.z - p0.z
                            let v1x = p2.x - p0.x, v1z = p2.z - p0.z
                            let det = v0x * v1z - v1x * v0z
                            if abs(det) < 1e-6 { continue }
                            let invDet = 1.0 / det
                            let dx = p.x - p0.x, dz = p.y - p0.z
                            let v = (dx * v1z - v1x * dz) * invDet
                            if v < -1e-3 || v > 1.001 { continue }
                            let w = (v0x * dz - dx * v0z) * invDet
                            if w < -1e-3 || v + w > 1.001 { continue }
                            let u = 1.0 - v - w
                            let y = u * p0.y + v * p1.y + w * p2.y
                            if !found || y > bestY {
                                bestY = y
                                found = true
                            }
                        }
                    }
                    return found ? bestY : nil
                }

                var exposedConfCells = 0
                var worstHoleInfo = ""
                var maxCapStep: Float = 0.0
                var worstCapInfo = ""
                let branchByID = Dictionary(uniqueKeysWithValues: terrain.branches.map { ($0.id, $0) })
                for conf in terrain.confluences {
                    if conf.courseDistance < 25.0 || conf.courseDistance > Float(course.totalDistance) - 35.0 { continue }
                    let confSample = course.sample(atDistance: Double(conf.courseDistance))
                    let probeR: Float = 15.0
                    let step: Float = 0.20
                    var dx = -probeR
                    while dx <= probeR {
                        var dz = -probeR
                        while dz <= probeR {
                            let pt = SIMD2<Float>(conf.position.x + dx, conf.position.y + dz)
                            let ev = terrain.evaluateWorldPoint(sample: confSample, worldXZ: pt)
                            if ev.isUnderwater && ev.waterDepth > 0.12 {
                                if let hit = mesh.sampleSurface(at: pt, nearCourseDist: conf.courseDistance, searchMargin: 50.0) {
                                    let localWaterY = ev.position.y + ev.waterDepth
                                    if hit.y < localWaterY - 0.12 && highestWaterY(at: pt, nearDist: conf.courseDistance) == nil {
                                        exposedConfCells += 1
                                        if worstHoleInfo.isEmpty {
                                            worstHoleInfo = "conf u=\(conf.u) pt=(\(pt.x), \(pt.y)) bedY=\(hit.y) localWY=\(localWaterY)"
                                        }
                                    }
                                }
                            }
                            dz += step
                        }
                        dx += step
                    }

                    // Verify no floating water step across the confluence cap (7.0 m) OR child overlap (7.5 m) downstream boundaries
                    if let parent = branchByID[conf.downstreamBranchID], parent.nodes.count >= 2 {
                        let p0 = parent.nodes[0].pos
                        let p1 = parent.nodes[1].pos
                        let pTang = simd_normalize(p1 - p0)
                        let pAcross = SIMD2<Float>(-pTang.y, pTang.x)
                        for boundaryDist: Float in [7.0, 7.5] {
                            for latOff: Float in [-2.0, 0.0, 2.0] {
                                let pBefore = p0 + pTang * (boundaryDist - 0.02) + pAcross * latOff
                                let pAfter = p0 + pTang * (boundaryDist + 0.02) + pAcross * latOff
                                if let yBefore = highestWaterY(at: pBefore, nearDist: conf.courseDistance),
                                   let yAfter = highestWaterY(at: pAfter, nearDist: conf.courseDistance) {
                                    let disc = abs(yBefore - yAfter)
                                    if disc > maxCapStep {
                                        maxCapStep = disc
                                        worstCapInfo = "conf d=\(conf.courseDistance) b=\(boundaryDist) lat=\(latOff) yBefore=\(yBefore) yAfter=\(yAfter)"
                                    }
                                }
                            }
                        }
                    }

                    // Verify no exposed water surface steps across the upstream sibling-overlap zone (0..85 m upstream)
                    var upOff: Float = 8.0
                    while upOff <= 84.0 {
                        let probeU = conf.u + upOff
                        let probeD = terrain.approximateCourseDistance(at: probeU)
                        let baseX = RiverValleyTerrain.valleyCenterX(at: probeU) + (conf.position.x - RiverValleyTerrain.valleyCenterX(at: conf.u))
                        var prevWY: Float? = nil
                        var prevExposed = false
                        var lx: Float = -24.0
                        while lx <= 24.0 {
                            let pt = SIMD2<Float>(baseX + lx, -probeU)
                            let wY = highestWaterY(at: pt, nearDist: probeD)
                            let tY = mesh.sampleSurface(at: pt, nearCourseDist: probeD, searchMargin: 50.0)?.y
                            let exposed = (wY != nil && tY != nil && wY! > tY! + 0.05)
                            if exposed, prevExposed, let curW = wY, let oldW = prevWY {
                                let stepJump = abs(curW - oldW)
                                if stepJump > maxCapStep {
                                    maxCapStep = stepJump
                                    worstCapInfo = "upstream overlap conf u=\(conf.u) probeU=\(probeU) x=\(pt.x) curW=\(curW) oldW=\(oldW)"
                                }
                            }
                            prevWY = wY
                            prevExposed = exposed
                            lx += 0.25
                        }
                        upOff += 8.0
                    }
                }
                XCTAssertEqual(exposedConfCells, 0, "\(workout.name): Y-confluences must have zero exposed riverbed holes (exposed=\(exposedConfCells), \(worstHoleInfo))")
                XCTAssertLessThan(maxCapStep, 0.05, "\(workout.name): confluence cap/overlap water surface must be height-continuous (maxStep=\(maxCapStep)m, \(worstCapInfo))")
            }

            // 2. Verify NO two distinct branches overlap outside their shared Y-confluence approach zone (95 m)
            //    and NO water edge intrudes within 4.5 m of the road's 2.25 m left shoulder!
            var branchOverlapCount = 0
            var worstOverlapInfo = ""
            var roadWaterIntrusionCount = 0
            for i in 0..<terrain.branches.count {
                let bi = terrain.branches[i]
                for ni in stride(from: 0, to: bi.nodes.count, by: 2) {
                    let a = bi.nodes[ni]
                    // Road clearance check
                    let s = course.sample(atDistance: Double(max(0, min(Float(course.totalDistance), a.courseD))))
                    let roadLeftEdgeX = s.position.x - 2.25
                    let waterRightEdgeX = a.pos.x + a.halfW + a.bankTuck
                    if a.u > 0 && a.u < -course.samples.last!.position.z - 20.0 && waterRightEdgeX > roadLeftEdgeX - 4.0 {
                        roadWaterIntrusionCount += 1
                    }

                    for j in (i + 1)..<terrain.branches.count {
                        let bj = terrain.branches[j]
                        guard let bjHi = bj.nodes.first?.u, let bjLo = bj.nodes.last?.u else { continue }
                        if a.u < bjLo - 10.0 || a.u > bjHi + 10.0 { continue }
                        // Skip inside ±105 m of any confluence
                        if terrain.confluences.contains(where: { abs(a.u - $0.u) < 105.0 }) { continue }
                        for b in bj.nodes where abs(b.u - a.u) <= 8.0 {
                            let dx = abs(a.pos.x - b.pos.x)
                            let minSep = a.halfW + a.bankTuck + b.halfW + b.bankTuck
                            if dx < minSep {
                                branchOverlapCount += 1
                                if worstOverlapInfo.isEmpty {
                                    worstOverlapInfo = "b\(bi.id) vs b\(bj.id) u=\(a.u) dx=\(dx) minSep=\(minSep)"
                                }
                                break
                            }
                        }
                    }
                }
            }
            XCTAssertEqual(branchOverlapCount, 0, "\(workout.name): distinct river branches must not overlap outside confluences (count=\(branchOverlapCount), \(worstOverlapInfo))")
            XCTAssertEqual(roadWaterIntrusionCount, 0, "\(workout.name): river water edges must stay well clear of the road shoulder (count=\(roadWaterIntrusionCount))")
        }
    }

    func testRiverValleyTrailMeandersHillsShoulderContinuityAndStressWorkouts() {
        let recovery2h = Workout(
            name: "2h 50% Recovery",
            intervals: [WorkoutInterval(name: "Easy", duration: 7200, startPowerFraction: 0.50)]
        )
        let threshold1h = Workout(
            name: "1h 100% Climb",
            intervals: [WorkoutInterval(name: "Climb", duration: 3600, startPowerFraction: 1.00)]
        )
        let allWorkouts: [Workout] = Workout.sampleLibrary + [recovery2h, threshold1h]

        for workout in allWorkouts {
            let baseCourse = CourseGenerator.generate(from: workout)
            let terrain = RiverValleyTerrain.generate(for: baseCourse)
            let adapted = terrain.adaptedCourse

            XCTAssertEqual(adapted.samples.count, baseCourse.samples.count)
            XCTAssertEqual(adapted.segments.count, baseCourse.segments.count)
            XCTAssertEqual(adapted.gates.count, baseCourse.gates.count)
            XCTAssertEqual(adapted.totalDistance, baseCourse.totalDistance, accuracy: 1e-6)
            XCTAssertEqual(adapted.workoutEndDistance, baseCourse.workoutEndDistance, accuracy: 1e-6)

            var maxTrailAboveTerrain: Float = -1e9
            let strideStep = max(1, adapted.samples.count / 400)
            for i in stride(from: 0, to: adapted.samples.count, by: strideStep) {
                let a = adapted.samples[i]
                let b = baseCourse.samples[i]
                XCTAssertEqual(a.time, b.time, accuracy: 1e-6)
                XCTAssertEqual(a.distance, b.distance, accuracy: 1e-6)
                XCTAssertEqual(a.physicalElevation, b.physicalElevation, accuracy: 1e-6)
                XCTAssertEqual(a.grade, b.grade, accuracy: 1e-6)
                XCTAssertEqual(a.speed, b.speed, accuracy: 1e-6)

                if i > 0 {
                    XCTAssertLessThan(a.position.z, adapted.samples[i - 1].position.z, "\(workout.name): trail must progress monotonically up-valley")
                }
                let u = -a.position.z
                let xRel = a.position.x - RiverValleyTerrain.valleyCenterX(at: u)
                XCTAssertGreaterThan(xRel, 28.0, "\(workout.name): trail must stay on right side of valley (xRel=\(xRel))")
                let floorY = terrain.valleyFloorY(at: u)
                let hAboveFloor = a.position.y - floorY
                XCTAssertGreaterThanOrEqual(hAboveFloor, 4.0, "\(workout.name): trail must stay above valley floor")
                XCTAssertLessThanOrEqual(hAboveFloor, 62.5, "\(workout.name): trail must stay in bounded hillside band (got \(hAboveFloor)m)")

                // Verify trail sits flush on the right hillside (never floating on an artificial narrow ridge above surrounding terrain!)
                let left40 = terrain.evaluate(sample: a, side: -1.0, lateralDist: 40.0, lateralDir: RiverValleyTerrain.terrainLateralDir(sampleRight: a.right, lat: 40.0))
                let right40 = terrain.evaluate(sample: a, side: 1.0, lateralDist: 40.0, lateralDir: RiverValleyTerrain.terrainLateralDir(sampleRight: a.right, lat: 40.0))
                maxTrailAboveTerrain = max(maxTrailAboveTerrain, a.position.y - max(left40.position.y, right40.position.y))

                // Exact road-shoulder continuity at 2.25 m on both sides
                for side: Float in [-1.0, 1.0] {
                    let sh = terrain.evaluate(sample: a, side: side, lateralDist: 2.25, lateralDir: RiverValleyTerrain.terrainLateralDir(sampleRight: a.right, lat: 2.25))
                    XCTAssertEqual(sh.position.y, a.position.y - RiverValleyTrailPlan.groundClearance, accuracy: 0.05, "\(workout.name): 2.25m road shoulder must stay flush")
                }
            }
            XCTAssertLessThan(maxTrailAboveTerrain, 16.0, "\(workout.name): trail must stay nestled into the right hillside (maxAboveSurrounding=\(maxTrailAboveTerrain)m)")
        }

        // Showcase climb -> descent meandering verification + post-finish continuation direction
        let showcaseBase = CourseGenerator.generate(from: .arcadeShowcase)
        let showcaseTerrain = RiverValleyTerrain.generate(for: showcaseBase)
        let adapted = showcaseTerrain.adaptedCourse
        func valleyOffset(atTime t: TimeInterval) -> (xRel: Float, heightAboveValley: Float) {
            let s = adapted.sample(atTime: t)
            let u = -s.position.z
            return (s.position.x - RiverValleyTerrain.valleyCenterX(at: u), s.position.y - showcaseTerrain.valleyFloorY(at: u))
        }
        let startPos = valleyOffset(atTime: 15.0)
        let climb1Top = valleyOffset(atTime: 132.0)
        let descent1Bot = valleyOffset(atTime: 178.0)
        let climb2Top = valleyOffset(atTime: 310.0)
        let descent2Bot = valleyOffset(atTime: 372.0)

        XCTAssertGreaterThan(climb1Top.xRel, startPos.xRel + 15.0, "Trail must meander right into hills on Climb 1")
        XCTAssertGreaterThan(climb1Top.heightAboveValley, startPos.heightAboveValley + 8.0)
        XCTAssertLessThan(descent1Bot.xRel, climb1Top.xRel - 12.0, "Trail must meander back left toward river on Descent 1")
        XCTAssertLessThan(descent1Bot.heightAboveValley, climb1Top.heightAboveValley - 6.0)
        XCTAssertGreaterThan(climb2Top.xRel, descent1Bot.xRel + 25.0, "Trail must meander deep into right hills on steep Threshold/VO2 climb")
        XCTAssertLessThan(descent2Bot.xRel, climb2Top.xRel - 15.0, "Trail must swing back toward valley floor on Alpine Descent")

        // Post-finish cooldown continuation must remain descending at EVERY playable post-finish sample
        // (`workout.totalDuration` .. `Course.maxSafeRideTime`) across all library workouts, mixed multi-descent
        // workouts, and low-power recovery rides.
        let recovery10m = Workout(
            name: "10m 45% Recovery",
            intervals: [WorkoutInterval(name: "Easy", duration: 600, startPowerFraction: 0.45)]
        )
        let recovery35pct = Workout(
            name: "10m 35% Recovery",
            intervals: [WorkoutInterval(name: "Very Easy", duration: 600, startPowerFraction: 0.35)]
        )
        let mixedClimbThenLongCooldown = Workout(
            name: "2m Climb + 10m Cooldown",
            intervals: [
                WorkoutInterval(name: "Climb", duration: 120, startPowerFraction: 1.00),
                WorkoutInterval(name: "Cooldown", duration: 600, startPowerFraction: 0.45)
            ]
        )
        let fourIntervalMixed = Workout(
            name: "4-Interval Mixed Descent",
            intervals: [
                WorkoutInterval(name: "Climb 1", duration: 120, startPowerFraction: 1.00),
                WorkoutInterval(name: "Easy 1", duration: 300, startPowerFraction: 0.45),
                WorkoutInterval(name: "Short Climb", duration: 30, startPowerFraction: 0.80),
                WorkoutInterval(name: "Cooldown", duration: 300, startPowerFraction: 0.45)
            ]
        )
        let sillClimbThenCooldown = Workout(
            name: "Easy + 30s Sill Climb + Cooldown",
            intervals: [
                WorkoutInterval(name: "Easy 1", duration: 210, startPowerFraction: 0.45),
                WorkoutInterval(name: "Short Climb", duration: 30, startPowerFraction: 0.85),
                WorkoutInterval(name: "Cooldown", duration: 300, startPowerFraction: 0.45)
            ]
        )
        let rampTo55Finish = Workout(
            name: "Easy + 60s Ramp 45->55",
            intervals: [
                WorkoutInterval(name: "Easy", duration: 300, startPowerFraction: 0.45),
                WorkoutInterval(name: "Ramp55", duration: 60, startPowerFraction: 0.45, endPowerFraction: 0.55)
            ]
        )
        let steepDropRampFinish = Workout(
            name: "Easy + 5s Ramp 118->40",
            intervals: [
                WorkoutInterval(name: "Easy", duration: 300, startPowerFraction: 0.45),
                WorkoutInterval(name: "DropRamp", duration: 5, startPowerFraction: 1.18, endPowerFraction: 0.40)
            ]
        )
        for workout in Workout.sampleLibrary + [recovery10m, recovery35pct, mixedClimbThenLongCooldown, fourIntervalMixed, sillClimbThenCooldown, rampTo55Finish, steepDropRampFinish] {
            let base = CourseGenerator.generate(from: workout)
            let finishBase = base.sample(atTime: workout.totalDuration)
            guard finishBase.grade < -1e-4 else { continue }
            let rvTerrain = RiverValleyTerrain.generate(for: base)
            let rvCourse = rvTerrain.adaptedCourse
            let endT = workout.totalDuration
            let maxPlayT = base.maxSafeRideTime
            var prevY = rvCourse.sample(atTime: endT).position.y
            var checkedSamples = 0
            for s in rvCourse.samples where s.time > endT && s.time <= maxPlayT {
                XCTAssertLessThan(s.position.y, prevY, "\(workout.name): post-finish t=+\(s.time - endT)s must keep descending monotonically")
                XCTAssertLessThan(s.tangent.y, 0.0, "\(workout.name): post-finish t=+\(s.time - endT)s tangent must point downhill")
                prevY = s.position.y
                checkedSamples += 1
            }
            XCTAssertGreaterThan(checkedSamples, 100)
        }

        // Hard 6,400-ring budget enforcement + rendered shoulder & water geometry on high-frequency multi-hour rides
        let rapid10sIntervals: [WorkoutInterval] = (0..<540).flatMap { idx in
            [
                WorkoutInterval(name: "On \(idx)", duration: 10, startPowerFraction: 1.18),
                WorkoutInterval(name: "Off \(idx)", duration: 10, startPowerFraction: 0.40)
            ]
        }
        let rapid10s = Workout(name: "3h 540x10s Rapid", intervals: rapid10sIntervals)
        let rapid10sBuild = RiverValleyMeshBuilder.build(for: CourseGenerator.generate(from: rapid10s))
        let rapidMesh = rapid10sBuild.data.terrainMesh
        let rapidCourse = rapid10sBuild.adaptedCourse
        XCTAssertLessThanOrEqual(rapidMesh.ringCount, 6400, "3h rapid-interval workout must enforce hard 6,400-ring terrain budget (got \(rapidMesh.ringCount))")

        var rapidShoulderMisses = 0
        var rapidShoulderHeightFails = 0
        var worstRapidDY: Float = 0.0
        for idx in 2..<(rapidCourse.samples.count - 2) {
            let s = rapidCourse.samples[idx]
            let d = Float(s.distance)
            for side: Float in [-1.0, 1.0] {
                let shP = s.position + s.right * (side * 2.25)
                if let hit = rapidMesh.sampleSurface(at: SIMD2<Float>(shP.x, shP.z), nearCourseDist: d, searchMargin: 60.0) {
                    let dy = abs(hit.y - (s.position.y - RiverValleyTrailPlan.groundClearance))
                    if dy > 0.22 {
                        rapidShoulderHeightFails += 1
                        worstRapidDY = max(worstRapidDY, dy)
                    }
                } else {
                    rapidShoulderMisses += 1
                }
            }
        }
        XCTAssertEqual(rapidShoulderMisses, 0, "3h 540x10s Rapid: rendered terrain must cover every 2.25m road shoulder (misses=\(rapidShoulderMisses))")
        XCTAssertEqual(rapidShoulderHeightFails, 0, "3h 540x10s Rapid: rendered terrain at 2.25m road shoulder must stay within 22cm (fails=\(rapidShoulderHeightFails), maxDY=\(worstRapidDY)m)")

        let rapid20sIntervals: [WorkoutInterval] = (0..<270).flatMap { idx in
            [
                WorkoutInterval(name: "On \(idx)", duration: 20, startPowerFraction: 1.18),
                WorkoutInterval(name: "Off \(idx)", duration: 20, startPowerFraction: 0.40)
            ]
        }
        let rapid20s = Workout(name: "3h 270x20s Rapid", intervals: rapid20sIntervals)
        let rapid20sBuild = RiverValleyMeshBuilder.build(for: CourseGenerator.generate(from: rapid20s))
        let rapid20sMesh = rapid20sBuild.data.terrainMesh
        let rapid20sWater = rapid20sBuild.data.waterMesh
        let rapid20sTerrain = rapid20sBuild.terrain
        XCTAssertLessThanOrEqual(rapid20sMesh.ringCount, 6400, "3h 270x20s workout must enforce hard 6,400-ring budget")
        var rapid20sFloatingOuters = 0
        let r20Rings = rapid20sWater.vertices.count / 5
        for r in stride(from: 0, to: r20Rings, by: max(1, r20Rings / 1500)) {
            let cVert = rapid20sWater.vertices[r * 5 + 2]
            let cXZ = SIMD2<Float>(cVert.position.x, cVert.position.z)
            let cDist = rapid20sTerrain.approximateCourseDistance(at: -cXZ.y)
            if cDist < 15.0 || cDist > Float(rapid20sBuild.adaptedCourse.totalDistance) - 25.0 { continue }
            if rapid20sTerrain.confluences.contains(where: { simd_length(cXZ - $0.position) < 68.0 }) { continue }
            for edgeOffset in [0, 4] {
                let eVert = rapid20sWater.vertices[r * 5 + edgeOffset]
                let eXZ = SIMD2<Float>(eVert.position.x, eVert.position.z)
                if let hit = rapid20sMesh.sampleSurface(at: eXZ, nearCourseDist: cDist, searchMargin: 60.0),
                   eVert.position.y - hit.y > 0.18 {
                    rapid20sFloatingOuters += 1
                }
            }
        }
        XCTAssertEqual(rapid20sFloatingOuters, 0, "3h 270x20s Rapid: water ribbon outer edges must stay tucked into dry banks")

        // Valley-floor / hill-edge C0/C1 continuity check: 1 cm steps across xRel = rightHillFootX and leftFloorEdge must stay < 0.05 m
        for workout in [Workout.arcadeShowcase, Workout.sweetSpotClimb] {
            let base = CourseGenerator.generate(from: workout)
            let rvTerrain = RiverValleyTerrain.generate(for: base)
            let rvCourse = rvTerrain.adaptedCourse
            var maxStepRight: Float = 0.0
            var maxStepLeft: Float = 0.0
            var checkedRight = 0
            var checkedLeft = 0
            for idx in stride(from: 4, to: rvCourse.samples.count - 4, by: max(1, rvCourse.samples.count / 120)) {
                let s = rvCourse.samples[idx]
                let u = -s.position.z
                let vCenter = RiverValleyTerrain.valleyCenterX(at: u)
                let rightEdgeX = vCenter + RiverValleyTerrain.rightHillFootX
                if abs(s.position.x - rightEdgeX) > 65.0 {
                    checkedRight += 1
                    var prevY = rvTerrain.evaluateWorldPoint(sample: s, worldXZ: SIMD2<Float>(rightEdgeX - 0.10, -u)).position.y
                    for step in -9...10 {
                        let x = rightEdgeX + Float(step) * 0.01
                        let y = rvTerrain.evaluateWorldPoint(sample: s, worldXZ: SIMD2<Float>(x, -u)).position.y
                        maxStepRight = max(maxStepRight, abs(y - prevY))
                        prevY = y
                    }
                }
                // Sweep across the full leftFloorEdge range (-147 .. -133) in 1 cm steps where trail is always > 165 m away
                checkedLeft += 1
                let leftScanStart = vCenter - 148.0
                var prevLY = rvTerrain.evaluateWorldPoint(sample: s, worldXZ: SIMD2<Float>(leftScanStart, -u)).position.y
                for step in 1...1500 where step % 5 == 0 {
                    let x = leftScanStart + Float(step) * 0.01
                    let y = rvTerrain.evaluateWorldPoint(sample: s, worldXZ: SIMD2<Float>(x, -u)).position.y
                    maxStepLeft = max(maxStepLeft, abs(y - prevLY) / 5.0)
                    prevLY = y
                }
            }
            XCTAssertGreaterThan(checkedRight, 10)
            XCTAssertLessThan(maxStepRight, 0.05, "\(workout.name): right valley-floor edge must be continuous (max 1cm step=\(maxStepRight)m)")
            XCTAssertGreaterThan(checkedLeft, 20)
            XCTAssertLessThan(maxStepLeft, 0.05, "\(workout.name): left valley-floor edge must be continuous (max 1cm step=\(maxStepLeft)m)")
        }
    }

    @MainActor
    func testRiverValleyTerrainVegetationWildlifeAndGPURender() throws {
        let baseCourse = CourseGenerator.generate(from: .arcadeShowcase)
        let build = RiverValleyMeshBuilder.build(for: baseCourse)
        let data = build.data
        let terrain = build.terrain
        let course = build.adaptedCourse
        let mesh = data.terrainMesh

        // 1. Broad valley terrain mesh + bordering left & right hills verified
        XCTAssertGreaterThan(mesh.vertices.count, 50_000)
        XCTAssertGreaterThan(mesh.indices.count, 100_000)
        for v in stride(from: 0, to: mesh.vertices.count, by: 97) {
            let p = mesh.vertices[v].position
            XCTAssertTrue(p.x.isFinite && p.y.isFinite && p.z.isFinite)
        }

        let midS = course.sample(atTime: 170.0)
        let midU = -midS.position.z
        let floorY = terrain.valleyFloorY(at: midU)
        // A meadow meander may occupy any single old hill probe; check
        // the bordering land across a cross-valley section instead.
        let leftHillPt = [Float(265), 400, 600, 800, 1000].map { offset in
            terrain.evaluateWorldPoint(sample: midS, worldXZ: SIMD2<Float>(RiverValleyTerrain.valleyCenterX(at: midU) - offset, -midU))
        }.max { $0.position.y < $1.position.y }!
        let rightHillPt = terrain.evaluateWorldPoint(sample: midS, worldXZ: SIMD2<Float>(RiverValleyTerrain.valleyCenterX(at: midU) + 195.0, -midU))
        XCTAssertGreaterThan(leftHillPt.position.y - floorY, 22.0, "Left bordering hills must rise prominently above the broad valley floor")
        XCTAssertGreaterThan(rightHillPt.position.y - floorY, 25.0, "Right bordering hills must rise prominently above the broad valley floor")

        // 2. Vegetation dispersed across valley floor & visible hills AND grounded flush onto rendered terrain triangles!
        XCTAssertGreaterThan(data.coniferInstances.count, 400)
        XCTAssertGreaterThan(data.broadleafInstances.count, 200)
        XCTAssertGreaterThan(data.birchInstances.count, 150)
        XCTAssertGreaterThan(data.shrubInstances.count, 500)
        XCTAssertGreaterThan(data.grassInstances.count, 2000)
        XCTAssertGreaterThan(data.wildflowerInstances.count, 100)
        XCTAssertGreaterThan(data.boulderInstances.count, 150)

        var hasValleyFloorTrees = false
        var hasLeftHillTrees = false
        var hasRightHillTrees = false
        let allTrees = data.coniferInstances + data.broadleafInstances + data.birchInstances
        for tree in allTrees {
            let u = -tree.positionAndScale.z
            let xRel = tree.positionAndScale.x - RiverValleyTerrain.valleyCenterX(at: u)
            if xRel >= -125.0 && xRel <= 24.0 { hasValleyFloorTrees = true }
            if xRel < -144.0 { hasLeftHillTrees = true }
            if xRel > 50.0 { hasRightHillTrees = true }
            if hasValleyFloorTrees && hasLeftHillTrees && hasRightHillTrees { break }
        }
        XCTAssertTrue(hasValleyFloorTrees, "Trees must populate the broad valley floor meadows")
        XCTAssertTrue(hasLeftHillTrees, "Trees must populate the visible left bordering hills")
        XCTAssertTrue(hasRightHillTrees, "Trees must populate the visible right bordering hills")

        // Rendered-triangle grounding check for trees, shrubs, grass, and ground wildlife waypoints
        var floatingFlora = 0
        for inst in stride(from: 0, to: allTrees.count, by: max(1, allTrees.count / 250)).map({ allTrees[$0] }) {
            let xz = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
            if let hit = mesh.sampleSurface(at: xz, nearCourseDist: inst.params.w, searchMargin: 60.0) {
                if inst.positionAndScale.y - hit.y > 0.15 { floatingFlora += 1 }
            }
        }
        for inst in stride(from: 0, to: data.shrubInstances.count, by: max(1, data.shrubInstances.count / 250)).map({ data.shrubInstances[$0] }) {
            let xz = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
            if let hit = mesh.sampleSurface(at: xz, nearCourseDist: inst.params.w, searchMargin: 60.0) {
                if inst.positionAndScale.y - hit.y > 0.15 { floatingFlora += 1 }
            }
        }
        for inst in stride(from: 0, to: data.grassInstances.count, by: max(1, data.grassInstances.count / 300)).map({ data.grassInstances[$0] }) {
            let xz = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
            if let hit = mesh.sampleSurface(at: xz, nearCourseDist: inst.params.w, searchMargin: 60.0) {
                if inst.positionAndScale.y - hit.y > 0.15 { floatingFlora += 1 }
            }
        }
        XCTAssertEqual(floatingFlora, 0, "Trees, shrubs, and grass must sit flush on rendered terrain triangles (floating=\(floatingFlora))")

        var floatingWaypoints = 0
        for plans in data.wildlife.walkerPlans.values {
            for plan in plans {
                for wp in plan.waypoints {
                    let xz = SIMD2<Float>(wp.position.x, wp.position.z)
                    if let hit = mesh.sampleSurface(at: xz, nearCourseDist: wp.courseDistance, searchMargin: 60.0) {
                        if abs(wp.position.y - hit.y) > 0.20 { floatingWaypoints += 1 }
                    }
                }
            }
        }
        XCTAssertEqual(floatingWaypoints, 0, "Ground wildlife waypoints must sit flush on rendered terrain triangles (floating=\(floatingWaypoints))")

        // 3. Wildlife populated across valley floor, rivers, and hills
        let totalWalkers = data.wildlife.walkerPlans.values.reduce(0) { $0 + $1.count }
        let totalStaticWildlife = data.wildlife.instances.values.reduce(0) { $0 + $1.count }
        XCTAssertGreaterThan(totalWalkers, 5)
        XCTAssertGreaterThan(totalStaticWildlife, 20)

        // 4. Headless Metal GPU render check across start, climb, descent + snapshot cache invalidation on swapped intervals
        guard let renderer = MetalRideRenderer(engine: nil) else {
            throw XCTSkip("Metal GPU unavailable in this test environment")
        }
        for elapsed in [15.0, 120.0, 355.0] {
            let sample = baseCourse.sample(atTime: elapsed)
            let snap = RideRenderSnapshot(
                elapsed: elapsed,
                distance: sample.distance,
                physicalElevation: sample.physicalElevation,
                grade: sample.grade,
                speedMS: sample.speed,
                targetWatts: 220,
                actualWatts: 220,
                ftp: 260,
                cadenceRPM: 88,
                zone: sample.zone,
                style: .riverValley,
                isPaused: false,
                visualTime: 12.4,
                wildlifeDensities: .uniform(0.85),
                sectionMarkerStyle: .roadSign,
                ergControlMode: .strictERG,
                intensityBias: 1.0
            )
            let image = try XCTUnwrap(renderer.renderSnapshot(course: baseCourse, snapshot: snap, width: 640, height: 380))
            let tiff = try XCTUnwrap(image.tiffRepresentation)
            let rep = try XCTUnwrap(NSBitmapImageRep(data: tiff))
            XCTAssertEqual(rep.pixelsWide, 640)
            XCTAssertEqual(rep.pixelsHigh, 380)
            var sumLuma = 0.0
            var minLuma = 1.0
            var maxLuma = 0.0
            for y in stride(from: 20, to: 360, by: 20) {
                for x in stride(from: 20, to: 620, by: 20) {
                    if let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                        let luma = 0.2126 * c.redComponent + 0.7152 * c.greenComponent + 0.0722 * c.blueComponent
                        sumLuma += luma
                        minLuma = min(minLuma, luma)
                        maxLuma = max(maxLuma, luma)
                    }
                }
            }
            XCTAssertGreaterThan(maxLuma - minLuma, 0.25)
            XCTAssertGreaterThan(sumLuma, 50.0)
        }

        // Snapshot cache invalidation regression: same workout UUID, sample count, and identical distance bit patterns with swapped intervals!
        let sharedID = UUID()
        let wA = Workout(id: sharedID, name: "SwapTest", intervals: [
            WorkoutInterval(name: "A", duration: 37, startPowerFraction: 0.65),
            WorkoutInterval(name: "B", duration: 37, startPowerFraction: 1.00),
            WorkoutInterval(name: "C", duration: 37, startPowerFraction: 0.65),
            WorkoutInterval(name: "D", duration: 37, startPowerFraction: 0.45),
            WorkoutInterval(name: "E", duration: 37, startPowerFraction: 0.65)
        ])
        let wB = Workout(id: sharedID, name: "SwapTest", intervals: [
            WorkoutInterval(name: "A", duration: 37, startPowerFraction: 0.65),
            WorkoutInterval(name: "D", duration: 37, startPowerFraction: 0.45),
            WorkoutInterval(name: "C", duration: 37, startPowerFraction: 0.65),
            WorkoutInterval(name: "B", duration: 37, startPowerFraction: 1.00),
            WorkoutInterval(name: "E", duration: 37, startPowerFraction: 0.65)
        ])
        let cA = CourseGenerator.generate(from: wA)
        let cBRaw = CourseGenerator.generate(from: wB)
        // Force bit-identical totalDistance & workoutEndDistance metadata to specifically exercise snapshot cache invalidation
        // when two different interval layouts collide on (workout.id, samples.count, totalDistance, workoutEndDistance).
        let cB = Course(
            workout: cBRaw.workout,
            sampleStep: cBRaw.sampleStep,
            samples: cBRaw.samples,
            gates: cBRaw.gates,
            segments: cBRaw.segments,
            totalDistance: cA.totalDistance,
            workoutEndDistance: cA.workoutEndDistance,
            maxSampleTime: cBRaw.maxSampleTime,
            horizonRunoffTime: cBRaw.horizonRunoffTime,
            totalElevationGain: cBRaw.totalElevationGain,
            minElevation: cBRaw.minElevation,
            maxElevation: cBRaw.maxElevation
        )
        XCTAssertEqual(cA.samples.count, cB.samples.count)
        XCTAssertEqual(cA.totalDistance.bitPattern, cB.totalDistance.bitPattern, "Swapped 37s fixture must share identical totalDistance bit pattern")
        XCTAssertEqual(cA.workoutEndDistance.bitPattern, cB.workoutEndDistance.bitPattern, "Swapped 37s fixture must share identical workoutEndDistance bit pattern")

        let probeT = 66.0
        let sA = cA.sample(atTime: probeT)
        let sB = cB.sample(atTime: probeT)
        func renderSwapped(_ r: MetalRideRenderer, _ c: Course, _ s: CourseSample) throws -> [UInt8] {
            let snap = RideRenderSnapshot(
                elapsed: probeT, distance: s.distance, physicalElevation: s.physicalElevation,
                grade: s.grade, speedMS: s.speed, targetWatts: 200, actualWatts: 200, ftp: 260,
                cadenceRPM: 88, zone: s.zone, style: .riverValley, isPaused: false, visualTime: 12.0,
                wildlifeDensities: .uniform(0.0), sectionMarkerStyle: .roadSign, ergControlMode: .strictERG, intensityBias: 1.0
            )
            let img = try XCTUnwrap(r.renderSnapshot(course: c, snapshot: snap, width: 320, height: 190))
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(img.tiffRepresentation)))
            var out: [UInt8] = []
            for y in stride(from: 20, to: 170, by: 15) {
                for x in stride(from: 20, to: 300, by: 15) {
                    if let col = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                        out.append(UInt8(max(0, min(255, Int(col.redComponent * 255.0)))))
                        out.append(UInt8(max(0, min(255, Int(col.greenComponent * 255.0)))))
                        out.append(UInt8(max(0, min(255, Int(col.blueComponent * 255.0)))))
                    }
                }
            }
            return out
        }
        let bytesA = try renderSwapped(renderer, cA, sA)
        let bytesB = try renderSwapped(renderer, cB, sB)
        let meanDiff = zip(bytesA, bytesB).map { abs(Int($0) - Int($1)) }.reduce(0, +) / max(1, bytesA.count)
        XCTAssertGreaterThan(meanDiff, 3, "renderSnapshot must invalidate cached adaptedCourse/signs when workout intervals change with identical UUID/distance")

        let freshRenderer = try XCTUnwrap(MetalRideRenderer(engine: nil))
        let freshBytesB = try renderSwapped(freshRenderer, cB, sB)
        let freshDiff = zip(bytesB, freshBytesB).map { abs(Int($0) - Int($1)) }.reduce(0, +) / max(1, bytesB.count)
        XCTAssertLessThanOrEqual(freshDiff, 1, "Reused renderer after interval swap must match a fresh renderer for the second course")
    }

    @MainActor
    func testRiderAppearanceColorsPersistenceMeshAndMetalRender() throws {
        let defaults = makeIsolatedDefaults()

        // 1. RiderColor clamping, NaN/Inf safety, hex formatting, and SwiftUI sRGB round-trip
        let extremeColor = RiderColor(red: 2.5, green: -0.4, blue: .nan)
            .clamped(fallback: RiderColor(red: 0.2, green: 0.3, blue: 0.4))
        XCTAssertEqual(extremeColor.red, 1.0, accuracy: 1e-6)
        XCTAssertEqual(extremeColor.green, 0.0, accuracy: 1e-6)
        XCTAssertEqual(extremeColor.blue, 0.4, accuracy: 1e-6)
        XCTAssertEqual(RiderColor(red: 1.0, green: 0.5, blue: 0.0).hexString, "#FF8000")
        let roundTripped = try XCTUnwrap(RiderColor(swiftUIColor: RiderColor(red: 0.24, green: 0.62, blue: 0.88).swiftUIColor))
        XCTAssertTrue(roundTripped.isClose(to: RiderColor(red: 0.24, green: 0.62, blue: 0.88), tolerance: 0.01))

        // 2. RiderAppearanceSettings Codable round-trip, partial JSON fallback, and clamping
        let custom = RiderAppearanceSettings(
            useCustomJerseyColor: true,
            jerseyColor: RiderColor(red: 0.92, green: 0.14, blue: 0.18),
            bibColor: RiderColor(red: 0.12, green: 0.24, blue: 0.68),
            sockColor: RiderColor(red: 0.14, green: 0.88, blue: 0.32),
            shoeColor: RiderColor(red: 0.96, green: 0.82, blue: 0.12),
            hairColor: RiderColor(red: 0.86, green: 0.64, blue: 0.22),
            skinColor: RiderColor(red: 0.34, green: 0.21, blue: 0.14)
        )
        let encoded = try JSONEncoder().encode(custom)
        let decoded = try JSONDecoder().decode(RiderAppearanceSettings.self, from: encoded)
        XCTAssertEqual(decoded, custom)

        // Partial JSON missing newer keys should decode safely to defaults
        let partialJSON = Data("{\"useCustomJerseyColor\":true}".utf8)
        let partialDecoded = try JSONDecoder().decode(RiderAppearanceSettings.self, from: partialJSON)
        XCTAssertTrue(partialDecoded.useCustomJerseyColor)
        XCTAssertEqual(partialDecoded.bibColor, RiderAppearanceSettings.defaultBibColor)
        XCTAssertEqual(partialDecoded.sockColor, RiderAppearanceSettings.defaultSockColor)
        XCTAssertEqual(partialDecoded.shoeColor, RiderAppearanceSettings.defaultShoeColor)
        XCTAssertEqual(partialDecoded.hairColor, RiderAppearanceSettings.defaultHairColor)
        XCTAssertEqual(partialDecoded.skinColor, RiderAppearanceSettings.defaultSkinColor)

        // 3. RiderMeshBuilder applies all 6 customizable colors to the expected rider vertices
        let pose = RiderAnimator.snapPose(cadenceRPM: 88, speedMS: 10.0, curvature: 0.0, powerFraction: 0.8)
        var verts: [RideVertex] = []
        RiderMeshBuilder.build(pose: pose, appearance: custom, into: &verts)

        func matchesColor(_ v: RideVertex, _ target: RiderColor, tol: Float = 0.02) -> Bool {
            abs(v.color.x - Float(target.red)) < tol &&
            abs(v.color.y - Float(target.green)) < tol &&
            abs(v.color.z - Float(target.blue)) < tol
        }

        // Jersey cloth gets custom jersey color while helmet dorsal stripe stays neutral (zone-colored)
        let jerseyCloth = verts.filter { $0.extra.w > 0.62 && $0.extra.w < 0.88 && $0.extra.z > 1.5 }
        let helmetStripe = verts.filter { $0.extra.w > 0.62 && $0.extra.w < 0.88 && $0.extra.z < 1.5 }
        XCTAssertTrue(jerseyCloth.contains(where: { matchesColor($0, custom.jerseyColor) }), "Jersey cloth must carry custom jerseyColor")
        XCTAssertTrue(helmetStripe.allSatisfy { abs($0.color.x - 0.95) < 0.02 && abs($0.color.y - 0.95) < 0.02 && abs($0.color.z - 0.95) < 0.02 }, "Helmet dorsal stripe must stay neutral for zone tinting")

        // Bibs (matBib = 0.10), Skin (matSkin = 0.25), Socks (matMatte = 0.00), Shoes (matGloss = 0.54, extra.y > 1.5), Hair (matMatte = 0.00)
        XCTAssertGreaterThan(verts.filter { $0.extra.w > 0.06 && $0.extra.w < 0.16 && matchesColor($0, custom.bibColor) }.count, 100, "Bib vertices must carry custom bibColor")
        XCTAssertGreaterThan(verts.filter { $0.extra.w > 0.16 && $0.extra.w < 0.34 && matchesColor($0, custom.skinColor) }.count, 100, "Skin vertices must carry custom skinColor")
        XCTAssertGreaterThan(verts.filter { $0.extra.w < 0.06 && matchesColor($0, custom.sockColor) }.count, 30, "Sock vertices must carry custom sockColor")
        let shoeVerts = verts.filter { $0.extra.w > 0.46 && $0.extra.w < 0.62 && matchesColor($0, custom.shoeColor) }
        XCTAssertGreaterThan(shoeVerts.count, 30, "Shoe vertices must carry custom shoeColor")
        XCTAssertTrue(shoeVerts.allSatisfy { $0.extra.y > 1.5 }, "Shoe upper vertices must bypass the carbon-frame luminance threshold")
        XCTAssertGreaterThan(verts.filter { $0.extra.w < 0.06 && matchesColor($0, custom.hairColor) }.count, 30, "Hair vertices must carry custom hairColor")

        // Verify preview sleeve color sampling follows sleeveMode (solid pink only in .solidColor; photo shoulders in .fromShoulders)
        let srgb = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let sw = 64, sh = 64
        var splitRGBA = [UInt8](repeating: 255, count: sw * sh * 4)
        for y in 0..<sh {
            for x in 0..<sw {
                let idx = (y * sw + x) * 4
                if x < sw / 2 {
                    splitRGBA[idx] = 235; splitRGBA[idx + 1] = 30; splitRGBA[idx + 2] = 30 // Red left shoulder
                } else {
                    splitRGBA[idx] = 30; splitRGBA[idx + 1] = 225; splitRGBA[idx + 2] = 40 // Green right shoulder
                }
            }
        }
        let splitProv = try XCTUnwrap(CGDataProvider(data: Data(splitRGBA) as CFData))
        let splitCG = try XCTUnwrap(CGImage(
            width: sw, height: sh, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: sw * 4, space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: splitProv, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ))
        var previewSettings = CustomJerseySettings(
            isEnabled: true,
            sleeveMode: .solidColor,
            sleeveRed: 0.92, sleeveGreen: 0.25, sleeveBlue: 0.65
        )
        let solidSleeves = CustomJerseyTextureBuilder.samplePreviewSleeveColors(source: splitCG, settings: previewSettings)
        XCTAssertTrue(solidSleeves.left.isClose(to: RiderColor(red: 0.92, green: 0.25, blue: 0.65), tolerance: 0.02))
        XCTAssertTrue(solidSleeves.right.isClose(to: RiderColor(red: 0.92, green: 0.25, blue: 0.65), tolerance: 0.02))
        previewSettings.sleeveMode = .fromShoulders
        let shoulderSleeves = CustomJerseyTextureBuilder.samplePreviewSleeveColors(source: splitCG, settings: previewSettings)
        XCTAssertGreaterThan(shoulderSleeves.left.red, 0.75, "fromShoulders left preview sleeve must sample photo left shoulder (red), not stale solid pink")
        XCTAssertLessThan(shoulderSleeves.left.blue, 0.25)
        XCTAssertGreaterThan(shoulderSleeves.right.green, 0.75, "fromShoulders right preview sleeve must sample photo right shoulder (green)")
        XCTAssertLessThan(shoulderSleeves.right.red, 0.25)

        // 4. Hermetic RideEngine clamping, UserDefaults persistence, and snapshot forwarding
        let engine = makeIsolatedEngine(workout: .arcadeShowcase, userDefaults: defaults)
        var dirty = custom
        dirty.sockColor = RiderColor(red: 5.0, green: -1.0, blue: 0.5)
        engine.riderAppearance = dirty
        XCTAssertEqual(engine.riderAppearance.sockColor.red, 1.0, accuracy: 1e-6)
        XCTAssertEqual(engine.riderAppearance.sockColor.green, 0.0, accuracy: 1e-6)
        XCTAssertEqual(engine.makeRenderSnapshot(frameDelta: 0.016).riderAppearance, engine.riderAppearance)

        let savedData = try XCTUnwrap(defaults.data(forKey: "ride.riderAppearanceSettings"))
        let reloaded = try JSONDecoder().decode(RiderAppearanceSettings.self, from: savedData)
        XCTAssertEqual(reloaded, engine.riderAppearance)

        // Fresh engine reloads persisted riderAppearance from UserDefaults
        let engine2 = makeIsolatedEngine(workout: .arcadeShowcase, userDefaults: defaults)
        XCTAssertEqual(engine2.riderAppearance, engine.riderAppearance)

        // 5. End-to-end Metal GPU render verification at 640x380: each of the 6 customizable colors changes multiple pixels!
        guard MTLCreateSystemDefaultDevice() != nil else {
            throw XCTSkip("No Metal GPU available in this environment")
        }
        let renderer = try XCTUnwrap(MetalRideRenderer(loadCustomAssets: false))
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let sample = course.sample(atTime: 60.0)
        let renderW = 640
        let renderH = 380
        let baseSnap = RideRenderSnapshot(
            elapsed: 60.0, distance: sample.distance, physicalElevation: sample.physicalElevation,
            grade: sample.grade, speedMS: sample.speed, targetWatts: 180, actualWatts: 180, ftp: 250,
            cadenceRPM: 88, zone: .endurance, style: .alpineHigh, isPaused: false, visualTime: 12.0,
            wildlifeDensities: .uniform(0.0), customJerseyEnabled: false, riderAppearance: .default
        )

        // Going through NSColor is slow, and most pixels repeat a color already seen: convert each distinct color once.
        var convertedColors: [UInt32: (UInt8, UInt8, UInt8)] = [:]
        func bitmapPixels(_ image: NSImage) throws -> [UInt8] {
            let rep = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
            let bytes = try XCTUnwrap(rep.bitmapData)
            XCTAssertEqual([rep.bitsPerSample, rep.samplesPerPixel], [8, 4])
            var out = [UInt8](repeating: 0, count: rep.pixelsWide * rep.pixelsHigh * 3)
            var idx = 0
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    let p = y * rep.bytesPerRow + x * 4
                    let key = UInt32(bytes[p]) << 24 | UInt32(bytes[p + 1]) << 16 | UInt32(bytes[p + 2]) << 8 | UInt32(bytes[p + 3])
                    if convertedColors[key] == nil, let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB) {
                        func byte(_ v: CGFloat) -> UInt8 { UInt8(max(0, min(255, Int((v * 255.0).rounded())))) }
                        convertedColors[key] = (byte(c.redComponent), byte(c.greenComponent), byte(c.blueComponent))
                    }
                    if let color = convertedColors[key] { (out[idx], out[idx + 1], out[idx + 2]) = color }
                    idx += 3
                }
            }
            return out
        }

        func changedPixelCount(_ a: [UInt8], _ b: [UInt8], threshold: Int = 18) -> Int {
            var count = 0
            for i in stride(from: 0, to: min(a.count, b.count), by: 3) {
                let d = abs(Int(a[i]) - Int(b[i])) + abs(Int(a[i + 1]) - Int(b[i + 1])) + abs(Int(a[i + 2]) - Int(b[i + 2]))
                if d >= threshold { count += 1 }
            }
            return count
        }

        let basePixels = try bitmapPixels(try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: baseSnap, width: renderW, height: renderH)))

        let variants: [(String, Int, (inout RiderAppearanceSettings) -> Void)] = [
            ("Solid Jersey", 100, { $0.useCustomJerseyColor = true; $0.jerseyColor = RiderColor(red: 0.94, green: 0.14, blue: 0.16) }),
            ("Bibs",         60,  { $0.bibColor = RiderColor(red: 0.90, green: 0.18, blue: 0.20) }),
            ("Socks",        15,  { $0.sockColor = RiderColor(red: 0.92, green: 0.12, blue: 0.56) }),
            ("Shoes",        8,   { $0.shoeColor = RiderColor(red: 0.10, green: 0.10, blue: 0.12) }),
            ("Hair",         10,  { $0.hairColor = RiderColor(red: 0.96, green: 0.88, blue: 0.20) }),
            ("Skin",         60,  { $0.skinColor = RiderColor(red: 0.26, green: 0.16, blue: 0.11) })
        ]
        for (name, minPixels, mutate) in variants {
            var snap = baseSnap
            mutate(&snap.riderAppearance)
            let px = try bitmapPixels(try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snap, width: renderW, height: renderH)))
            let diffCount = changedPixelCount(basePixels, px)
            XCTAssertGreaterThanOrEqual(diffCount, minPixels, "Changing \(name) color must visibly change at least \(minPixels) pixels (got \(diffCount))")
        }

        // 6. Derive exact jersey cloth mask from contrasting solid red vs solid blue renders (same zone!),
        //    then verify: (a) solid red stays red across power zones, and (b) custom photo overrides solid color.
        var snapSolidRed = baseSnap
        snapSolidRed.zone = .recovery
        snapSolidRed.riderAppearance.useCustomJerseyColor = true
        snapSolidRed.riderAppearance.jerseyColor = RiderColor(red: 0.90, green: 0.12, blue: 0.14)

        var snapSolidBlue = snapSolidRed
        snapSolidBlue.riderAppearance.jerseyColor = RiderColor(red: 0.12, green: 0.22, blue: 0.92)

        let pxRedZ1  = try bitmapPixels(try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapSolidRed, width: renderW, height: renderH)))
        let pxBlueZ1 = try bitmapPixels(try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapSolidBlue, width: renderW, height: renderH)))

        var jerseyMaskIndices: [Int] = []
        for i in stride(from: 0, to: pxRedZ1.count, by: 3) {
            let rDiff = Int(pxRedZ1[i]) - Int(pxBlueZ1[i])
            let bDiff = Int(pxBlueZ1[i + 2]) - Int(pxRedZ1[i + 2])
            if rDiff > 45 && bDiff > 45 {
                jerseyMaskIndices.append(i)
            }
        }
        XCTAssertGreaterThan(jerseyMaskIndices.count, 100, "Contrasting solid red vs blue jerseys must isolate a clean jersey cloth pixel mask")

        // (a) Solid red jersey stays invariant across power zones (.recovery vs .vo2Max)
        var snapSolidRedZ5 = snapSolidRed
        snapSolidRedZ5.zone = .vo2Max
        let pxRedZ5 = try bitmapPixels(try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapSolidRedZ5, width: renderW, height: renderH)))
        var zoneDriftSum = 0
        var redDominantOnMask = 0
        for i in jerseyMaskIndices {
            zoneDriftSum += abs(Int(pxRedZ1[i]) - Int(pxRedZ5[i]))
                + abs(Int(pxRedZ1[i + 1]) - Int(pxRedZ5[i + 1]))
                + abs(Int(pxRedZ1[i + 2]) - Int(pxRedZ5[i + 2]))
            if Int(pxRedZ5[i]) > Int(pxRedZ5[i + 2]) + 40 {
                redDominantOnMask += 1
            }
        }
        let meanZoneDrift = Double(zoneDriftSum) / Double(jerseyMaskIndices.count * 3)
        XCTAssertLessThan(meanZoneDrift, 4.0, "Solid jersey cloth pixels must stay invariant across power zones")
        XCTAssertGreaterThan(Double(redDominantOnMask) / Double(jerseyMaskIndices.count), 0.90, "Solid red jersey mask must remain strongly red in VO2 Max zone")

        // (b) Custom jersey photo takes precedence over solid jersey color when both are enabled
        let greenRGBA = [UInt8](repeating: 0, count: 64 * 64 * 4)
        var mutableGreen = greenRGBA
        for i in stride(from: 0, to: mutableGreen.count, by: 4) {
            mutableGreen[i] = 25; mutableGreen[i + 1] = 235; mutableGreen[i + 2] = 35; mutableGreen[i + 3] = 255
        }
        let greenProv = try XCTUnwrap(CGDataProvider(data: Data(mutableGreen) as CFData))
        let greenCG = try XCTUnwrap(CGImage(
            width: 64, height: 64, bitsPerComponent: 8, bitsPerPixel: 32,
            bytesPerRow: 64 * 4, space: srgb,
            bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue),
            provider: greenProv, decode: nil, shouldInterpolate: true, intent: .defaultIntent
        ))
        let greenPhotoSettings = CustomJerseySettings(isEnabled: true, sleeveMode: .fromShoulders)
        renderer.setCustomJerseyImage(greenCG, settings: greenPhotoSettings)

        var snapPhotoOverSolid = snapSolidRed
        snapPhotoOverSolid.customJerseyEnabled = true
        let pxPhoto = try bitmapPixels(try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapPhotoOverSolid, width: renderW, height: renderH)))
        var greenDominantOnMask = 0
        for i in jerseyMaskIndices {
            if Int(pxPhoto[i + 1]) > Int(pxPhoto[i]) + 40 {
                greenDominantOnMask += 1
            }
        }
        XCTAssertGreaterThan(Double(greenDominantOnMask) / Double(jerseyMaskIndices.count), 0.85, "Custom jersey photo must override solid jersey color on jersey cloth pixels")

        // (c) Offscreen TAA resets history cleanly when toggling customJerseyEnabled with constant riderAppearance
        _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapPhotoOverSolid, width: 320, height: 180, enableTAA: true))
        let resetsAfterPhotoOn = renderer.taaResetCount
        _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapSolidRed, width: 320, height: 180, enableTAA: true))
        XCTAssertGreaterThan(renderer.taaResetCount, resetsAfterPhotoOn, "Toggling customJerseyEnabled off must reset TAA history")
        let resetsAfterPhotoOff = renderer.taaResetCount
        _ = try XCTUnwrap(renderer.renderSnapshot(course: course, snapshot: snapPhotoOverSolid, width: 320, height: 180, enableTAA: true))
        XCTAssertGreaterThan(renderer.taaResetCount, resetsAfterPhotoOff, "Toggling customJerseyEnabled back on must reset TAA history")
    }

    @MainActor
    func testColorPanelPositionerPlacesPickerNearSettingsWindow() {
        let panelSize = CGSize(width: 240, height: 400)
        let screen = CGRect(x: 0, y: 40, width: 1440, height: 835) // 40pt Dock at bottom, 25pt menu bar at top

        // 1. Centered 880x610 Settings window: .leading places panel 12pt left of window, vertically centered
        let centeredSettings = CGRect(x: 280, y: 150, width: 880, height: 610)
        let leadingOrigin = ColorPanelPositioner.targetOrigin(
            panelSize: panelSize,
            anchorFrame: centeredSettings,
            visibleFrame: screen,
            preferredSide: .leading,
            gap: 12
        )
        XCTAssertEqual(leadingOrigin.x, 28, accuracy: 1.0, "Panel should sit 12pt left of the Settings window (280 - 12 - 240 = 28)")
        XCTAssertEqual(leadingOrigin.y, 255, accuracy: 1.0, "Panel should center vertically with the Settings window (455 - 200 = 255)")

        // 2. Settings window near left edge: .leading falls back to 12pt right of window
        let leftEdgeSettings = CGRect(x: 20, y: 150, width: 880, height: 610)
        let rightFallback = ColorPanelPositioner.targetOrigin(
            panelSize: panelSize,
            anchorFrame: leftEdgeSettings,
            visibleFrame: screen,
            preferredSide: .leading,
            gap: 12
        )
        XCTAssertEqual(rightFallback.x, 912, accuracy: 1.0, "Panel should fall back to 12pt right of the window when left side lacks room")

        // 3. Tight screen where neither exterior side fits: .leading tucks inside trailing edge so left-column swatches stay uncovered
        let tightScreen = CGRect(x: 0, y: 0, width: 1000, height: 700)
        let tightSettings = CGRect(x: 60, y: 45, width: 880, height: 610)
        let tuckedRight = ColorPanelPositioner.targetOrigin(
            panelSize: panelSize,
            anchorFrame: tightSettings,
            visibleFrame: tightScreen,
            preferredSide: .leading,
            gap: 12
        )
        XCTAssertEqual(tuckedRight.x, 688, accuracy: 1.0, "Fallback on tight screen should tuck inside right edge (940 - 240 - 12 = 688)")
        XCTAssertGreaterThanOrEqual(tuckedRight.x, tightScreen.minX)
        XCTAssertLessThanOrEqual(tuckedRight.x + panelSize.width, tightScreen.maxX)

        // 4. .trailing prefers right of editor window, and tucks inside leading edge on tight screen
        let editorFrame = CGRect(x: 370, y: 190, width: 700, height: 520)
        let trailingOrigin = ColorPanelPositioner.targetOrigin(
            panelSize: panelSize,
            anchorFrame: editorFrame,
            visibleFrame: screen,
            preferredSide: .trailing,
            gap: 12
        )
        XCTAssertEqual(trailingOrigin.x, 1082, accuracy: 1.0, "Trailing preference should sit 12pt right of the editor window")

        let tuckedLeft = ColorPanelPositioner.targetOrigin(
            panelSize: panelSize,
            anchorFrame: tightSettings,
            visibleFrame: tightScreen,
            preferredSide: .trailing,
            gap: 12
        )
        XCTAssertEqual(tuckedLeft.x, 72, accuracy: 1.0, "Trailing fallback on tight screen should tuck inside left edge (60 + 12 = 72)")

        // 5. Vertical clamping respects non-zero visibleFrame (Dock/menu bar) on secondary display
        let secondaryScreen = CGRect(x: 1440, y: 60, width: 1440, height: 800)
        let lowAnchor = CGRect(x: 1720, y: 40, width: 880, height: 200)
        let clampedLow = ColorPanelPositioner.targetOrigin(
            panelSize: panelSize,
            anchorFrame: lowAnchor,
            visibleFrame: secondaryScreen,
            preferredSide: .leading,
            gap: 12
        )
        XCTAssertEqual(clampedLow.x, 1468, accuracy: 1.0)
        XCTAssertEqual(clampedLow.y, 60, accuracy: 1.0, "Vertical origin must clamp to visibleFrame.minY")

        // 6. Real AppKit runtime regression: factory must instantiate AnchoredColorWell (not plain NSColorWell),
        //    performClick must position NSColorPanel near the host window (not bottom-left), and dismantling a
        //    deactivated well's host window must hide the panel so reopening at a new window position re-anchors it.
        let panelWasVisible = NSColorPanel.sharedColorPanelExists && NSColorPanel.shared.isVisible
        let savedPanelFrame = NSColorPanel.sharedColorPanelExists ? NSColorPanel.shared.frame : nil
        defer {
            if NSColorPanel.sharedColorPanelExists {
                if let savedPanelFrame {
                    NSColorPanel.shared.setFrame(savedPanelFrame, display: false)
                }
                if !panelWasVisible {
                    NSColorPanel.shared.orderOut(nil)
                }
            }
        }

        if let mainScreen = NSScreen.main {
            let vf = mainScreen.visibleFrame
            if NSColorPanel.sharedColorPanelExists {
                NSColorPanel.shared.orderOut(nil)
                NSColorPanel.shared.setFrameOrigin(CGPoint(x: vf.minX, y: vf.minY))
            }

            let well1 = PositionedColorWell.makeConfiguredWell(
                selection: RiderAppearanceSettings.defaultJerseyColor,
                preferredSide: .leading,
                accessibilityLabel: "Jersey color",
                helpText: "Pick jersey color"
            )
            XCTAssertTrue(type(of: well1) == AnchoredColorWell.self, "Must instantiate AnchoredColorWell subclass, not base NSColorWell")
            XCTAssertEqual(well1.colorWellStyle, .default)
            XCTAssertFalse(well1.supportsAlpha)

            let win1Frame = CGRect(
                x: vf.minX + max(280, (vf.width - 520) * 0.5),
                y: vf.minY + max(120, (vf.height - 360) * 0.5),
                width: 520,
                height: 360
            )
            let win1 = NSWindow(contentRect: win1Frame, styleMask: [.titled], backing: .buffered, defer: false)
            win1.isReleasedWhenClosed = false
            well1.frame = NSRect(x: 20, y: 20, width: 38, height: 22)
            win1.contentView?.addSubview(well1)

            // Trigger activation through AppKit's real click path (performClick invokes _setActive: directly on macOS 26)
            well1.performClick(nil)
            let panel = NSColorPanel.shared
            XCTAssertTrue(panel.isVisible, "Clicking AnchoredColorWell must show NSColorPanel")
            let expected1 = ColorPanelPositioner.targetOrigin(
                panelSize: panel.frame.size,
                anchorFrame: win1.frame,
                visibleFrame: (win1.screen ?? mainScreen).visibleFrame,
                preferredSide: .leading
            )
            XCTAssertEqual(panel.frame.origin.x, expected1.x, accuracy: 2.0, "Panel X must open beside Settings window, not at bottom-left")
            XCTAssertEqual(panel.frame.origin.y, expected1.y, accuracy: 2.0, "Panel Y must align with Settings window")

            // Deactivate well (simulating clicking the well again before closing Settings), then dismantle well/window
            well1.deactivate()
            XCTAssertFalse(well1.isActive)
            well1.teardownForRemoval()
            well1.removeFromSuperview()
            win1.orderOut(nil)
            XCTAssertFalse(panel.isVisible, "Dismissing the Settings window must hide its owned color panel even if the well was deactivated")

            // Reopen in a moved window: panel must re-anchor to the new window's position
            let well2 = PositionedColorWell.makeConfiguredWell(
                selection: RiderAppearanceSettings.defaultBibColor,
                preferredSide: .trailing,
                accessibilityLabel: "Bibs color",
                helpText: "Pick bibs color"
            )
            let win2Frame = CGRect(
                x: vf.minX + 60,
                y: vf.minY + max(80, (vf.height - 360) * 0.3),
                width: 520,
                height: 360
            )
            let win2 = NSWindow(contentRect: win2Frame, styleMask: [.titled], backing: .buffered, defer: false)
            win2.isReleasedWhenClosed = false
            well2.frame = NSRect(x: 20, y: 20, width: 38, height: 22)
            win2.contentView?.addSubview(well2)

            well2.performClick(nil)
            XCTAssertTrue(panel.isVisible)
            let expected2 = ColorPanelPositioner.targetOrigin(
                panelSize: panel.frame.size,
                anchorFrame: win2.frame,
                visibleFrame: (win2.screen ?? mainScreen).visibleFrame,
                preferredSide: .trailing
            )
            XCTAssertEqual(panel.frame.origin.x, expected2.x, accuracy: 2.0, "Reopened panel must track the moved window's frame")
            XCTAssertEqual(panel.frame.origin.y, expected2.y, accuracy: 2.0)

            // Multi-well Shift-click case: closing owned panel via teardown of one active well must also deactivate
            // any simultaneously active sibling well so the next click reopens the panel cleanly.
            let siblingWell = PositionedColorWell.makeConfiguredWell(
                selection: RiderAppearanceSettings.defaultSockColor,
                preferredSide: .trailing,
                accessibilityLabel: "Socks color",
                helpText: "Pick socks color"
            )
            siblingWell.frame = NSRect(x: 70, y: 20, width: 38, height: 22)
            win2.contentView?.addSubview(siblingWell)
            siblingWell.activate(false)
            XCTAssertTrue(well2.isActive && siblingWell.isActive)

            well2.teardownForRemoval()
            well2.removeFromSuperview()
            XCTAssertFalse(panel.isVisible)
            XCTAssertFalse(siblingWell.isActive, "Closing the panel must deactivate simultaneously active sibling wells")

            siblingWell.performClick(nil)
            XCTAssertTrue(panel.isVisible, "Next click on sibling well must reopen the color panel")
            siblingWell.teardownForRemoval()
            siblingWell.removeFromSuperview()
            win2.orderOut(nil)
            XCTAssertFalse(panel.isVisible)
        }
    }

    @MainActor
    func testSetupSheetSizeCovers80PercentOfHostWindow() {
        // Default 1280x800 app window -> 80% = 1024x640
        let defaultSize = SetupSheetView.sheetSize(forHostSize: CGSize(width: 1280, height: 800))
        XCTAssertEqual(defaultSize.width, 1024, accuracy: 1.0)
        XCTAssertEqual(defaultSize.height, 640, accuracy: 1.0)

        // Larger 1728x1080 full-screen app window -> 80% = 1382x864
        let largeSize = SetupSheetView.sheetSize(forHostSize: CGSize(width: 1728, height: 1080))
        XCTAssertEqual(largeSize.width, 1382, accuracy: 1.0)
        XCTAssertEqual(largeSize.height, 864, accuracy: 1.0)

        // Minimum 960x620 app window -> usable floor (820x560) keeps Quick Entry unclipped while staying inside host bounds
        let minSize = SetupSheetView.sheetSize(forHostSize: CGSize(width: 960, height: 620))
        XCTAssertEqual(minSize.width, 820, accuracy: 1.0)
        XCTAssertEqual(minSize.height, 560, accuracy: 1.0)
        XCTAssertLessThan(minSize.width, 960)
        XCTAssertLessThan(minSize.height, 620)

        // Degenerate/non-finite host size falls back safely to 80% of default 1280x800
        let fallbackSize = SetupSheetView.sheetSize(forHostSize: CGSize(width: 0, height: CGFloat.nan))
        XCTAssertEqual(fallbackSize.width, 1024, accuracy: 1.0)
        XCTAssertEqual(fallbackSize.height, 640, accuracy: 1.0)
    }

    @MainActor
    func testTrainerModePersistenceAndRememberedTrainerOnboarding() throws {
        XCTAssertEqual(TrainerMode.bluetooth.rawValue, "Bluetooth Trainer")
        XCTAssertEqual(TrainerMode(storageKey: "Wahoo KICKR (BLE)"), .bluetooth)
        XCTAssertEqual(TrainerMode(storageKey: "bluetooth"), .bluetooth)
        XCTAssertEqual(TrainerMode(storageKey: "simulator"), .simulator)

        let suiteName = "com.ride.tests.trainer-mode.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 1. Fresh install with no remembered trainer defaults to Desk Simulator
        let freshTrainer = BluetoothFTMSTrainer(userDefaults: defaults)
        let engine1 = makeIsolatedEngine(
            workout: .arcadeShowcase,
            bluetoothTrainer: freshTrainer,
            startPlaying: false,
            persistTrainerMode: true,
            userDefaults: defaults
        )
        XCTAssertEqual(engine1.trainerMode, .simulator)

        // 2. Switching to Bluetooth Trainer persists across launches and starts paused waiting to pedal
        engine1.trainerMode = .bluetooth
        XCTAssertEqual(defaults.string(forKey: RideEngine.trainerModeDefaultsKey), "bluetooth")

        let engine2 = makeIsolatedEngine(
            workout: .arcadeShowcase,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: true,
            persistTrainerMode: true,
            userDefaults: defaults
        )
        XCTAssertEqual(engine2.trainerMode, .bluetooth)
        XCTAssertTrue(engine2.isWaitingToStart, "Restored Bluetooth session should wait for pedaling on launch")
        XCTAssertFalse(engine2.isPlaying)

        // 3. Explicit Simulator choice overrides even a remembered trainer
        let rememberedSuite = "com.ride.tests.remembered-trainer.\(UUID().uuidString)"
        let rememberedDefaults = try XCTUnwrap(UserDefaults(suiteName: rememberedSuite))
        defer { rememberedDefaults.removePersistentDomain(forName: rememberedSuite) }
        rememberedDefaults.set(UUID().uuidString, forKey: "ride.ble.lastTrainerID")
        rememberedDefaults.set("Tacx NEO 2T", forKey: "ride.ble.lastTrainerName")

        let autoBleEngine = makeIsolatedEngine(
            workout: .arcadeShowcase,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: rememberedDefaults),
            startPlaying: false,
            persistTrainerMode: true,
            userDefaults: rememberedDefaults
        )
        XCTAssertEqual(autoBleEngine.trainerMode, .bluetooth, "Remembered trainer with no saved mode should default to Bluetooth")

        autoBleEngine.trainerMode = .simulator
        let explicitSimEngine = makeIsolatedEngine(
            workout: .arcadeShowcase,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: rememberedDefaults),
            startPlaying: false,
            persistTrainerMode: true,
            userDefaults: rememberedDefaults
        )
        XCTAssertEqual(explicitSimEngine.trainerMode, .simulator)

        // 4. persistTrainerMode: false must remain hermetic in Simulator even if defaults hold "bluetooth"
        let hermeticEngine = makeIsolatedEngine(
            workout: .arcadeShowcase,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: false,
            persistTrainerMode: false,
            userDefaults: defaults
        )
        XCTAssertEqual(hermeticEngine.trainerMode, .simulator)

        // 5. Legacy "Wahoo KICKR (BLE)" stored value migrates cleanly to "bluetooth" on init
        let legacySuite = "com.ride.tests.legacy-trainer.\(UUID().uuidString)"
        let legacyDefaults = try XCTUnwrap(UserDefaults(suiteName: legacySuite))
        defer { legacyDefaults.removePersistentDomain(forName: legacySuite) }
        legacyDefaults.set("Wahoo KICKR (BLE)", forKey: RideEngine.trainerModeDefaultsKey)
        let migratedEngine = makeIsolatedEngine(
            workout: .arcadeShowcase,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: legacyDefaults),
            startPlaying: false,
            persistTrainerMode: true,
            userDefaults: legacyDefaults
        )
        XCTAssertEqual(migratedEngine.trainerMode, .bluetooth)
        XCTAssertEqual(legacyDefaults.string(forKey: RideEngine.trainerModeDefaultsKey), "bluetooth")
    }

    @MainActor
    func testLiveBluetoothLocksPlaybackSpeedAt1x() throws {
        let suiteName = "com.ride.tests.ble-speed.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let engine = makeIsolatedEngine(
            workout: .arcadeShowcase,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: true,
            userDefaults: defaults
        )
        engine.cyclePlaybackSpeed()
        XCTAssertEqual(engine.playbackSpeed, 4.0)
        XCTAssertEqual(engine.effectivePlaybackSpeed, 4.0)

        engine.trainerMode = .bluetooth
        XCTAssertEqual(engine.playbackSpeed, 1.0, "Switching to Bluetooth must reset preview speed to 1x")
        XCTAssertEqual(engine.effectivePlaybackSpeed, 1.0)

        engine.cyclePlaybackSpeed()
        XCTAssertEqual(engine.playbackSpeed, 1.0, "cyclePlaybackSpeed must be a no-op in Bluetooth mode")

        engine.playbackSpeed = 12.0
        XCTAssertEqual(engine.playbackSpeed, 1.0, "Direct playbackSpeed mutation must stay clamped to 1x in Bluetooth mode")

        let now = Date()
        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 200, cadenceRPM: 90, heartRateBPM: 140, timestamp: now))
        engine.advanceClock(dt: 1.0, now: now.addingTimeInterval(1.0))
        XCTAssertLessThanOrEqual(engine.elapsed, 1.05, "Live Bluetooth ride elapsed time must never advance faster than real time")
    }

    @MainActor
    func testTargetCadenceAndIntervalAudioCues() throws {
        let suiteName = "com.ride.tests.audio-cues.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workout = Workout(
            name: "Cue Test",
            subtitle: "3 short intervals with cadence targets",
            category: "Intervals",
            intervals: [
                WorkoutInterval(name: "Warmup", duration: 10, startPowerFraction: 0.60, targetCadence: 85),
                WorkoutInterval(name: "Surge", duration: 10, startPowerFraction: 1.05, targetCadence: 95),
                WorkoutInterval(name: "Cool Down", duration: 10, startPowerFraction: 0.50, targetCadence: nil)
            ]
        )

        var cues: [IntervalAudioCue] = []
        let engine = makeIsolatedEngine(
            workout: workout,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: true,
            userDefaults: defaults,
            audioCueHandler: { cues.append($0) }
        )
        engine.ergControlMode = .strictERG
        engine.continueAfterWorkout = false
        XCTAssertEqual(engine.currentTargetCadence, 85)

        var t = Date()
        var sawSurgeCadence = false
        var sawCooldownNilCadence = false
        for _ in 0..<62 {
            t = t.addingTimeInterval(0.5)
            engine.advanceClock(dt: 0.5, now: t)
            if engine.currentIntervalIndex == 1 && engine.currentTargetCadence == 95 {
                sawSurgeCadence = true
            }
            if engine.currentIntervalIndex == 2 && !engine.isExtendedRide && engine.currentTargetCadence == nil {
                sawCooldownNilCadence = true
            }
        }

        XCTAssertTrue(sawSurgeCadence)
        XCTAssertTrue(sawCooldownNilCadence)
        XCTAssertEqual(cues, [
            .countdown(secondsRemaining: 3),
            .countdown(secondsRemaining: 2),
            .countdown(secondsRemaining: 1),
            .intervalStart(isHarder: true),
            .countdown(secondsRemaining: 3),
            .countdown(secondsRemaining: 2),
            .countdown(secondsRemaining: 1),
            .intervalStart(isHarder: false),
            .countdown(secondsRemaining: 3),
            .countdown(secondsRemaining: 2),
            .countdown(secondsRemaining: 1),
            .workoutComplete
        ])

        // Seeking & paused ticks must not emit cues, and disabling audio cues or fast-forwarding at 4x must stay silent
        cues.removeAll()
        engine.selectWorkout(workout, startPlaying: true)
        engine.seek(to: 15.0)
        XCTAssertTrue(cues.isEmpty)

        engine.seek(to: 7.5)
        engine.pause()
        engine.advanceClock(dt: 1.0, now: t.addingTimeInterval(0.5))
        XCTAssertTrue(cues.isEmpty, "Paused ticks must not emit countdown cues")

        engine.intervalAudioCuesEnabled = false
        engine.togglePlayPause()
        engine.advanceClock(dt: 1.0, now: t.addingTimeInterval(1.0))
        engine.advanceClock(dt: 2.0, now: t.addingTimeInterval(3.0))
        XCTAssertTrue(cues.isEmpty, "Disabled audio cues must not fire")

        // Verify audio-cue preference persists across relaunch
        let restoredAudioEngine = makeIsolatedEngine(
            workout: workout,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: false,
            userDefaults: defaults
        )
        XCTAssertFalse(restoredAudioEngine.intervalAudioCuesEnabled)

        engine.intervalAudioCuesEnabled = true
        engine.playbackSpeed = 4.0
        engine.seek(to: 6.0)
        engine.advanceClock(dt: 1.5, now: t.addingTimeInterval(4.5))
        XCTAssertTrue(cues.isEmpty, "Fast-forward desk previews must not emit audio cues")

        // Soft-ERG variable-power drop mid-countdown must never repeat countdown second 3
        cues.removeAll()
        engine.playbackSpeed = 1.0
        engine.ergControlMode = .softERG
        engine.ftp = 260
        engine.selectWorkout(
            Workout(
                name: "SoftERG Countdown",
                subtitle: "",
                category: "Intervals",
                intervals: [
                    WorkoutInterval(name: "Threshold", duration: 10, startPowerFraction: 1.0),
                    WorkoutInterval(name: "Recovery", duration: 10, startPowerFraction: 0.5)
                ]
            ),
            startPlaying: true
        )
        var softT = Date()
        for step in 0..<320 {
            let watts: Double = step < 142 ? 260 : 120
            engine.snapSimulatedTelemetryToTarget(cadenceOverride: 90, wattsOverride: watts)
            softT = softT.addingTimeInterval(0.05)
            engine.advanceClock(dt: 0.05, now: softT)
            if engine.currentIntervalIndex == 1 { break }
        }
        let countdownThrees = cues.filter { $0 == .countdown(secondsRemaining: 3) }
        XCTAssertEqual(countdownThrees.count, 1, "Soft-ERG power drop mid-countdown must not repeat countdown 3")

        // Synthesized WAV buffer sanity check
        let wav = IntervalAudioCuePlayer.synthesizeWAV(notes: [(frequency: 660, duration: 0.08, amplitude: 0.25)])
        XCTAssertGreaterThan(wav.count, 44)
        XCTAssertEqual(String(data: wav.subdata(in: 0..<4), encoding: .ascii), "RIFF")
        XCTAssertEqual(String(data: wav.subdata(in: 8..<12), encoding: .ascii), "WAVE")
    }

    @MainActor
    func testIntervalAudioVolumeClampingPersistenceAndPlayback() throws {
        // 1. Clamping, 1% quantization idempotency, and perceptual playback gain curve
        XCTAssertEqual(IntervalAudioCuePlayer.defaultVolume, 0.50, accuracy: 1e-9)
        XCTAssertEqual(IntervalAudioCuePlayer.clampedVolume(-0.4), 0.0, accuracy: 1e-9)
        XCTAssertEqual(IntervalAudioCuePlayer.clampedVolume(1.8), 1.0, accuracy: 1e-9)
        XCTAssertEqual(IntervalAudioCuePlayer.clampedVolume(.nan), IntervalAudioCuePlayer.defaultVolume, accuracy: 1e-9)
        XCTAssertEqual(IntervalAudioCuePlayer.clampedVolume(.infinity), IntervalAudioCuePlayer.defaultVolume, accuracy: 1e-9)
        XCTAssertEqual(IntervalAudioCuePlayer.clampedVolume(-.infinity), IntervalAudioCuePlayer.defaultVolume, accuracy: 1e-9)
        XCTAssertEqual(IntervalAudioCuePlayer.clampedVolume(0.334), 0.33, accuracy: 1e-9)
        XCTAssertEqual(IntervalAudioCuePlayer.clampedVolume(0.336), 0.34, accuracy: 1e-9)

        for pct in 0...100 {
            let v = Double(pct) / 100.0
            XCTAssertEqual(IntervalAudioCuePlayer.clampedVolume(v), v, "1% quantized volume \(pct)% must be idempotent")
        }

        let g0 = IntervalAudioCuePlayer.playbackGain(for: 0.0)
        let g25 = IntervalAudioCuePlayer.playbackGain(for: 0.25)
        let g50 = IntervalAudioCuePlayer.playbackGain(for: 0.50)
        let g75 = IntervalAudioCuePlayer.playbackGain(for: 0.75)
        let g100 = IntervalAudioCuePlayer.playbackGain(for: 1.0)
        XCTAssertEqual(g0, 0.0, accuracy: 1e-6)
        XCTAssertEqual(g50, Float(pow(0.5, 1.5)), accuracy: 1e-5)
        XCTAssertEqual(g100, 1.0, accuracy: 1e-6)
        XCTAssertLessThan(g0, g25)
        XCTAssertLessThan(g25, g50)
        XCTAssertLessThan(g50, g75)
        XCTAssertLessThan(g75, g100)

        // 2. All cue WAVs have clean headroom without clipping and load into NSSound with settable volume
        let player = IntervalAudioCuePlayer()
        let allCues: [IntervalAudioCue] = [
            .countdown(secondsRemaining: 3),
            .countdown(secondsRemaining: 1),
            .intervalStart(isHarder: true),
            .intervalStart(isHarder: false),
            .workoutComplete
        ]
        for cue in allCues {
            let data = player.wavData(for: cue)
            XCTAssertGreaterThan(data.count, 44)
            XCTAssertEqual(String(data: data.subdata(in: 0..<4), encoding: .ascii), "RIFF")
            XCTAssertEqual(String(data: data.subdata(in: 8..<12), encoding: .ascii), "WAVE")

            var maxAbsSample: Int32 = 0
            data.withUnsafeBytes { raw in
                let sampleCount = (data.count - 44) / MemoryLayout<Int16>.size
                for i in 0..<sampleCount {
                    let offset = 44 + i * 2
                    let lo = UInt16(raw[offset])
                    let hi = UInt16(raw[offset + 1]) << 8
                    let sample = Int16(bitPattern: lo | hi)
                    maxAbsSample = max(maxAbsSample, abs(Int32(sample)))
                }
            }
            XCTAssertGreaterThan(maxAbsSample, 10_000, "Cue \(cue) should have clean headroom for full-scale playback")
            XCTAssertLessThan(maxAbsSample, Int32(Int16.max), "Cue \(cue) must not clip 16-bit PCM")
        }

        let sound = try XCTUnwrap(NSSound(data: player.wavData(for: .intervalStart(isHarder: true))))
        sound.volume = g50
        XCTAssertEqual(sound.volume, g50, accuracy: 1e-4)

        // 3. RideEngine clamping, persistence (including 0.0), and corrupt UserDefaults fallback
        let suiteName = "com.ride.tests.audio-volume.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workout = Workout(
            name: "Volume Cue Test",
            subtitle: "2 short intervals",
            category: "Intervals",
            intervals: [
                WorkoutInterval(name: "Warmup", duration: 10, startPowerFraction: 0.60),
                WorkoutInterval(name: "Effort", duration: 10, startPowerFraction: 1.00)
            ]
        )

        let engine = makeIsolatedEngine(
            workout: workout,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: true,
            userDefaults: defaults
        )
        engine.ergControlMode = .strictERG
        XCTAssertEqual(engine.intervalAudioVolume, RideEngine.defaultIntervalAudioVolume, accuracy: 1e-9)

        engine.intervalAudioVolume = 0.834
        XCTAssertEqual(engine.intervalAudioVolume, 0.83, accuracy: 1e-9)
        let restored83 = makeIsolatedEngine(
            workout: workout,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: false,
            userDefaults: defaults
        )
        XCTAssertEqual(restored83.intervalAudioVolume, 0.83, accuracy: 1e-9)

        // Muting via 0% volume must persist and restore as 0.0 (not revert to default)
        engine.intervalAudioVolume = 0.0
        XCTAssertEqual(engine.intervalAudioVolume, 0.0, accuracy: 1e-9)
        let restoredMuted = makeIsolatedEngine(
            workout: workout,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: false,
            userDefaults: defaults
        )
        XCTAssertEqual(restoredMuted.intervalAudioVolume, 0.0, accuracy: 1e-9)

        // Out-of-range and non-finite assignments clamp immediately
        engine.intervalAudioVolume = -0.5
        XCTAssertEqual(engine.intervalAudioVolume, 0.0, accuracy: 1e-9)
        engine.intervalAudioVolume = 2.5
        XCTAssertEqual(engine.intervalAudioVolume, 1.0, accuracy: 1e-9)
        engine.intervalAudioVolume = .nan
        XCTAssertEqual(engine.intervalAudioVolume, RideEngine.defaultIntervalAudioVolume, accuracy: 1e-9)

        // Out-of-range and corrupt UserDefaults values recover safely on launch
        defaults.set(1.75, forKey: RideEngine.intervalAudioVolumeDefaultsKey)
        let clampedHigh = makeIsolatedEngine(
            workout: workout,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: false,
            userDefaults: defaults
        )
        XCTAssertEqual(clampedHigh.intervalAudioVolume, 1.0, accuracy: 1e-9)

        defaults.set("corrupt", forKey: RideEngine.intervalAudioVolumeDefaultsKey)
        let recoveredString = makeIsolatedEngine(
            workout: workout,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: false,
            userDefaults: defaults
        )
        XCTAssertEqual(recoveredString.intervalAudioVolume, RideEngine.defaultIntervalAudioVolume, accuracy: 1e-9)

        defaults.set(true, forKey: RideEngine.intervalAudioVolumeDefaultsKey)
        let recoveredBool = makeIsolatedEngine(
            workout: workout,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: false,
            userDefaults: defaults
        )
        XCTAssertEqual(recoveredBool.intervalAudioVolume, RideEngine.defaultIntervalAudioVolume, accuracy: 1e-9)

        // 4. End-to-end playback volume forwarding for live cues and Settings preview
        var playedEvents: [(cue: IntervalAudioCue, volume: Double, gain: Float, replaceActive: Bool)] = []
        engine.audioCuePlayer.onPlayForTesting = { cue, volume, gain, replaceActive in
            playedEvents.append((cue, volume, gain, replaceActive))
        }

        engine.intervalAudioCuesEnabled = true
        engine.intervalAudioVolume = 0.75
        engine.selectWorkout(workout, startPlaying: true)
        engine.seek(to: 6.5)

        var t = Date()
        for _ in 0..<8 {
            t = t.addingTimeInterval(0.5)
            engine.advanceClock(dt: 0.5, now: t)
        }
        XCTAssertEqual(
            playedEvents.map(\.cue),
            [
                .countdown(secondsRemaining: 3),
                .countdown(secondsRemaining: 2),
                .countdown(secondsRemaining: 1),
                .intervalStart(isHarder: true)
            ]
        )
        for event in playedEvents {
            XCTAssertEqual(event.volume, 0.75, accuracy: 1e-9)
            XCTAssertEqual(event.gain, IntervalAudioCuePlayer.playbackGain(for: 0.75), accuracy: 1e-5)
            XCTAssertFalse(event.replaceActive)
        }

        // Preview cue works while paused, replaces active preview audio, and uses current volume
        playedEvents.removeAll()
        engine.pause()
        engine.intervalAudioVolume = 0.30
        engine.previewIntervalAudioCue()
        XCTAssertEqual(playedEvents.count, 1)
        XCTAssertEqual(playedEvents.first?.cue, .intervalStart(isHarder: true))
        XCTAssertEqual(playedEvents.first?.volume ?? -1, 0.30, accuracy: 1e-9)
        XCTAssertEqual(playedEvents.first?.gain ?? -1, IntervalAudioCuePlayer.playbackGain(for: 0.30), accuracy: 1e-5)
        XCTAssertEqual(playedEvents.first?.replaceActive, true)

        // Volume 0% silences both preview and live cues without turning off intervalAudioCuesEnabled
        playedEvents.removeAll()
        engine.intervalAudioVolume = 0.0
        XCTAssertTrue(engine.intervalAudioCuesEnabled)
        engine.previewIntervalAudioCue()
        engine.selectWorkout(workout, startPlaying: true)
        engine.seek(to: 6.5)
        for _ in 0..<8 {
            t = t.addingTimeInterval(0.5)
            engine.advanceClock(dt: 0.5, now: t)
        }
        XCTAssertTrue(playedEvents.isEmpty, "0% volume must silence preview and live interval audio cues")

        // Disabling cues also silences preview even with non-zero volume
        engine.intervalAudioVolume = 0.60
        engine.intervalAudioCuesEnabled = false
        engine.previewIntervalAudioCue()
        XCTAssertTrue(playedEvents.isEmpty, "Disabling interval audio cues must silence Settings preview")
    }

    @MainActor
    func testUnitsRiderWeightWattsPerKgAnd1WattFTP() throws {
        // Unit conversion & formatting checks
        XCTAssertEqual(MeasurementUnitSystem.metric.speedValue(fromKmh: 32.18688), 32.18688, accuracy: 0.001)
        XCTAssertEqual(MeasurementUnitSystem.imperial.speedValue(fromKmh: 32.18688), 20.0, accuracy: 0.01)
        XCTAssertEqual(MeasurementUnitSystem.metric.formatDistance(meters: 16093.44), "16.1 km")
        XCTAssertEqual(MeasurementUnitSystem.imperial.formatDistance(meters: 16093.44), "10.0 mi")
        XCTAssertEqual(MeasurementUnitSystem.metric.formatElevation(meters: 100), "100 m")
        XCTAssertEqual(MeasurementUnitSystem.imperial.formatElevation(meters: 100), "328 ft")
        XCTAssertEqual(MeasurementUnitSystem.metric.formatShortDistance(meters: 250), "250 m")
        XCTAssertEqual(MeasurementUnitSystem.metric.formatShortDistance(meters: 1), "1 m")
        XCTAssertEqual(MeasurementUnitSystem.metric.formatShortDistance(meters: 0), "0 m")
        XCTAssertEqual(MeasurementUnitSystem.imperial.formatShortDistance(meters: 250), "820 ft")
        XCTAssertEqual(MeasurementUnitSystem.imperial.formatShortDistance(meters: 1), "3 ft")
        XCTAssertEqual(MeasurementUnitSystem.imperial.formatShortDistance(meters: 0), "0 ft")
        XCTAssertEqual(MeasurementUnitSystem.imperial.formatShortDistance(meters: 1609.344), "1.00 mi")
        XCTAssertEqual(MeasurementUnitSystem.metric.formatSignDistance(meters: 12000), "12.00 km")
        XCTAssertEqual(MeasurementUnitSystem.metric.formatWeight(kg: 75.0), "75.0 kg")
        XCTAssertEqual(MeasurementUnitSystem.imperial.formatWeight(kg: 75.0), "165 lb")

        // Weight-aware climbing speed physics checks
        let lightClimb = RideEngine.computeSoftErgSpeedMS(grade: 0.08, actualWatts: 250, riderWeightKg: 60.0)
        let refClimb = RideEngine.computeSoftErgSpeedMS(grade: 0.08, actualWatts: 250, riderWeightKg: 75.0)
        let heavyClimb = RideEngine.computeSoftErgSpeedMS(grade: 0.08, actualWatts: 250, riderWeightKg: 95.0)
        XCTAssertGreaterThan(lightClimb, refClimb)
        XCTAssertLessThan(heavyClimb, refClimb)

        // 1 W FTP precision, rider weight, W/kg, and unit system persistence
        let suiteName = "com.ride.tests.units-weight.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let engine1 = makeIsolatedEngine(
            workout: .arcadeShowcase,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: false,
            userDefaults: defaults
        )
        engine1.ftp = 263
        engine1.riderWeightKg = 64.5
        engine1.unitSystem = .imperial
        engine1.snapSimulatedTelemetryToTarget(wattsOverride: 258)
        XCTAssertEqual(engine1.ftp, 263)
        XCTAssertEqual(engine1.currentWattsPerKg, 258.0 / 64.5, accuracy: 0.001)
        XCTAssertEqual(engine1.makeRenderSnapshot(frameDelta: 0.016).unitSystem, .imperial)

        // Clamping bounds
        engine1.ftp = 10
        XCTAssertEqual(engine1.ftp, 50)
        engine1.ftp = 999
        XCTAssertEqual(engine1.ftp, 600)
        engine1.ftp = 263
        engine1.riderWeightKg = 10
        XCTAssertEqual(engine1.riderWeightKg, 35.0)
        engine1.riderWeightKg = 300
        XCTAssertEqual(engine1.riderWeightKg, 180.0)
        engine1.riderWeightKg = 64.5

        let engine2 = makeIsolatedEngine(
            workout: .arcadeShowcase,
            bluetoothTrainer: BluetoothFTMSTrainer(userDefaults: defaults),
            startPlaying: false,
            userDefaults: defaults
        )
        XCTAssertEqual(engine2.ftp, 263)
        XCTAssertEqual(engine2.riderWeightKg, 64.5, accuracy: 0.01)
        XCTAssertEqual(engine2.unitSystem, .imperial)

        // Roadside sign formatting & Soft-ERG sign rendering differ cleanly between metric and imperial
        let course = CourseGenerator.generate(from: .arcadeShowcase)
        let intervalGate = try XCTUnwrap(course.gates.first(where: { !$0.isFinish }))
        let metricSign = intervalGate.formattedSignDistance(unitSystem: .metric)
        let imperialSign = intervalGate.formattedSignDistance(unitSystem: .imperial)
        XCTAssertTrue(metricSign.hasSuffix("m") || metricSign.hasSuffix("km"))
        XCTAssertTrue(imperialSign.hasSuffix("ft") || imperialSign.hasSuffix("mi"))
        XCTAssertNotEqual(metricSign, imperialSign)

        let cs = CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB()
        let w = SectionSignBuilder.textureWidth
        let h = SectionSignBuilder.textureHeight
        var metricBuf = [UInt8](repeating: 0, count: w * h * 4)
        var imperialBuf = [UInt8](repeating: 0, count: w * h * 4)
        metricBuf.withUnsafeMutableBytes { raw in
            if let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                SectionSignBuilder.drawSignFace(into: ctx, gate: intervalGate, ftp: 260, intensityBias: 1.0, ergControlMode: .softERG, unitSystem: .metric)
            }
        }
        imperialBuf.withUnsafeMutableBytes { raw in
            if let ctx = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) {
                SectionSignBuilder.drawSignFace(into: ctx, gate: intervalGate, ftp: 260, intensityBias: 1.0, ergControlMode: .softERG, unitSystem: .imperial)
            }
        }
        XCTAssertNotEqual(metricBuf, imperialBuf, "Soft-ERG roadside sign texture must redraw differently for imperial units")
    }

    // MARK: - Large animals avoid trees
    //
    // One scenario (or one world) per test so a parallel run can spread them out. Fixtures: `LargeAnimalFixtures`, end of file.

    func testLargeAnimalsAvoidTreesOnPhysicsGeneratedShowcaseCourse() throws {
        // 0. Verify real physics-generated showcase course retains clean tree clearance across all 3 worlds.
        let physicsCourse = CourseGenerator.generate(from: .arcadeShowcase)
        for (name, pData) in [
            ("Physics-AlpineHigh", AlpineHighMeshBuilder.buildCourseData(course: physicsCourse)),
            ("Physics-ForestValley", NatureMeshBuilder.buildCourseData(course: physicsCourse)),
            ("Physics-RiverValley", RiverValleyMeshBuilder.buildCourseData(course: physicsCourse))
        ] {
            let pQuery = try XCTUnwrap(pData.wildlife.terrainQuery, "\(name) must expose terrainQuery")
            XCTAssertGreaterThan(pQuery.treeFootprints.count, 100, "\(name) should have substantial tree coverage")
            let pTrees = pQuery.treeFootprints
            for sp: WildlifeSpecies in [.brachiosaurus, .triceratops, .bear, .stag, .ibex, .walkingBird] {
                for plan in pData.wildlife.walkerPlans[sp] ?? [] where !plan.waypoints.isEmpty {
                    let cd = 0.5 * (plan.minCourseDistance + plan.maxCourseDistance)
                    var lo = 0, hi = pTrees.count
                    while lo < hi {
                        let mid = (lo + hi) / 2
                        if pTrees[mid].courseDistance < cd - 40.0 { lo = mid + 1 } else { hi = mid }
                    }
                    var idx = lo
                    while idx < pTrees.count && pTrees[idx].courseDistance <= cd + 40.0 {
                        let tree = pTrees[idx]
                        let minClear = sp.treeClearanceRadius(for: tree, scale: plan.scale)
                        for wp in plan.waypoints {
                            let d = hypot(wp.position.x - tree.x, wp.position.z - tree.z)
                            XCTAssertGreaterThanOrEqual(d, minClear - 0.02, "\(name) \(sp) waypoint clipped tree")
                        }
                        idx += 1
                    }
                }
            }
        }
    }

    func testLargeAnimalsAvoidTreesAlongEveryWalkingPlan() throws {
        let course = LargeAnimalFixtures.course
        let alpineData = LargeAnimalFixtures.alpine
        let forestData = LargeAnimalFixtures.forest
        let valleyData = LargeAnimalFixtures.valley
        let groundSpecies: [WildlifeSpecies] = [.brachiosaurus, .triceratops, .bear, .stag, .ibex, .walkingBird]
        let worlds: [(name: String, data: NatureCourseData)] = [
            ("AlpineHigh", alpineData),
            ("ForestValley", forestData),
            ("RiverValley", valleyData)
        ]

        // 1. All three worlds extract sorted tree footprints matching placed trees; every ground walker's
        //    waypoints, mid-segments, and longitudinal body/neck/tail zones clear every nearby tree;
        //    and walking plans remain plentiful rather than collapsing into stationary fallbacks.
        for (name, data) in worlds {
            let query = try XCTUnwrap(data.wildlife.terrainQuery, "\(name) must expose terrainQuery")
            let expectedTreeCount = data.coniferInstances.count + data.broadleafInstances.count + data.birchInstances.count
            XCTAssertEqual(query.treeFootprints.count, expectedTreeCount, "\(name) treeFootprints count must match placed trees")
            XCTAssertGreaterThan(query.treeFootprints.count, 100, "\(name) should have substantial tree coverage")
            for i in 1..<query.treeFootprints.count {
                XCTAssertLessThanOrEqual(query.treeFootprints[i - 1].courseDistance, query.treeFootprints[i].courseDistance)
            }

            let trees = query.treeFootprints
            for sp in groundSpecies {
                let plans = data.wildlife.walkerPlans[sp] ?? []
                if sp != .walkingBird {
                    XCTAssertGreaterThan(plans.count, 0, "\(name) must still spawn \(sp) with tree avoidance enabled")
                }
                for plan in plans {
                    let zones = sp.longitudinalTreeZones(scale: plan.scale)
                    let checkWaypoint: (SIMD3<Float>, Float, Float) -> Void = { pos, yaw, cd in
                        let loD = cd - 72.0, hiD = cd + 72.0
                        var lo = 0, hi = trees.count
                        while lo < hi {
                            let mid = (lo + hi) >> 1
                            if trees[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
                        }
                        let fwd = SIMD2<Float>(sin(yaw), -cos(yaw))
                        let right = SIMD2<Float>(cos(yaw), sin(yaw))
                        var idx = lo
                        while idx < trees.count && trees[idx].courseDistance <= hiD {
                            let tree = trees[idx]
                            let minClear = sp.treeClearanceRadius(for: tree, scale: plan.scale)
                            let dist = hypot(pos.x - tree.x, pos.z - tree.z)
                            XCTAssertGreaterThanOrEqual(
                                dist,
                                minClear - 0.01,
                                "\(name) \(sp) waypoint at d=\(cd) penetrates tree at (\(tree.x),\(tree.z)): dist=\(dist) < minClear=\(minClear)"
                            )
                            for zone in zones {
                                let zp = SIMD2<Float>(pos.x, pos.z) + zone.worldOffset(forward: fwd, right: right)
                                let zDist = hypot(zp.x - tree.x, zp.y - tree.z)
                                let zClear = zone.clearanceRadius(for: tree)
                                XCTAssertGreaterThanOrEqual(
                                    zDist,
                                    zClear - 0.01,
                                    "\(name) \(sp) longitudinal zone off=(\(zone.forwardOffset),\(zone.lateralOffset)) at d=\(cd) penetrates tree: dist=\(zDist) < clear=\(zClear)"
                                )
                            }
                            idx += 1
                        }
                    }
                    for wp in plan.waypoints {
                        checkWaypoint(wp.position, wp.yaw, wp.courseDistance)
                    }
                    // Also check segment chords between consecutive waypoints
                    if plan.waypoints.count >= 2 {
                        let segCount = plan.isClosedLoop ? plan.waypoints.count : (plan.waypoints.count - 1)
                        for k in 0..<segCount {
                            let a = plan.waypoints[k]
                            let b = plan.waypoints[(k + 1) % plan.waypoints.count]
                            let pA = SIMD2<Float>(a.position.x, a.position.z)
                            let pB = SIMD2<Float>(b.position.x, b.position.z)
                            let ab = pB - pA
                            let lenSq = simd_dot(ab, ab)
                            let cd = 0.5 * (a.courseDistance + b.courseDistance)
                            let loD = cd - 72.0, hiD = cd + 72.0
                            var lo = 0, hi = trees.count
                            while lo < hi {
                                let mid = (lo + hi) >> 1
                                if trees[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
                            }
                            var idx = lo
                            while idx < trees.count && trees[idx].courseDistance <= hiD {
                                let tree = trees[idx]
                                let c = SIMD2<Float>(tree.x, tree.z)
                                let t: Float = lenSq > 1e-6 ? max(0, min(1, simd_dot(c - pA, ab) / lenSq)) : 0.0
                                let segDist = simd_length(c - (pA + ab * t))
                                let minClear = sp.treeClearanceRadius(for: tree, scale: plan.scale)
                                XCTAssertGreaterThanOrEqual(
                                    segDist,
                                    minClear - 0.02,
                                    "\(name) \(sp) segment \(k) at d=\(cd) slices tree: segDist=\(segDist) < minClear=\(minClear)"
                                )
                                idx += 1
                            }
                            // Corridor segments must never bridge across wet terrain midpoints
                            if !plan.isClosedLoop, let evalWorld = query.evaluateWorldPoint {
                                let midXZ = 0.5 * (pA + pB)
                                let sMid = course.sample(atDistance: Double(max(5.0, min(Float(course.totalDistance - 5.0), cd))))
                                let evMid = evalWorld(sMid, midXZ)
                                XCTAssertFalse(
                                    evMid.isWetOrWater,
                                    "\(name) \(sp) corridor segment \(k) at d=\(cd) bridged across wet ground"
                                )
                            }
                        }
                    }
                }
            }
        }

        // Verify healthy walking-plan counts across all 3 worlds (tree-safe corridor smoothing & tarn nudges)
        let alpineBrachWalk = (alpineData.wildlife.walkerPlans[.brachiosaurus] ?? []).filter(\.isWalking).count
        let forestBrachWalk = (forestData.wildlife.walkerPlans[.brachiosaurus] ?? []).filter(\.isWalking).count
        let forestBearWalk = (forestData.wildlife.walkerPlans[.bear] ?? []).filter(\.isWalking).count
        let valleyBrachWalk = (valleyData.wildlife.walkerPlans[.brachiosaurus] ?? []).filter(\.isWalking).count
        XCTAssertGreaterThanOrEqual(alpineBrachWalk, 10, "AlpineHigh should retain plentiful walking Brachiosauruses (got \(alpineBrachWalk))")
        XCTAssertGreaterThanOrEqual(forestBrachWalk, 10, "ForestValley should retain plentiful walking Brachiosauruses (got \(forestBrachWalk))")
        XCTAssertGreaterThanOrEqual(forestBearWalk, 8, "ForestValley should retain plentiful walking Bears (got \(forestBearWalk))")
        XCTAssertGreaterThanOrEqual(valleyBrachWalk, 12, "RiverValley should retain plentiful walking Brachiosauruses (got \(valleyBrachWalk))")
    }

    func testTreeProximityPenaltyIsSmoothCappedAndIgnoresTreesBehind() throws {
        // 2. Soft tree repulsion penalty: monotonic from outer edge to hard clearance, capped below turn-lock
        //    hysteresis (2.40), and zero when moving strictly away from a nearby tree.
        let probeTree = WildlifeTreeFootprint(
            x: 0.0, z: 0.0,
            trunkRadius: 0.48, groundRadius: 1.95, canopyRadius: 2.65,
            courseDistance: 200.0
        )
        for (sp, scale, softMargin) in [
            (WildlifeSpecies.brachiosaurus, Float(1.10), Float(2.4)),
            (WildlifeSpecies.triceratops, Float(1.05), Float(1.3))
        ] {
            let minClear = sp.treeClearanceRadius(for: probeTree, scale: scale)
            let pOutside = WildlifeGroundAnimalSimulator.treeProximityPenalty(
                from: SIMD2<Float>(minClear + softMargin + 0.5, -5.0),
                to: SIMD2<Float>(minClear + softMargin + 0.5, 5.0),
                trees: [probeTree], species: sp, scale: scale, nearCourseD: 200.0
            )
            let pMid = WildlifeGroundAnimalSimulator.treeProximityPenalty(
                from: SIMD2<Float>(minClear + softMargin * 0.5, -5.0),
                to: SIMD2<Float>(minClear + softMargin * 0.5, 5.0),
                trees: [probeTree], species: sp, scale: scale, nearCourseD: 200.0
            )
            let pHard = WildlifeGroundAnimalSimulator.treeProximityPenalty(
                from: SIMD2<Float>(minClear, -5.0),
                to: SIMD2<Float>(minClear, 5.0),
                trees: [probeTree], species: sp, scale: scale, nearCourseD: 200.0
            )
            let pMovingAway = WildlifeGroundAnimalSimulator.treeProximityPenalty(
                from: SIMD2<Float>(minClear + softMargin * 0.3, 0.0),
                to: SIMD2<Float>(minClear + softMargin + 3.0, 0.0),
                trees: [probeTree], species: sp, scale: scale, nearCourseD: 200.0
            )
            XCTAssertEqual(pOutside, 0.0, accuracy: 1e-5, "\(sp) outside soft margin must have 0 penalty")
            XCTAssertGreaterThan(pMid, 0.05, "\(sp) midpoint inside soft margin must produce positive soft repulsion")
            XCTAssertGreaterThan(pHard, pMid, "\(sp) hard boundary penalty must exceed midpoint penalty")
            XCTAssertGreaterThan(pHard, 0.5, "\(sp) hard boundary penalty should be meaningful")
            XCTAssertLessThanOrEqual(pHard, 1.35 + 1e-5, "\(sp) penalty must cap below turn-lock hysteresis")
            XCTAssertEqual(pMovingAway, 0.0, accuracy: 1e-5, "\(sp) moving strictly away from a nearby tree must not be penalized")
        }
    }

    func testLargeAnimalsAvoidTreesWhenFleeingIntoObstaclesAndWedges() throws {
        // 3. Direct fleeing obstacle tests:
        //    (a) Single conifer dead-center along the escape vector
        //    (b) Two conifers forming a ±0.94 rad V-wedge right ahead of the animal (rearward escape fan)
        let flatCourse = LargeAnimalFixtures.flatMeadow
        let anchorD: Float = 260.0
        let s0 = flatCourse.sample(atDistance: Double(anchorD))
        let right2 = simd_normalize(SIMD2<Float>(s0.right.x, s0.right.z))
        let tangent2 = simd_normalize(SIMD2<Float>(s0.tangent.x, s0.tangent.z))

        for (sp, scale, startLat, treeAheadOffset) in [
            (WildlifeSpecies.brachiosaurus, Float(1.15), Float(20.0), Float(9.0)),
            (WildlifeSpecies.triceratops, Float(1.05), Float(15.0), Float(7.0))
        ] {
            let startPos = s0.position + s0.right * startLat
            let treeWorldXZ = SIMD2<Float>(startPos.x, startPos.z) + right2 * treeAheadOffset
            let blockingTree = WildlifeTreeFootprint(
                x: treeWorldXZ.x,
                z: treeWorldXZ.y,
                trunkRadius: 0.48,
                groundRadius: 1.95,
                canopyRadius: 2.65,
                courseDistance: anchorD
            )
            let minClear = sp.treeClearanceRadius(for: blockingTree, scale: scale)

            let query = WildlifeTerrainQuery(
                evaluate: { sample, side, lat in
                    let p = sample.position + sample.right * (side * lat)
                    return (p, 0.0, false, 0.0, 0.0)
                },
                bridgeCrossings: [],
                tarns: [],
                hasRoadsidePosts: false,
                treeFootprints: [blockingTree]
            )
            let spec = try XCTUnwrap(sp.groundWalkSpec)
            let anchorWP = GroundWalkWaypoint(
                position: startPos,
                yaw: atan2(right2.x, -right2.y), // facing directly into the blocking tree!
                pitch: 0,
                crossSlope: 0,
                curvature: 0,
                arcLength: 0,
                courseDistance: anchorD
            )
            let plan = GroundWalkPlan(
                species: sp,
                waypoints: [anchorWP],
                isClosedLoop: false,
                totalLength: 0,
                courseDistance: anchorD,
                minCourseDistance: anchorD,
                maxCourseDistance: anchorD,
                scale: scale,
                cruiseSpeed: spec.cruiseSpeed,
                swingAmp: spec.swingAmp,
                duty: spec.duty,
                turnRefRadius: spec.turnRefRadius,
                turnFootRadius: hypot(spec.halfStanceX, spec.wheelbase * 0.5) * scale,
                maxTurnYawRate: 0.3,
                startArcOffset: 0,
                timeOffset: 0,
                boutWalkDuration: 0,
                boutPauseDuration: 10,
                rampDuration: 1,
                densityThreshold: 0.05,
                hueShift: 0,
                phaseSeed: 0
            )

            let sim = WildlifeGroundAnimalSimulator()
            var out: [WildlifeInstance] = []
            var minDistToTree: Float = .greatestFiniteMagnitude
            var maxTravelDist: Float = 0.0
            var sawFlee = false
            var prevXZ = SIMD2<Float>(startPos.x, startPos.z)
            let dt: Float = 1.0 / 60.0
            for step in 0..<600 {
                let wt = Double(step) * Double(dt)
                let riderD = anchorD - 22.0 + Float(step) * dt * 2.2
                let rS = flatCourse.sample(atDistance: Double(max(5.0, min(Float(flatCourse.totalDistance - 5.0), riderD))))
                sim.step(
                    species: sp,
                    plans: [plan],
                    course: flatCourse,
                    terrainQuery: query,
                    riderPos: rS.position,
                    riderDist: riderD,
                    riderSpeed: 10.0,
                    worldTime: wt,
                    dt: dt,
                    minDist: riderD - 180,
                    maxDist: riderD + 220,
                    density: 1.0,
                    into: &out
                )
                if sim.phases(for: sp).first == .fleeing { sawFlee = true }
                if let inst = out.first {
                    let curXZ = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
                    let ab = curXZ - prevXZ
                    let lenSq = simd_dot(ab, ab)
                    let t: Float = lenSq > 1e-8 ? max(0, min(1, simd_dot(treeWorldXZ - prevXZ, ab) / lenSq)) : 1.0
                    let segDist = simd_length(treeWorldXZ - (prevXZ + ab * t))
                    minDistToTree = min(minDistToTree, segDist)
                    maxTravelDist = max(maxTravelDist, hypot(curXZ.x - startPos.x, curXZ.y - startPos.z))
                    prevXZ = curXZ
                }
            }

            XCTAssertTrue(sawFlee, "\(sp) should enter .fleeing phase when rider approaches")
            XCTAssertGreaterThan(maxTravelDist, 10.0, "\(sp) should actively steer around the tree rather than getting stuck (traveled \(maxTravelDist)m)")
            XCTAssertGreaterThanOrEqual(
                minDistToTree,
                minClear - 0.02,
                "\(sp) clipped into blocking tree while fleeing: minDist=\(minDistToTree)m < minClear=\(minClear)m"
            )

            // (b) Multi-angle two-tree V-wedge tests with solved rig bones:
            //     - Escapable wedges (0.94 rad, 0.88 rad with room for body length to pivot) must escape cleanly via rearward fan.
            //     - Tight dead-end pocket (0.68 rad where turning would swing rigid head into a trunk) must never clip trunks!
            let rigChecksForSp: [(bone: LandAnimalBone, bind: SIMD4<Float>, label: String)] = (sp == .brachiosaurus)
                ? [(.head, SIMD4<Float>(0, 12.22, -7.08, 1), "head"), (.neck1, SIMD4<Float>(0, 9.12, -4.62, 1), "neck"), (.tail2, SIMD4<Float>(0, 2.15, 10.45, 1), "tailTip")]
                : [(.head, SIMD4<Float>(0, 1.24, -3.68, 1), "snout"), (.head, SIMD4<Float>(0, 1.98, -2.34, 1), "frill"), (.tail2, SIMD4<Float>(0, 0.96, 5.18, 1), "tailTip")]
            let escapableRadius: Float = (sp == .brachiosaurus) ? (minClear + 4.4) : (minClear + 2.4)
            let wedgeCases: [(angle: Float, radius: Float, mustEscape: Bool)] = [
                (0.94, escapableRadius, true),
                (0.88, escapableRadius, true),
                (0.68, minClear + 0.80, false),
                (0.50, minClear + 1.05, false)
            ]
            for wCase in wedgeCases {
                let cW = cos(wCase.angle), sW = sin(wCase.angle)
                let treeXZLeft = SIMD2<Float>(startPos.x, startPos.z) + (right2 * cW + tangent2 * sW) * wCase.radius
                let treeXZRight = SIMD2<Float>(startPos.x, startPos.z) + (right2 * cW - tangent2 * sW) * wCase.radius
                let wedgeTrees = [
                    WildlifeTreeFootprint(x: treeXZLeft.x, z: treeXZLeft.y, trunkRadius: 0.48, groundRadius: 1.95, canopyRadius: 2.65, courseDistance: anchorD - 2.0),
                    WildlifeTreeFootprint(x: treeXZRight.x, z: treeXZRight.y, trunkRadius: 0.48, groundRadius: 1.95, canopyRadius: 2.65, courseDistance: anchorD + 2.0)
                ]
                let wedgeQuery = WildlifeTerrainQuery(
                    evaluate: { sample, side, lat in
                        let p = sample.position + sample.right * (side * lat)
                        return (p, 0.0, false, 0.0, 0.0)
                    },
                    bridgeCrossings: [],
                    tarns: [],
                    hasRoadsidePosts: false,
                    treeFootprints: wedgeTrees
                )
                let wedgeSim = WildlifeGroundAnimalSimulator()
                var wedgeOut: [WildlifeInstance] = []
                var wedgeRigBones: [simd_float4x4] = []
                var wedgeMinDist: Float = .greatestFiniteMagnitude
                var wedgeMinBoneDist: Float = .greatestFiniteMagnitude
                var wedgeMaxTravel: Float = 0.0
                var wedgeSawFlee = false
                var wedgePrevXZ = SIMD2<Float>(startPos.x, startPos.z)
                for step in 0..<960 {
                    let wt = Double(step) * Double(dt)
                    let riderD = anchorD - 16.0 + Float(step) * dt * 2.5
                    let rS = flatCourse.sample(atDistance: Double(max(5.0, min(Float(flatCourse.totalDistance - 5.0), riderD))))
                    wedgeSim.stepWithRig(
                        species: sp,
                        plans: [plan],
                        course: flatCourse,
                        terrainQuery: wedgeQuery,
                        riderPos: rS.position,
                        riderDist: riderD,
                        riderSpeed: 10.0,
                        worldTime: wt,
                        dt: dt,
                        minDist: riderD - 180,
                        maxDist: riderD + 220,
                        density: 1.0,
                        into: &wedgeOut,
                        outRigBones: &wedgeRigBones,
                        emitRigBones: true
                    )
                    if wedgeSim.phases(for: sp).first == .fleeing { wedgeSawFlee = true }
                    if let inst = wedgeOut.first {
                        let curXZ = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
                        let ab = curXZ - wedgePrevXZ
                        let lenSq = simd_dot(ab, ab)
                        let yaw = inst.motionParams.x
                        let cosY = cos(yaw), sinY = sin(yaw)
                        let sc = inst.positionAndScale.w
                        for wtTree in wedgeTrees {
                            let c = SIMD2<Float>(wtTree.x, wtTree.z)
                            let t: Float = lenSq > 1e-8 ? max(0, min(1, simd_dot(c - wedgePrevXZ, ab) / lenSq)) : 1.0
                            wedgeMinDist = min(wedgeMinDist, simd_length(c - (wedgePrevXZ + ab * t)))
                            if wedgeRigBones.count >= LandAnimalRigSolver.boneCount {
                                for check in rigChecksForSp {
                                    let localPt = wedgeRigBones[check.bone.rawValue] * check.bind
                                    let wx = inst.positionAndScale.x + (localPt.x * cosY - localPt.z * sinY) * sc
                                    let wz = inst.positionAndScale.z + (localPt.x * sinY + localPt.z * cosY) * sc
                                    wedgeMinBoneDist = min(wedgeMinBoneDist, hypot(wx - wtTree.x, wz - wtTree.z))
                                }
                            }
                        }
                        wedgeMaxTravel = max(wedgeMaxTravel, hypot(curXZ.x - startPos.x, curXZ.y - startPos.z))
                        wedgePrevXZ = curXZ
                    }
                }
                XCTAssertTrue(wedgeSawFlee, "\(sp) should enter .fleeing phase inside ±\(wCase.angle) rad V-wedge")
                if wCase.mustEscape {
                    XCTAssertGreaterThan(wedgeMaxTravel, 6.0, "\(sp) must escape ±\(wCase.angle) rad V-wedge via rearward fan (traveled \(wedgeMaxTravel)m)")
                }
                XCTAssertGreaterThanOrEqual(
                    wedgeMinDist,
                    minClear - 0.02,
                    "\(sp) clipped into ±\(wCase.angle) rad V-wedge tree: minDist=\(wedgeMinDist)m < minClear=\(minClear)m"
                )
                XCTAssertGreaterThanOrEqual(
                    wedgeMinBoneDist,
                    0.48 - 0.02,
                    "\(sp) solved head/tail clipped ±\(wCase.angle) rad V-wedge trunk: minBoneDist=\(wedgeMinBoneDist)m < trunkRadius=0.48m"
                )
            }
        }
    }

    func testLargeAnimalsAvoidTreesOnFleeingRideBysAlpineHigh() throws {
        try verifyFleeingRideBys(worldName: "AlpineHigh", worldData: LargeAnimalFixtures.alpine)
    }

    func testLargeAnimalsAvoidTreesOnFleeingRideBysForestValley() throws {
        try verifyFleeingRideBys(worldName: "ForestValley", worldData: LargeAnimalFixtures.forest)
    }

    func testLargeAnimalsAvoidTreesOnFleeingRideBysRiverValley() throws {
        try verifyFleeingRideBys(worldName: "RiverValley", worldData: LargeAnimalFixtures.valley)
    }

    /// Real full-course fleeing ride-by through one world with solved rig bones: neither body centers nor solved
    /// head/neck/tail extremities clip into tree trunks.
    private func verifyFleeingRideBys(worldName: String, worldData: NatureCourseData) throws {
        let course: Course = worldName == "RiverValley" ? LargeAnimalFixtures.valleyCourse : LargeAnimalFixtures.course
        let brachRigChecks = LargeAnimalFixtures.brachRigChecks
        let tricRigChecks = LargeAnimalFixtures.tricRigChecks
        let worldQuery = try XCTUnwrap(worldData.wildlife.terrainQuery)
        let worldTrees = worldQuery.treeFootprints
        for (sp, rigChecks) in [
            (WildlifeSpecies.brachiosaurus, brachRigChecks),
            (WildlifeSpecies.triceratops, tricRigChecks)
        ] {
            let plans = worldData.wildlife.walkerPlans[sp] ?? []
            guard !plans.isEmpty else { continue }
            let sim = WildlifeGroundAnimalSimulator()
            var outInsts: [WildlifeInstance] = []
            var rigBones: [simd_float4x4] = []
            var sawWorldFlee = false
            let rideDt: Float = 0.05
            var riderD: Float = 15.0
            var worldT: Double = 0.0
            while riderD < Float(course.totalDistance) - 30.0 {
                let rS = course.sample(atDistance: Double(riderD))
                sim.stepWithRig(
                    species: sp,
                    plans: plans,
                    course: course,
                    terrainQuery: worldQuery,
                    riderPos: rS.position,
                    riderDist: riderD,
                    riderSpeed: 10.5,
                    worldTime: worldT,
                    dt: rideDt,
                    minDist: riderD - 140,
                    maxDist: riderD + 220,
                    density: 1.0,
                    into: &outInsts,
                    outRigBones: &rigBones,
                    emitRigBones: true
                )
                if sim.phases(for: sp).contains(.fleeing) { sawWorldFlee = true }
                for (instIdx, inst) in outInsts.enumerated() {
                    let cd = inst.motionParams.w
                    let sc = inst.positionAndScale.w
                    let yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    let loD = cd - 72.0, hiD = cd + 72.0
                    var lo = 0, hi = worldTrees.count
                    while lo < hi {
                        let mid = (lo + hi) >> 1
                        if worldTrees[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
                    }
                    var idx = lo
                    while idx < worldTrees.count && worldTrees[idx].courseDistance <= hiD {
                        let tree = worldTrees[idx]
                        let minClear = sp.treeClearanceRadius(for: tree, scale: sc)
                        let dist = hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z)
                        XCTAssertGreaterThanOrEqual(
                            dist,
                            minClear - 0.02,
                            "\(worldName) \(sp) center at d=\(cd) penetrated tree during ride-by: dist=\(dist) < minClear=\(minClear)"
                        )
                        if dist < 26.0 && baseBoneIdx + LandAnimalRigSolver.boneCount <= rigBones.count {
                            for check in rigChecks {
                                let localPt = rigBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                let wx = inst.positionAndScale.x + (localPt.x * cosY - localPt.z * sinY) * sc
                                let wz = inst.positionAndScale.z + (localPt.x * sinY + localPt.z * cosY) * sc
                                let trunkDist = hypot(wx - tree.x, wz - tree.z)
                                XCTAssertGreaterThanOrEqual(
                                    trunkDist,
                                    tree.trunkRadius + check.pad * sc - 0.05,
                                    "\(worldName) \(sp) \(check.label) at d=\(cd) t=\(String(format: "%.2f", worldT)) yaw=\(String(format: "%.2f", yaw)) look=\(String(format: "%.2f", inst.poseParams.x)) run=\(String(format: "%.2f", inst.poseParams.z)) clipped trunk: dist=\(trunkDist) < \(tree.trunkRadius + check.pad * sc)"
                                )
                            }
                        }
                        idx += 1
                    }
                }
                riderD += 10.5 * rideDt
                worldT += Double(rideDt)
            }
            XCTAssertTrue(sawWorldFlee, "\(worldName): expected a real fleeing encounter for \(sp)")
        }
    }

    func testLargeAnimalsAvoidTreesInFocusedForestValleyHighFrameRateRideBys() throws {
        let course = LargeAnimalFixtures.course
        let forestData = LargeAnimalFixtures.forest
        let brachRigChecks = LargeAnimalFixtures.brachRigChecks
        let tricRigChecks = LargeAnimalFixtures.tricRigChecks
        // 5. Focused 60 fps (10.5 m/s, 5.0 m/s, 2.5 m/s) & 20 fps (5.0 m/s) Forest Valley rig regressions
        //    (curved tail, curved head/neck bend into hard turns, and pivot trunk safety),
        //    returning-alignment trunk safety in a Brachiosaurus wedge, plus post-return roaming yaw continuity.
        // Pin extracted tree footprints directly against generated mesh woody-bark vertex envelopes across all variants,
        // using MetalRideRenderer.partitionVariantInstances so the test is tied to the real draw bucketing path.
        do {
            let archetypes = NatureMeshBuilder.buildArchetypes()
            let barkDark = NatureMaterialID.barkDark.rawValue
            let barkBirch = NatureMaterialID.barkBirch.rawValue
            func probeInstanceForBucket(_ targetBucket: Int, variantCount: Int) -> NatureInstance {
                var probeX: Float = 1.0
                while true {
                    let candidate = NatureInstance(position: SIMD3<Float>(probeX, 0, 3.0), scale: 1.0, yaw: 0, hueShift: 0, swayPhase: 0, courseDistance: 100)
                    let buckets = MainActor.assumeIsolated {
                        MetalRideRenderer.partitionVariantInstances([candidate], variantCount: variantCount)
                    }
                    if targetBucket < buckets.count && !buckets[targetBucket].isEmpty {
                        return candidate
                    }
                    probeX += 1.0
                }
            }
            for variant in 0..<archetypes.coniferVariants.count {
                let maxBarkR = archetypes.coniferVariants[variant]
                    .filter { $0.extra.x == barkDark }
                    .map { hypot($0.position.x, $0.position.z) }
                    .max() ?? 0.0
                let inst = probeInstanceForBucket(variant, variantCount: archetypes.coniferVariants.count)
                let fp = try XCTUnwrap(WildlifeSystem.extractTreeFootprints(conifers: [inst], broadleaves: [], birches: []).first)
                XCTAssertGreaterThanOrEqual(fp.groundRadius, maxBarkR - 1e-4, "Conifer variant \(variant) groundRadius (\(fp.groundRadius)) must cover actual mesh woody bark radius (\(maxBarkR))")
                XCTAssertGreaterThanOrEqual(fp.canopyRadius, maxBarkR - 1e-4, "Conifer variant \(variant) canopyRadius (\(fp.canopyRadius)) must cover actual mesh woody bark radius (\(maxBarkR))")
            }
            for variant in 0..<archetypes.birchVariants.count {
                let maxLowBarkR = archetypes.birchVariants[variant]
                    .filter { $0.extra.x == barkBirch && $0.position.y <= 3.5 }
                    .map { hypot($0.position.x, $0.position.z) }
                    .max() ?? 0.0
                let inst = probeInstanceForBucket(variant, variantCount: archetypes.birchVariants.count)
                let fp = try XCTUnwrap(WildlifeSystem.extractTreeFootprints(conifers: [], broadleaves: [], birches: [inst]).first)
                XCTAssertGreaterThanOrEqual(fp.trunkRadius, maxLowBarkR - 1e-4, "Birch variant \(variant) trunkRadius (\(fp.trunkRadius)) must cover lower bark reach (\(maxLowBarkR))")
            }
            for variant in 0..<archetypes.broadleafVariants.count {
                let maxBarkR = archetypes.broadleafVariants[variant]
                    .filter { $0.extra.x == barkDark }
                    .map { hypot($0.position.x, $0.position.z) }
                    .max() ?? 0.0
                let inst = probeInstanceForBucket(variant, variantCount: archetypes.broadleafVariants.count)
                let fp = try XCTUnwrap(WildlifeSystem.extractTreeFootprints(conifers: [], broadleaves: [inst], birches: []).first)
                XCTAssertGreaterThanOrEqual(fp.canopyRadius, maxBarkR - 1e-4, "Broadleaf variant \(variant) canopyRadius (\(fp.canopyRadius)) must cover actual bark limb reach (\(maxBarkR))")
            }
        }

        let forestQuery = try XCTUnwrap(forestData.wildlife.terrainQuery)
        let forestTrees = forestQuery.treeFootprints
        for (label, dtStep, speedMS, startD, endD, minOff, maxOff) in [
            ("60fps_10.5ms", Float(1.0 / 60.0), Float(10.5), Float(15.0),   Float(780.0),  Float(140.0), Float(220.0)),
            ("60fps_5.0ms",  Float(1.0 / 60.0), Float(5.0),  Float(120.0),  Float(260.0),  Float(140.0), Float(220.0)),
            ("60fps_2.5ms",  Float(1.0 / 60.0), Float(2.5),  Float(180.0),  Float(260.0),  Float(140.0), Float(220.0)),
            ("20fps_5.0ms",  Float(1.0 / 20.0), Float(5.0),  Float(120.0),  Float(320.0),  Float(140.0), Float(220.0)),
            ("20fps_10.5ms_650",  Float(1.0 / 20.0), Float(10.5), Float(580.0),  Float(760.0),  Float(120.0), Float(680.0)),
            ("20fps_10.5ms_6165", Float(1.0 / 20.0), Float(10.5), Float(6100.0), Float(6230.0), Float(120.0), Float(680.0)),
            ("30fps_8.0ms_birch",   Float(1.0 / 30.0), Float(8.0), Float(8220.0), Float(8340.0), Float(120.0), Float(680.0)),
            ("30fps_8.0ms_conifer", Float(1.0 / 30.0), Float(8.0), Float(9360.0), Float(9490.0), Float(120.0), Float(680.0))
        ] {
            for (sp, rigChecks) in [
                (WildlifeSpecies.brachiosaurus, brachRigChecks),
                (WildlifeSpecies.triceratops, tricRigChecks)
            ] {
                let plans = forestData.wildlife.walkerPlans[sp] ?? []
                guard !plans.isEmpty else { continue }
                let sim = WildlifeGroundAnimalSimulator()
                var outInsts: [WildlifeInstance] = []
                var rigBones: [simd_float4x4] = []
                var rD = startD
                var wt: Double = 0.0
                while rD < endD {
                    let rS = course.sample(atDistance: Double(rD))
                    sim.stepWithRig(
                        species: sp,
                        plans: plans,
                        course: course,
                        terrainQuery: forestQuery,
                        riderPos: rS.position,
                        riderDist: rD,
                        riderSpeed: speedMS,
                        worldTime: wt,
                        dt: dtStep,
                        minDist: rD - minOff,
                        maxDist: rD + maxOff,
                        density: 1.0,
                        into: &outInsts,
                        outRigBones: &rigBones,
                        emitRigBones: true
                    )
                    for (instIdx, inst) in outInsts.enumerated() {
                        let cd = inst.motionParams.w
                        let sc = inst.positionAndScale.w
                        let yaw = inst.motionParams.x
                        let cosY = cos(yaw), sinY = sin(yaw)
                        let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                        let loD = cd - 72.0, hiD = cd + 72.0
                        var lo = 0, hi = forestTrees.count
                        while lo < hi {
                            let mid = (lo + hi) >> 1
                            if forestTrees[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
                        }
                        var idx = lo
                        while idx < forestTrees.count && forestTrees[idx].courseDistance <= hiD {
                            let tree = forestTrees[idx]
                            let dist = hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z)
                            if dist < 26.0 && baseBoneIdx + LandAnimalRigSolver.boneCount <= rigBones.count {
                                for check in rigChecks {
                                    let localPt = rigBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                    let wx = inst.positionAndScale.x + (localPt.x * cosY - localPt.z * sinY) * sc
                                    let wz = inst.positionAndScale.z + (localPt.x * sinY + localPt.z * cosY) * sc
                                    let trunkDist = hypot(wx - tree.x, wz - tree.z)
                                    XCTAssertGreaterThanOrEqual(
                                        trunkDist,
                                        tree.trunkRadius + check.pad * sc - 0.05,
                                        "ForestValley \(label) \(sp) \(check.label) at d=\(cd) riderD=\(rD) clipped trunk: dist=\(trunkDist) < \(tree.trunkRadius + check.pad * sc)"
                                    )
                                    if sp == .brachiosaurus && check.label == "shoulder" {
                                        let minShoulderCanopyClear = tree.canopyRadius + 0.05 * sc
                                        XCTAssertGreaterThanOrEqual(
                                            trunkDist,
                                            minShoulderCanopyClear,
                                            "ForestValley \(label) brachiosaurus shoulder at d=\(cd) riderD=\(rD) clipped broadleaf/conifer branches: dist=\(trunkDist) < \(minShoulderCanopyClear)"
                                        )
                                    }
                                    if sp == .triceratops && (check.label == "frill" || check.label == "snout") && tree.groundRadius > tree.trunkRadius + 0.5 {
                                        let pad: Float = (check.label == "frill") ? 0.52 : 0.45
                                        let minConiferBranchClear = tree.groundRadius + pad * sc - 0.35
                                        XCTAssertGreaterThanOrEqual(
                                            trunkDist,
                                            minConiferBranchClear,
                                            "ForestValley \(label) triceratops \(check.label) at d=\(cd) riderD=\(rD) clipped conifer woody branches: dist=\(trunkDist) < \(minConiferBranchClear)"
                                        )
                                    }
                                }
                            }
                            idx += 1
                        }
                    }
                    rD += speedMS * dtStep
                    wt += Double(dtStep)
                }
            }
        }
    }

    func testLargeAnimalsAvoidTreesInPinnedTailHeadAndAntlerRegressions() throws {
        let course = LargeAnimalFixtures.course
        let alpineData = LargeAnimalFixtures.alpine
        let forestData = LargeAnimalFixtures.forest
        let valleyData = LargeAnimalFixtures.valley
        let brachRigChecks = LargeAnimalFixtures.brachRigChecks
        let tricRigChecks = LargeAnimalFixtures.tricRigChecks
        let stagAntlerChecks = LargeAnimalFixtures.stagAntlerChecks
        let forestQuery = try XCTUnwrap(forestData.wildlife.terrainQuery)
        let forestTrees = forestQuery.treeFootprints
        // Focused dinosaur tail vs conifer woody-branch regressions (including corridor turnarounds & Alpine fleeing):
        //   - River Valley Triceratops: startD = 6246 m, worldTime = 779 s, 8 m/s, 30 fps, -120/+680 window
        //   - Forest Valley Brachiosaurus: startD = 9027 m, worldTime = 751 s, 12 m/s, 20 fps, -120/+680 window
        //   - Alpine High Brachiosaurus fleeing: startD = 1255 m, worldTime = 155 s, 8 m/s, 30 fps, -120/+680 window
        let valleyQuery = try XCTUnwrap(valleyData.wildlife.terrainQuery)
        let alpineQuery = try XCTUnwrap(alpineData.wildlife.terrainQuery)
        let tailBranchCases: [(String, WildlifeCourseData, WildlifeTerrainQuery, WildlifeSpecies, [(bone: LandAnimalBone, bind: SIMD4<Float>, pad: Float, label: String)], Float, Float, Double, Float, Float)] = [
            ("RiverValley_tric_turnaround", valleyData.wildlife, valleyQuery, .triceratops, tricRigChecks, 6246.0, 6365.0, 779.0, 8.0, 1.0 / 30.0),
            ("ForestValley_brach_tail",     forestData.wildlife, forestQuery, .brachiosaurus, brachRigChecks, 9027.0, 9210.0, 751.0, 12.0, 1.0 / 20.0),
            ("AlpineHigh_brach_flee_tail",  alpineData.wildlife, alpineQuery, .brachiosaurus, brachRigChecks, 1255.0, 1430.0, 155.0, 8.0, 1.0 / 30.0)
        ]
        for (caseLabel, wData, wQuery, sp, rigChecks, startD, endD, startWT, speedMS, dtStep) in tailBranchCases {
            let plans = wData.walkerPlans[sp] ?? []
            let trees = wQuery.treeFootprints
            let sim = WildlifeGroundAnimalSimulator()
            var outInsts: [WildlifeInstance] = []
            var rigBones: [simd_float4x4] = []
            var rD = startD
            var wt = startWT
            while rD < endD {
                let rS = course.sample(atDistance: Double(rD))
                sim.stepWithRig(
                    species: sp, plans: plans, course: course, terrainQuery: wQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: speedMS, worldTime: wt, dt: dtStep,
                    minDist: rD - 120.0, maxDist: rD + 680.0, density: 1.0,
                    into: &outInsts, outRigBones: &rigBones, emitRigBones: true
                )
                for (instIdx, inst) in outInsts.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    for tree in trees where abs(tree.courseDistance - cd) <= 72.0 {
                        let dist = hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z)
                        if dist < 26.0 && baseBoneIdx + LandAnimalRigSolver.boneCount <= rigBones.count {
                            let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                            for check in rigChecks where check.label == "tailMid" || check.label == "tailTip" {
                                let lp = rigBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                let bDist = hypot(wx - tree.x, wz - tree.z)
                                let minAllowed = isConifer ? (tree.groundRadius - 0.15) : (tree.trunkRadius + check.pad * sc - 0.05)
                                XCTAssertGreaterThanOrEqual(
                                    bDist, minAllowed,
                                    "\(caseLabel) \(sp) \(check.label) at d=\(cd) riderD=\(rD) wt=\(wt) clipped conifer/tree: dist=\(bDist) < \(minAllowed)"
                                )
                            }
                        }
                    }
                }
                rD += speedMS * dtStep
                wt += Double(dtStep)
            }
        }

        // Stag vs conifer woody branch clearance regression (Forest Valley 20 fps, 10.5 m/s, d = 9000..9140 m, -120/+680 window)
        do {
            let stagPlans = forestData.wildlife.walkerPlans[.stag] ?? []
            let stagSim = WildlifeGroundAnimalSimulator()
            var stagInsts: [WildlifeInstance] = []
            var rD: Float = 9000.0
            var wt: Double = 0.0
            while rD < 9140.0 {
                let rS = course.sample(atDistance: Double(rD))
                stagSim.step(
                    species: .stag, plans: stagPlans, course: course, terrainQuery: forestQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: 10.5, worldTime: wt, dt: 0.05,
                    minDist: rD - 120.0, maxDist: rD + 680.0, density: 1.0, into: &stagInsts
                )
                for inst in stagInsts {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w
                    for tree in forestTrees where abs(tree.courseDistance - cd) <= 72.0 {
                        let minClear = WildlifeSpecies.stag.treeClearanceRadius(for: tree, scale: sc)
                        let dist = hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z)
                        XCTAssertGreaterThanOrEqual(dist, minClear - 0.02, "ForestValley stag at d=\(cd) riderD=\(rD) clipped conifer/tree: dist=\(dist) < \(minClear)")
                    }
                }
                rD += 10.5 * 0.05
                wt += 0.05
            }
        }

        // Offline snapshot regressions:
        //   1. Forest Valley Triceratops fleeing snapshot (riderD = 8373.389 m, worldTime = 796.1 s, 10.5 m/s)
        //   2. River Valley Triceratops corridor midpoint frill clearance (riderD = 7897.777 m, worldTime = 778.7 s & 530.25 s)
        //   3. Alpine High Triceratops fleeing snapshot tail bend (riderD = 594.0 m, worldTime = 162.95 s, 8.0 m/s)
        let offlineTricSnapshots: [(String, WildlifeCourseData, WildlifeTerrainQuery, Float, Double, Float, Bool)] = [
            ("ForestValley_flee", forestData.wildlife, forestQuery, 8373.389, 796.1, 10.5, true),
            ("RiverValley_frill_778", valleyData.wildlife, valleyQuery, 7897.777, 778.7, 8.0, false),
            ("RiverValley_frill_530", valleyData.wildlife, valleyQuery, 7897.777, 530.25, 8.0, false),
            ("AlpineHigh_flee_tail", alpineData.wildlife, alpineQuery, 594.0, 162.95, 8.0, true)
        ]
        for (snapLabel, snapData, snapQuery, snapD, snapWT, snapSpeed, expectFleeNearTree) in offlineTricSnapshots {
            let tricPlans = snapData.walkerPlans[.triceratops] ?? []
            var snapInsts: [WildlifeInstance] = []
            var snapBones: [simd_float4x4] = []
            let snapRS = course.sample(atDistance: Double(snapD))
            WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                species: .triceratops,
                plans: tricPlans,
                course: course,
                terrainQuery: snapQuery,
                riderPos: snapRS.position,
                riderSpeed: snapSpeed,
                worldTime: snapWT,
                minDist: snapD - 120.0,
                maxDist: snapD + 680.0,
                density: 1.0,
                into: &snapInsts,
                outRigBones: &snapBones,
                emitRigBones: true
            )
            XCTAssertFalse(snapInsts.isEmpty, "Expected Triceratops instances in offline \(snapLabel) snapshot")
            var sawFleeNearTree = false
            for (instIdx, inst) in snapInsts.enumerated() {
                let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                let cosY = cos(yaw), sinY = sin(yaw)
                let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                let isFleeing = inst.poseParams.z > 0.5 && inst.behaviorParams.w >= 0.99
                for tree in snapQuery.treeFootprints where abs(tree.courseDistance - cd) <= 72.0 {
                    let dist = hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z)
                    if dist < 18.0 && baseBoneIdx + LandAnimalRigSolver.boneCount <= snapBones.count {
                        if isFleeing { sawFleeNearTree = true }
                        let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                        for check in tricRigChecks {
                            let lp = snapBones[baseBoneIdx + check.bone.rawValue] * check.bind
                            let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                            let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                            let bDist = hypot(wx - tree.x, wz - tree.z)
                            XCTAssertGreaterThanOrEqual(
                                bDist,
                                tree.trunkRadius + check.pad * sc - 0.05,
                                "Offline \(snapLabel) Triceratops \(check.label) at d=\(cd) clipped trunk: dist=\(bDist) < \(tree.trunkRadius + check.pad * sc)"
                            )
                            if isConifer && (check.label == "frillTipL" || check.label == "frillTipR" || check.label == "snout" || check.label == "tailMid" || check.label == "tailTip") {
                                XCTAssertGreaterThanOrEqual(
                                    bDist,
                                    tree.groundRadius - 0.15,
                                    "Offline \(snapLabel) Triceratops \(check.label) at d=\(cd) clipped conifer branches: dist=\(bDist) < \(tree.groundRadius - 0.15)"
                                )
                            }
                        }
                    }
                }
            }
            if expectFleeNearTree {
                XCTAssertTrue(sawFleeNearTree, "Offline \(snapLabel) regression must actually exercise a fleeing Triceratops near a tree")
            }
        }

        // Offline Brachiosaurus snapshots:
        //   - Forest Valley fleeing tail-bend snapshot (riderD = 2248 m, wt = 172.5 s, 8 m/s)
        //   - Alpine High stationary tail-base/rear-torso conifer snapshot (riderD = 8440 m, wt = 1055 s, 8 m/s)
        for (bLabel, bData, bQuery, snapD, snapWT, expectFlee) in [
            ("ForestValley_flee_tail", forestData.wildlife, forestQuery, Float(2248.0), Double(172.5), true),
            ("AlpineHigh_tailBase", alpineData.wildlife, alpineQuery, Float(8440.0), Double(1055.0), false)
        ] {
            let brachPlans = bData.walkerPlans[.brachiosaurus] ?? []
            var snapInsts: [WildlifeInstance] = []
            var snapBones: [simd_float4x4] = []
            let snapRS = course.sample(atDistance: Double(snapD))
            WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                species: .brachiosaurus, plans: brachPlans, course: course, terrainQuery: bQuery,
                riderPos: snapRS.position, riderSpeed: 8.0, worldTime: snapWT,
                minDist: snapD - 120.0, maxDist: snapD + 680.0, density: 1.0,
                into: &snapInsts, outRigBones: &snapBones, emitRigBones: true
            )
            XCTAssertFalse(snapInsts.isEmpty, "Expected Brachiosaurus instances in offline \(bLabel) snapshot")
            var sawFleeNearTree = false
            var sawNearConifer = false
            for (instIdx, inst) in snapInsts.enumerated() {
                let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                let cosY = cos(yaw), sinY = sin(yaw)
                let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                let isFleeing = inst.poseParams.z > 0.5 && inst.behaviorParams.w >= 0.99
                for tree in bQuery.treeFootprints where abs(tree.courseDistance - cd) <= 72.0 {
                    let dist = hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z)
                    if dist < 25.0 && baseBoneIdx + LandAnimalRigSolver.boneCount <= snapBones.count {
                        if isFleeing { sawFleeNearTree = true }
                        let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                        if isConifer { sawNearConifer = true }
                        for check in brachRigChecks {
                            let lp = snapBones[baseBoneIdx + check.bone.rawValue] * check.bind
                            let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                            let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                            let bDist = hypot(wx - tree.x, wz - tree.z)
                            XCTAssertGreaterThanOrEqual(
                                bDist, tree.trunkRadius + check.pad * sc - 0.05,
                                "Offline \(bLabel) Brachiosaurus \(check.label) at d=\(cd) clipped trunk: dist=\(bDist) < \(tree.trunkRadius + check.pad * sc)"
                            )
                            if isConifer && (check.label == "rearTorso" || check.label == "tailBase" || check.label == "tailMid" || check.label == "tail2L" || check.label == "tail2R" || check.label == "tailTip") {
                                let branchPad: Float = (check.label == "rearTorso" || check.label == "tailBase") ? (check.pad * sc * 0.5) : 0.0
                                XCTAssertGreaterThanOrEqual(
                                    bDist, tree.groundRadius + branchPad - 0.15,
                                    "Offline \(bLabel) Brachiosaurus \(check.label) at d=\(cd) clipped conifer branch: dist=\(bDist) < \(tree.groundRadius + branchPad - 0.15)"
                                )
                            }
                        }
                    }
                }
            }
            if expectFlee {
                XCTAssertTrue(sawFleeNearTree, "Offline \(bLabel) regression must actually exercise a fleeing Brachiosaurus near a tree")
            } else {
                XCTAssertTrue(sawNearConifer, "Offline \(bLabel) regression must actually exercise a Brachiosaurus near a conifer")
            }
        }

        // Offline fleeing Stag antler & conifer branch clearance snapshot (Forest Valley riderD = 4398 m, wt = 549.75 s, 8 m/s)
        do {
            let stagPlans = forestData.wildlife.walkerPlans[.stag] ?? []
            var snapInsts: [WildlifeInstance] = []
            var snapBones: [simd_float4x4] = []
            let snapD: Float = 4398.0
            let snapRS = course.sample(atDistance: Double(snapD))
            WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                species: .stag, plans: stagPlans, course: course, terrainQuery: forestQuery,
                riderPos: snapRS.position, riderSpeed: 8.0, worldTime: 549.75,
                minDist: snapD - 120.0, maxDist: snapD + 680.0, density: 1.0,
                into: &snapInsts, outRigBones: &snapBones, emitRigBones: true
            )
            XCTAssertFalse(snapInsts.isEmpty, "Expected Stag instances in offline ForestValley antler snapshot")
            var sawFleeingStagNearTree = false
            for (instIdx, inst) in snapInsts.enumerated() {
                let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                let cosY = cos(yaw), sinY = sin(yaw)
                let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                let isFleeing = inst.poseParams.z > 0.5 && inst.behaviorParams.w >= 0.99
                for tree in forestTrees where abs(tree.courseDistance - cd) <= 72.0 {
                    let dist = hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z)
                    if dist < 12.0 && baseBoneIdx + LandAnimalRigSolver.boneCount <= snapBones.count {
                        if isFleeing { sawFleeingStagNearTree = true }
                        let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                        for check in stagAntlerChecks {
                            let lp = snapBones[baseBoneIdx + check.bone.rawValue] * check.bind
                            let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                            let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                            let bDist = hypot(wx - tree.x, wz - tree.z)
                            XCTAssertGreaterThanOrEqual(
                                bDist, tree.trunkRadius + check.pad * sc,
                                "Offline ForestValley fleeing Stag \(check.label) at d=\(cd) clipped trunk: dist=\(bDist) < \(tree.trunkRadius + check.pad * sc)"
                            )
                            if isConifer {
                                XCTAssertGreaterThanOrEqual(
                                    bDist, tree.groundRadius - 0.15,
                                    "Offline ForestValley fleeing Stag \(check.label) at d=\(cd) clipped conifer branch: dist=\(bDist) < \(tree.groundRadius - 0.15)"
                                )
                            }
                        }
                    }
                }
            }
            XCTAssertTrue(sawFleeingStagNearTree, "ForestValley stag antler regression must actually exercise a fleeing stag near a tree")
        }

        // Walking grouse low conifer woody-branch regression (Alpine High riderD = 8974 m, wt = 1121.75 s, 8 m/s)
        do {
            let birdPlans = alpineData.wildlife.walkerPlans[.walkingBird] ?? []
            var snapInsts: [WildlifeInstance] = []
            var birdBones: [simd_float4x4] = []
            let snapD: Float = 8974.0
            let snapRS = course.sample(atDistance: Double(snapD))
            WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                species: .walkingBird, plans: birdPlans, course: course, terrainQuery: alpineQuery,
                riderPos: snapRS.position, riderSpeed: 8.0, worldTime: 1121.75,
                minDist: snapD - 120.0, maxDist: snapD + 680.0, density: 1.0,
                into: &snapInsts, outRigBones: &birdBones, emitRigBones: false
            )
            XCTAssertFalse(snapInsts.isEmpty, "Expected walkingBird instances in AlpineHigh conifer snapshot")
            var sawBirdNearTree = false
            for inst in snapInsts {
                let cd = inst.motionParams.w, sc = inst.positionAndScale.w
                for tree in alpineQuery.treeFootprints where abs(tree.courseDistance - cd) <= 72.0 {
                    let minClear = WildlifeSpecies.walkingBird.treeClearanceRadius(for: tree, scale: sc)
                    let dist = hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z)
                    if dist < 16.0 { sawBirdNearTree = true }
                    XCTAssertGreaterThanOrEqual(dist, minClear - 0.02, "AlpineHigh walkingBird at d=\(cd) clipped conifer/tree: dist=\(dist) < \(minClear)")
                }
            }
            XCTAssertTrue(sawBirdNearTree, "AlpineHigh walkingBird regression must actually exercise a grouse near a tree")
        }
    }

    func testLargeAnimalsAvoidTreesOnSweetSpotAlpineHighCorridors() throws {
        // Second-workout regression: Brachiosaurus corridor walking legs (including curved tails on winding stretches)
        let brachRigChecks = LargeAnimalFixtures.brachRigChecks
        let sweetSpotCourse = Self.makePinnedGeometryFixtureCourse(from: .sweetSpotClimb)
        let sweetSpotAlpine = AlpineHighMeshBuilder.buildCourseData(course: sweetSpotCourse)
        let ssQuery = try XCTUnwrap(sweetSpotAlpine.wildlife.terrainQuery)
        let ssTrees = ssQuery.treeFootprints
        let ssBrachPlans = (sweetSpotAlpine.wildlife.walkerPlans[.brachiosaurus] ?? []).filter { $0.isWalking && !$0.isClosedLoop }
        XCTAssertFalse(ssBrachPlans.isEmpty, "Sweet Spot Climb Alpine High should have walking Brachiosaurus corridors")
        var ssInsts: [WildlifeInstance] = []
        var ssBones: [simd_float4x4] = []
        let ssFarRider = SIMD3<Float>(1e6, 0.0, 1e6)
        for stepIdx in 0...400 {
            let wt = Double(stepIdx) * 1.5
            WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                species: .brachiosaurus, plans: ssBrachPlans, course: sweetSpotCourse, terrainQuery: ssQuery,
                riderPos: ssFarRider, riderSpeed: 0.0, worldTime: wt,
                minDist: -100.0, maxDist: Float(sweetSpotCourse.totalDistance) + 100.0, density: 1.0,
                into: &ssInsts, outRigBones: &ssBones, emitRigBones: true
            )
            for (instIdx, inst) in ssInsts.enumerated() {
                let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                let cosY = cos(yaw), sinY = sin(yaw)
                let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                guard baseBoneIdx + LandAnimalRigSolver.boneCount <= ssBones.count else { continue }
                let loD = cd - 72.0, hiD = cd + 72.0
                var lo = 0, hi = ssTrees.count
                while lo < hi {
                    let mid = (lo + hi) >> 1
                    if ssTrees[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
                }
                var tIdx = lo
                while tIdx < ssTrees.count && ssTrees[tIdx].courseDistance <= hiD {
                    let tree = ssTrees[tIdx]
                    if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 25.0 {
                        let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                        for check in brachRigChecks where check.label == "rearTorso" || check.label == "tailBase" || check.label == "tailMid" || check.label == "tail2L" || check.label == "tail2R" || check.label == "tailTip" {
                            let lp = ssBones[baseBoneIdx + check.bone.rawValue] * check.bind
                            let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                            let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                            let bDist = hypot(wx - tree.x, wz - tree.z)
                            XCTAssertGreaterThanOrEqual(
                                bDist, tree.trunkRadius + check.pad * sc - 0.05,
                                "SweetSpot Alpine Brachiosaurus \(check.label) at d=\(cd) wt=\(wt) clipped trunk: dist=\(bDist) < \(tree.trunkRadius + check.pad * sc)"
                            )
                            if isConifer {
                                XCTAssertGreaterThanOrEqual(
                                    bDist, tree.groundRadius - 0.15,
                                    "SweetSpot Alpine Brachiosaurus \(check.label) at d=\(cd) wt=\(wt) clipped conifer branch: dist=\(bDist) < \(tree.groundRadius - 0.15)"
                                )
                            }
                        }
                    }
                    tIdx += 1
                }
            }
        }

        // Conifer foreleg mesh vertices (riderD = 2872.2573 m, wt = 88.96 s, 8 m/s)
        verifyBrachiosaurusMeshVerticesClearTrees([
            ("SweetSpot_AH_brach_foreleg", sweetSpotAlpine.wildlife.walkerPlans[.brachiosaurus] ?? [], sweetSpotCourse, ssQuery, 2872.2573, 88.96, true, true, [
                (2, 2, 0.0, SIMD4<Float>(-1.6327025, 4.6738186, -1.9520284, 1.0), "leftForeleg"),
                (2, 2, 0.0, SIMD4<Float>( 1.6327025, 4.6738186, -1.9520284, 1.0), "rightForeleg")
            ])
        ])
    }

    func testLargeAnimalsAvoidTreesOnSweetSpotForestValley() throws {
        // Second-workout regressions:
        //   1. Stationary Brachiosaurus rear-torso conifer clearance (riderD = 6350 m, wt = 793.75 s, 8 m/s)
        //   2. Fleeing hind-leg blended limbs and conifer rear flank against actual mesh vertices
        //   3. Live curious Bear twin-birch muzzle, then live fleeing Brachiosaurus curved-tail capsule birch clearance
        let brachRigChecks = LargeAnimalFixtures.brachRigChecks
        let sweetSpotCourse = Self.makePinnedGeometryFixtureCourse(from: .sweetSpotClimb)
        var ssInsts: [WildlifeInstance] = []
        var ssBones: [simd_float4x4] = []
        let sweetSpotForest = NatureMeshBuilder.buildCourseData(course: sweetSpotCourse)
        let ssForestQuery = try XCTUnwrap(sweetSpotForest.wildlife.terrainQuery)
        let ssForestTrees = ssForestQuery.treeFootprints
        let ssForestBrachPlans = sweetSpotForest.wildlife.walkerPlans[.brachiosaurus] ?? []
        // Forest Valley Sweet Spot stationary rear torso check (riderD = 6350 m, wt = 793.75 s)
        do {
            let s6350 = sweetSpotCourse.sample(atDistance: 6350.0)
            WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                species: .brachiosaurus, plans: ssForestBrachPlans, course: sweetSpotCourse, terrainQuery: ssForestQuery,
                riderPos: s6350.position, riderSpeed: 8.0, worldTime: 793.75,
                minDist: 6230.0, maxDist: 7030.0, density: 1.0,
                into: &ssInsts, outRigBones: &ssBones, emitRigBones: true
            )
            var sawNearConifer = false
            for (instIdx, inst) in ssInsts.enumerated() {
                let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                let cosY = cos(yaw), sinY = sin(yaw)
                let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                guard baseBoneIdx + LandAnimalRigSolver.boneCount <= ssBones.count else { continue }
                for tree in ssForestTrees where abs(tree.courseDistance - cd) <= 72.0 {
                    if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 25.0 {
                        let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                        if isConifer { sawNearConifer = true }
                        for check in brachRigChecks where check.label == "rearTorso" || check.label == "tailBase" {
                            let lp = ssBones[baseBoneIdx + check.bone.rawValue] * check.bind
                            let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                            let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                            let bDist = hypot(wx - tree.x, wz - tree.z)
                            if isConifer {
                                XCTAssertGreaterThanOrEqual(
                                    bDist, tree.groundRadius + check.pad * sc * 0.5 - 0.15,
                                    "SweetSpot ForestValley Brachiosaurus \(check.label) at d=\(cd) clipped conifer branch: dist=\(bDist) < \(tree.groundRadius + check.pad * sc * 0.5 - 0.15)"
                                )
                            }
                        }
                    }
                }
            }
            XCTAssertTrue(sawNearConifer, "SweetSpot ForestValley rear-torso regression must exercise a Brachiosaurus near a conifer")
        }
        // Fleeing hind legs: Brachiosaurus riderD = 22921.918 m, wt = 65.5 s; Triceratops 8276.575 m, wt = 113.5 s; Stag 11480.436 m, wt = 467.52 s (8 m/s)
        verifyFleeingHindLegsClearTrunks([
            ("SweetSpot_FV_brach_hindLeg", .brachiosaurus, ssForestBrachPlans, sweetSpotCourse, ssForestQuery, 22921.918, 65.5, [
                (19, 20, 0.648, SIMD4<Float>(-1.4731176, 0.34668973, 1.9731028, 1.0), "leftHindLeg"),
                (23, 24, 0.648, SIMD4<Float>( 1.4731176, 0.34668973, 1.9731028, 1.0), "rightHindLeg")
            ]),
            ("SweetSpot_FV_tric_hindLeg", .triceratops, sweetSpotForest.wildlife.walkerPlans[.triceratops] ?? [], sweetSpotCourse, ssForestQuery, 8276.575, 113.5, [
                (18, 19, 0.500, SIMD4<Float>(-0.99025637, 0.61704034, 1.5314926, 1.0), "leftHindLeg"),
                (22, 23, 0.500, SIMD4<Float>( 0.99025637, 0.61704034, 1.5314926, 1.0), "rightHindLeg")
            ]),
            ("SweetSpot_FV_stag_hindLeg", .stag, sweetSpotForest.wildlife.walkerPlans[.stag] ?? [], sweetSpotCourse, ssForestQuery, 11480.436, 467.52, [
                (19, 20, 0.648, SIMD4<Float>(-0.16121952, 0.12975934, 0.5765738, 1.0), "leftHindLeg"),
                (23, 24, 0.648, SIMD4<Float>( 0.16121952, 0.12975934, 0.5765738, 1.0), "rightHindLeg")
            ])
        ])
        // Conifer rear flank (riderD = 6359.337 m, wt = 0 s, 8 m/s)
        verifyBrachiosaurusMeshVerticesClearTrees([
            ("SweetSpot_FV_brach_rearFlank", ssForestBrachPlans, sweetSpotCourse, ssForestQuery, 6359.337, 0.0, false, true, [
                (0, 1, 0.04296875, SIMD4<Float>(-1.44, 4.18, 1.95, 1.0), "leftRearFlank"),
                (0, 1, 0.04296875, SIMD4<Float>( 1.44, 4.18, 1.95, 1.0), "rightRearFlank")
            ])
        ])
        // Forest Valley Sweet Spot live curious Bear twin-birch muzzle regression (startD = 29700 m, startWT = 3712.5 s, 8 m/s, 20 fps)
        do {
            let ssForestBearPlans = sweetSpotForest.wildlife.walkerPlans[.bear] ?? []
            let bearSim = WildlifeGroundAnimalSimulator()
            var rD: Float = 29700.0
            var wt: Double = 3712.5
            var sawCuriousBearNearTree = false
            let bearMuzzlePts: [(SIMD4<Float>, String)] = [
                (SIMD4<Float>(-0.07750001, 1.2609761, -1.4088295, 1.0), "muzzleL"),
                (SIMD4<Float>( 0.07750001, 1.2609761, -1.4088295, 1.0), "muzzleR"),
                (SIMD4<Float>( 0.00000000, 1.1100000, -1.7080000, 1.0), "noseTip")
            ]
            for _ in 0..<260 {
                let rS = sweetSpotCourse.sample(atDistance: Double(rD))
                bearSim.stepWithRig(
                    species: .bear, plans: ssForestBearPlans, course: sweetSpotCourse, terrainQuery: ssForestQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: 8.0, worldTime: wt, dt: 0.05,
                    minDist: rD - 120.0, maxDist: rD + 680.0, density: 1.0,
                    into: &ssInsts, outRigBones: &ssBones, emitRigBones: true
                )
                for (instIdx, inst) in ssInsts.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= ssBones.count else { continue }
                    let isCurious = inst.poseParams.y > 0.1 && inst.poseParams.z < 0.5
                    let loD = cd - 72.0, hiD = cd + 72.0
                    var lo = 0, hi = ssForestTrees.count
                    while lo < hi {
                        let mid = (lo + hi) >> 1
                        if ssForestTrees[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
                    }
                    var tIdx = lo
                    while tIdx < ssForestTrees.count && ssForestTrees[tIdx].courseDistance <= hiD {
                        let tree = ssForestTrees[tIdx]
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 12.0 {
                            if isCurious { sawCuriousBearNearTree = true }
                            for (bindPt, label) in bearMuzzlePts {
                                let lp = ssBones[baseBoneIdx + LandAnimalBone.head.rawValue] * bindPt
                                let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                let bDist = hypot(wx - tree.x, wz - tree.z)
                                XCTAssertGreaterThanOrEqual(
                                    bDist, tree.trunkRadius,
                                    "SweetSpot ForestValley curious Bear \(label) at d=\(cd) riderD=\(rD) wt=\(wt) penetrated trunk: dist=\(bDist) < \(tree.trunkRadius)"
                                )
                            }
                        }
                        tIdx += 1
                    }
                }
                rD += 8.0 * 0.05
                wt += 0.05
            }
            XCTAssertTrue(sawCuriousBearNearTree, "SweetSpot ForestValley curious-bear regression must exercise a curious bear near a tree")
        }
        // Forest Valley Sweet Spot live fleeing Brachiosaurus curved-tail birch capsule check (29000..29310 m)
        do {
            let ssSim = WildlifeGroundAnimalSimulator()
            var rD: Float = 29000.0
            var wt: Double = 3625.0
            var sawFleeNearTree = false
            while rD < 29310.0 {
                let rS = sweetSpotCourse.sample(atDistance: Double(rD))
                ssSim.stepWithRig(
                    species: .brachiosaurus, plans: ssForestBrachPlans, course: sweetSpotCourse, terrainQuery: ssForestQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: 8.0, worldTime: wt, dt: 0.05,
                    minDist: rD - 120.0, maxDist: rD + 680.0, density: 1.0,
                    into: &ssInsts, outRigBones: &ssBones, emitRigBones: true
                )
                for (instIdx, inst) in ssInsts.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= ssBones.count else { continue }
                    let isFleeing = inst.poseParams.z > 0.5
                    let loD = cd - 72.0, hiD = cd + 72.0
                    var lo = 0, hi = ssForestTrees.count
                    while lo < hi {
                        let mid = (lo + hi) >> 1
                        if ssForestTrees[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
                    }
                    var tIdx = lo
                    while tIdx < ssForestTrees.count && ssForestTrees[tIdx].courseDistance <= hiD {
                        let tree = ssForestTrees[tIdx]
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 25.0 {
                            if isFleeing { sawFleeNearTree = true }
                            for check in brachRigChecks where check.label == "tailMid" || check.label == "tail2L" || check.label == "tail2R" || check.label == "tailTip" {
                                let lp = ssBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                let bDist = hypot(wx - tree.x, wz - tree.z)
                                XCTAssertGreaterThanOrEqual(
                                    bDist, tree.trunkRadius + check.pad * sc - 0.05,
                                    "SweetSpot ForestValley fleeing Brachiosaurus \(check.label) at d=\(cd) riderD=\(rD) wt=\(wt) clipped trunk: dist=\(bDist) < \(tree.trunkRadius + check.pad * sc)"
                                )
                            }
                        }
                        tIdx += 1
                    }
                }
                rD += 8.0 * 0.05
                wt += 0.05
            }
            XCTAssertTrue(sawFleeNearTree, "SweetSpot ForestValley curved-tail birch regression must actually exercise a fleeing Brachiosaurus near a tree")
        }
    }

    /// Fleeing hind-leg blended limbs (actual mesh vertices between two bones) must stay outside trunks.
    private func verifyFleeingHindLegsClearTrunks(
        _ cases: [(String, WildlifeSpecies, [GroundWalkPlan], Course, WildlifeTerrainQuery, Float, Double, [(b0: Int, b1: Int, w: Float, bind: SIMD4<Float>, label: String)])]
    ) {
        var insts: [WildlifeInstance] = []
        var bones: [simd_float4x4] = []
        for (hLabel, hSp, hPlans, hCourse, hQuery, snapD, snapWT, limbChecks) in cases {
            let rS = hCourse.sample(atDistance: Double(snapD))
            WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                species: hSp, plans: hPlans, course: hCourse, terrainQuery: hQuery,
                riderPos: rS.position, riderSpeed: 8.0, worldTime: snapWT,
                minDist: snapD - 120.0, maxDist: snapD + 680.0, density: 1.0,
                into: &insts, outRigBones: &bones, emitRigBones: true
            )
            var sawFleeNearTree = false
            for (instIdx, inst) in insts.enumerated() {
                let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                let cosY = cos(yaw), sinY = sin(yaw)
                let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                guard baseBoneIdx + LandAnimalRigSolver.boneCount <= bones.count else { continue }
                let isFleeing = inst.poseParams.z > 0.5 && inst.behaviorParams.w >= 0.99
                for tree in hQuery.treeFootprints where abs(tree.courseDistance - cd) <= 72.0 {
                    if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 25.0 {
                        if isFleeing { sawFleeNearTree = true }
                        for lc in limbChecks {
                            let p0 = bones[baseBoneIdx + lc.b0] * lc.bind
                            let p1 = bones[baseBoneIdx + lc.b1] * lc.bind
                            let lp = p0 * (1.0 - lc.w) + p1 * lc.w
                            let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                            let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                            let bDist = hypot(wx - tree.x, wz - tree.z)
                            XCTAssertGreaterThanOrEqual(
                                bDist, tree.trunkRadius,
                                "\(hLabel) \(lc.label) at d=\(cd) penetrated trunk: dist=\(bDist) < \(tree.trunkRadius)"
                            )
                        }
                    }
                }
            }
            XCTAssertTrue(sawFleeNearTree, "\(hLabel) regression must actually exercise a fleeing \(hSp) near a tree")
        }
    }

    /// Brachiosaurus shoulder / foreleg / rear-flank mesh vertices must stay outside trunks and, where flagged, conifer branches.
    private func verifyBrachiosaurusMeshVerticesClearTrees(
        _ cases: [(String, [GroundWalkPlan], Course, WildlifeTerrainQuery, Float, Double, Bool, Bool, [(b0: Int, b1: Int, w: Float, bind: SIMD4<Float>, label: String)])]
    ) {
        var insts: [WildlifeInstance] = []
        var bones: [simd_float4x4] = []
        for (fLabel, fPlans, fCourse, fQuery, snapD, snapWT, expectFlee, checkConiferBranch, pts) in cases {
            var sawFleeNearTree = false
            var sawNearConifer = false
            var snapProbes: [(d: Float, wt: Double)] = [(snapD, snapWT)]
            if fLabel == "Showcase_FV_brach_shoulder" {
                for plan in fPlans {
                    snapProbes.append((plan.courseDistance, snapWT))
                    snapProbes.append((plan.courseDistance, 0.0))
                }
            }
            for probe in snapProbes {
                let rS = fCourse.sample(atDistance: Double(probe.d))
                WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                    species: .brachiosaurus, plans: fPlans, course: fCourse, terrainQuery: fQuery,
                    riderPos: rS.position, riderSpeed: 8.0, worldTime: probe.wt,
                    minDist: probe.d - 120.0, maxDist: probe.d + 680.0, density: 1.0,
                    into: &insts, outRigBones: &bones, emitRigBones: true
                )
                for (instIdx, inst) in insts.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= bones.count else { continue }
                    let isFleeing = inst.poseParams.z > 0.5 && inst.behaviorParams.w >= 0.99
                    for tree in fQuery.treeFootprints where abs(tree.courseDistance - cd) <= 72.0 {
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 25.0 {
                            let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                            if isFleeing { sawFleeNearTree = true }
                            if isConifer { sawNearConifer = true }
                            for pt in pts {
                                let p0 = bones[baseBoneIdx + pt.b0] * pt.bind
                                let p1 = bones[baseBoneIdx + pt.b1] * pt.bind
                                let lp = p0 * (1.0 - pt.w) + p1 * pt.w
                                let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                let bDist = hypot(wx - tree.x, wz - tree.z)
                                XCTAssertGreaterThanOrEqual(
                                    bDist, tree.trunkRadius,
                                    "\(fLabel) \(pt.label) at d=\(cd) wt=\(probe.wt) penetrated trunk: dist=\(bDist) < \(tree.trunkRadius)"
                                )
                                if checkConiferBranch && isConifer {
                                    XCTAssertGreaterThanOrEqual(
                                        bDist, tree.groundRadius,
                                        "\(fLabel) \(pt.label) at d=\(cd) wt=\(probe.wt) penetrated conifer branch: dist=\(bDist) < \(tree.groundRadius)"
                                    )
                                }
                            }
                        }
                    }
                }
            }
            if expectFlee {
                XCTAssertTrue(sawFleeNearTree, "\(fLabel) regression must actually exercise a fleeing Brachiosaurus near a tree")
            }
            if checkConiferBranch {
                XCTAssertTrue(sawNearConifer, "\(fLabel) regression must actually exercise a Brachiosaurus near a conifer")
            }
        }
    }

    func testLargeAnimalsAvoidTreesInRoamingSweepAlpineHigh() throws {
        try verifyRoamingSweep(worldName: "AlpineHigh", worldData: LargeAnimalFixtures.alpine)
    }

    func testLargeAnimalsAvoidTreesInRoamingSweepForestValley() throws {
        try verifyRoamingSweep(worldName: "ForestValley", worldData: LargeAnimalFixtures.forest)
    }

    func testLargeAnimalsAvoidTreesInRoamingSweepRiverValley() throws {
        try verifyRoamingSweep(worldName: "RiverValley", worldData: LargeAnimalFixtures.valley)
    }

    /// Roaming-only snapshot sweep of one world: all Brachiosaurus/Triceratops corridor turnarounds & edge midpoints
    /// (tails, frill tips, snouts, brow horns) plus Bear/Stag/Ibex heads, antlers, and rumps against trunks and conifer woody branches.
    private func verifyRoamingSweep(worldName: String, worldData: NatureCourseData) throws {
        let course = LargeAnimalFixtures.course
        let brachRigChecks = LargeAnimalFixtures.brachRigChecks
        let tricRigChecks = LargeAnimalFixtures.tricRigChecks
        let stagAntlerChecks = LargeAnimalFixtures.stagAntlerChecks
        let bearRigChecks: [(bone: LandAnimalBone, bind: SIMD4<Float>, pad: Float, label: String)] = [
            (.head,   SIMD4<Float>( 0.00, 1.10, -1.64, 1.0), 0.04, "bearSnout"),
            (.pelvis, SIMD4<Float>( 0.00, 0.90,  0.96, 1.0), 0.20, "bearRump"),
            (.pelvis, SIMD4<Float>(-0.42, 1.03,  0.72, 1.0), 0.05, "bearHaunchL"),
            (.pelvis, SIMD4<Float>( 0.42, 1.03,  0.72, 1.0), 0.05, "bearHaunchR"),
            (.tail2,  SIMD4<Float>( 0.00, 0.90,  1.04, 1.0), 0.04, "bearStubTail")
        ]
        let ibexRigChecks: [(bone: LandAnimalBone, bind: SIMD4<Float>, pad: Float, label: String)] = [
            (.head,   SIMD4<Float>( 0.00, 1.17, -0.92, 1.0), 0.04, "ibexSnout")
        ]
        let farRiderPos = SIMD3<Float>(1e6, 0.0, 1e6)
        let wQuery = try XCTUnwrap(worldData.wildlife.terrainQuery)
        let trees = wQuery.treeFootprints
        // Mammal head, antler, and rump clearance against trunks & conifer branches across all generated plans
        for (mSp, mChecks) in [
            (WildlifeSpecies.bear, bearRigChecks),
            (.stag, stagAntlerChecks),
            (.ibex, ibexRigChecks)
        ] {
            let mPlans = worldData.wildlife.walkerPlans[mSp] ?? []
            var mInsts: [WildlifeInstance] = []
            var mBones: [simd_float4x4] = []
            for wtStep in stride(from: 0.0, through: 120.0, by: 4.0) {
                WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                    species: mSp, plans: mPlans, course: course, terrainQuery: wQuery,
                    riderPos: farRiderPos, riderSpeed: 0.0, worldTime: wtStep,
                    minDist: -100.0, maxDist: Float(course.totalDistance) + 100.0, density: 1.0,
                    into: &mInsts, outRigBones: &mBones, emitRigBones: true
                )
                for (instIdx, inst) in mInsts.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= mBones.count else { continue }
                    let loD = cd - 72.0, hiD = cd + 72.0
                    var lo = 0, hi = trees.count
                    while lo < hi {
                        let mid = (lo + hi) >> 1
                        if trees[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
                    }
                    var tIdx = lo
                    while tIdx < trees.count && trees[tIdx].courseDistance <= hiD {
                        let tree = trees[tIdx]
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 14.0 {
                            let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                            for check in mChecks {
                                let lp = mBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                let bDist = hypot(wx - tree.x, wz - tree.z)
                                XCTAssertGreaterThanOrEqual(
                                    bDist,
                                    tree.trunkRadius + check.pad * sc - 0.05,
                                    "\(worldName) \(mSp) \(check.label) at d=\(cd) wt=\(wtStep) penetrated trunk: dist=\(bDist) < \(tree.trunkRadius + check.pad * sc)"
                                )
                                if isConifer {
                                    XCTAssertGreaterThanOrEqual(
                                        bDist,
                                        tree.groundRadius - 0.15,
                                        "\(worldName) \(mSp) \(check.label) at d=\(cd) wt=\(wtStep) clipped conifer branch: dist=\(bDist) < \(tree.groundRadius - 0.15)"
                                    )
                                }
                            }
                        }
                        tIdx += 1
                    }
                }
            }
        }
        // Roaming dinosaur sweep (0..600 s @ 0.5 s) across every Brachiosaurus & Triceratops plan
        for (sp, checks) in [(WildlifeSpecies.brachiosaurus, brachRigChecks), (.triceratops, tricRigChecks)] {
            let plans = worldData.wildlife.walkerPlans[sp] ?? []
            var snapInsts: [WildlifeInstance] = []
            var snapBones: [simd_float4x4] = []
            for stepIdx in 0...1200 {
                let wt = Double(stepIdx) * 0.5
                WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                    species: sp, plans: plans, course: course, terrainQuery: wQuery,
                    riderPos: farRiderPos, riderSpeed: 0.0, worldTime: wt,
                    minDist: -100.0, maxDist: Float(course.totalDistance) + 100.0, density: 1.0,
                    into: &snapInsts, outRigBones: &snapBones, emitRigBones: true
                )
                for (instIdx, inst) in snapInsts.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= snapBones.count else { continue }
                    let loD = cd - 72.0, hiD = cd + 72.0
                    var lo = 0, hi = trees.count
                    while lo < hi {
                        let mid = (lo + hi) >> 1
                        if trees[mid].courseDistance < loD { lo = mid + 1 } else { hi = mid }
                    }
                    var tIdx = lo
                    while tIdx < trees.count && trees[tIdx].courseDistance <= hiD {
                        let tree = trees[tIdx]
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 25.0 {
                            let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                            for check in checks {
                                let lp = snapBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                let bDist = hypot(wx - tree.x, wz - tree.z)
                                XCTAssertGreaterThanOrEqual(
                                    bDist,
                                    tree.trunkRadius + check.pad * sc - 0.05,
                                    "\(worldName) roaming \(sp) \(check.label) at d=\(cd) wt=\(wt) clipped trunk: dist=\(bDist) < \(tree.trunkRadius + check.pad * sc)"
                                )
                                let checkBranch: Bool = (sp == .brachiosaurus)
                                    ? (check.label == "tailMid" || check.label == "tailTip")
                                    : (check.label == "tailMid" || check.label == "tailTip" || check.label == "frillTipL" || check.label == "frillTipR" || check.label == "snout" || check.label == "browHornL" || check.label == "browHornR")
                                if isConifer && checkBranch {
                                    XCTAssertGreaterThanOrEqual(
                                        bDist,
                                        tree.groundRadius - 0.15,
                                        "\(worldName) roaming \(sp) \(check.label) at d=\(cd) wt=\(wt) clipped conifer branch: dist=\(bDist) < \(tree.groundRadius - 0.15)"
                                    )
                                }
                            }
                        }
                        tIdx += 1
                    }
                }
            }
        }
    }

    func testLargeAnimalsAvoidTreesWhenReturningHomeOnFlatMeadow() throws {
        let flatCourse = LargeAnimalFixtures.flatMeadow
        let anchorD: Float = 260.0
        let s0 = flatCourse.sample(atDistance: Double(anchorD))
        let right2 = simd_normalize(SIMD2<Float>(s0.right.x, s0.right.z))
        let tangent2 = simd_normalize(SIMD2<Float>(s0.tangent.x, s0.tangent.z))
        let brachRigChecks = LargeAnimalFixtures.brachRigChecks
        // Verify flee -> return -> roaming transition produces no post-return pivot dance (> 0.35 rad yaw excursion)
        let flatOpenQuery = WildlifeTerrainQuery(
            evaluate: { sample, side, lat in
                let p = sample.position + sample.right * (side * lat)
                return (p, 0.0, false, 0.0, 0.0)
            },
            bridgeCrossings: [],
            tarns: [],
            hasRoadsidePosts: false,
            treeFootprints: []
        )
        let stagSpec = try XCTUnwrap(WildlifeSpecies.stag.groundWalkSpec)
        var flatWps: [GroundWalkWaypoint] = []
        let flatWalkStartD: Float = 220.0
        var flatCumArc: Float = 0.0
        var flatPrevPos: SIMD3<Float>? = nil
        for k in 0..<16 {
            let d = flatWalkStartD + Float(k) * 3.0
            let s = flatCourse.sample(atDistance: Double(d))
            let p = s.position + s.right * 16.0
            if let prev = flatPrevPos { flatCumArc += hypot(p.x - prev.x, p.z - prev.z) }
            flatPrevPos = p
            flatWps.append(GroundWalkWaypoint(
                position: p,
                yaw: atan2(s.tangent.x, -s.tangent.z),
                pitch: 0, crossSlope: 0, curvature: 0,
                arcLength: flatCumArc, courseDistance: d
            ))
        }
        let flatWalkPlan = GroundWalkPlan(
            species: .stag,
            waypoints: flatWps,
            isClosedLoop: false,
            totalLength: flatCumArc,
            courseDistance: flatWalkStartD + 24.0,
            minCourseDistance: flatWalkStartD,
            maxCourseDistance: flatWalkStartD + 45.0,
            scale: 1.0,
            cruiseSpeed: stagSpec.cruiseSpeed,
            swingAmp: stagSpec.swingAmp,
            duty: stagSpec.duty,
            turnRefRadius: stagSpec.turnRefRadius,
            turnFootRadius: hypot(stagSpec.halfStanceX, stagSpec.wheelbase * 0.5),
            maxTurnYawRate: 0.45,
            startArcOffset: 6.0,
            timeOffset: 0.0,
            boutWalkDuration: 24.0,
            boutPauseDuration: 4.0,
            rampDuration: 1.8,
            densityThreshold: 0.05,
            hueShift: 0.0,
            phaseSeed: 0.0
        )
        let returnSim = WildlifeGroundAnimalSimulator()
        var retOut: [WildlifeInstance] = []
        let sStart = WildlifeGroundWalkerEvaluator.evaluatePlan(flatWalkPlan, at: 0.0)
        var retTime: Double = 0.0
        var prevPhase: WildlifeGroundAnimalSimulator.BehaviorPhase = .roaming
        var enteredRoamingAfterReturn = false
        var lastPostReturnYaw: Float = 0.0
        var maxPostReturnFrameYaw: Float = 0.0
        var totalPostReturnYawDisp: Float = 0.0
        var postReturnFrames = 0
        for step in 0..<800 {
            let rD: Float = (step < 40) ? sStart.motionParams.w : (sStart.motionParams.w + 180.0)
            let rS = flatCourse.sample(atDistance: Double(min(Float(flatCourse.totalDistance - 10.0), rD)))
            let rPos = (step < 40) ? SIMD3<Float>(sStart.positionAndScale.x + 2.0, sStart.positionAndScale.y, sStart.positionAndScale.z + 2.0) : rS.position
            returnSim.step(
                species: .stag,
                plans: [flatWalkPlan],
                course: flatCourse,
                terrainQuery: flatOpenQuery,
                riderPos: rPos,
                riderDist: rD,
                riderSpeed: 8.0,
                worldTime: retTime,
                dt: 0.05,
                minDist: sStart.motionParams.w - 250,
                maxDist: sStart.motionParams.w + 250,
                density: 1.0,
                into: &retOut
            )
            let phase = returnSim.phases(for: .stag).first ?? .roaming
            if let inst = retOut.first {
                if prevPhase == .returning && phase == .roaming {
                    enteredRoamingAfterReturn = true
                    lastPostReturnYaw = inst.motionParams.x
                    postReturnFrames = 0
                } else if enteredRoamingAfterReturn && postReturnFrames < 25 {
                    let curYaw = inst.motionParams.x
                    let dy = abs(atan2(sin(curYaw - lastPostReturnYaw), cos(curYaw - lastPostReturnYaw)))
                    maxPostReturnFrameYaw = max(maxPostReturnFrameYaw, dy)
                    totalPostReturnYawDisp += dy
                    lastPostReturnYaw = curYaw
                    postReturnFrames += 1
                }
            }
            prevPhase = phase
            retTime += 0.05
        }
        XCTAssertTrue(enteredRoamingAfterReturn, "Walking animal should complete flee -> return -> roaming cycle")
        XCTAssertLessThan(maxPostReturnFrameYaw, 0.08, "Animal must not jump yaw on re-entering roaming (maxFrameYaw=\(maxPostReturnFrameYaw) rad)")
        XCTAssertLessThan(totalPostReturnYawDisp, 0.35, "Animal must not perform a post-return pivot dance on re-entering roaming (totalYawDisp=\(totalPostReturnYawDisp) rad)")

        // Return-alignment trunk safety: fleeing Brachiosaurus returning inside a ±0.85 rad wedge must never rotate head through a trunk!
        let brachSpec = try XCTUnwrap(WildlifeSpecies.brachiosaurus.groundWalkSpec)
        let brachStartPos = s0.position + s0.right * 20.0
        let cRet = cos(Float(0.85)), sRet = sin(Float(0.85))
        let retTreeL = SIMD2<Float>(brachStartPos.x, brachStartPos.z) + (right2 * cRet + tangent2 * sRet) * 8.0225
        let retTreeR = SIMD2<Float>(brachStartPos.x, brachStartPos.z) + (right2 * cRet - tangent2 * sRet) * 8.0225
        let retWedgeTrees = [
            WildlifeTreeFootprint(x: retTreeL.x, z: retTreeL.y, trunkRadius: 0.48, groundRadius: 1.95, canopyRadius: 2.65, courseDistance: anchorD - 2.0),
            WildlifeTreeFootprint(x: retTreeR.x, z: retTreeR.y, trunkRadius: 0.48, groundRadius: 1.95, canopyRadius: 2.65, courseDistance: anchorD + 2.0)
        ]
        let retWedgeQuery = WildlifeTerrainQuery(
            evaluate: { sample, side, lat in
                let p = sample.position + sample.right * (side * lat)
                return (p, 0.0, false, 0.0, 0.0)
            },
            bridgeCrossings: [], tarns: [], hasRoadsidePosts: false, treeFootprints: retWedgeTrees
        )
        let retBrachPlan = GroundWalkPlan(
            species: .brachiosaurus,
            waypoints: [GroundWalkWaypoint(position: brachStartPos, yaw: atan2(right2.x, -right2.y), pitch: 0, crossSlope: 0, curvature: 0, arcLength: 0, courseDistance: anchorD)],
            isClosedLoop: false, totalLength: 0, courseDistance: anchorD, minCourseDistance: anchorD, maxCourseDistance: anchorD,
            scale: 1.15, cruiseSpeed: brachSpec.cruiseSpeed, swingAmp: brachSpec.swingAmp, duty: brachSpec.duty,
            turnRefRadius: brachSpec.turnRefRadius, turnFootRadius: hypot(brachSpec.halfStanceX, brachSpec.wheelbase * 0.5) * 1.15,
            maxTurnYawRate: 0.3, startArcOffset: 0, timeOffset: 0, boutWalkDuration: 0, boutPauseDuration: 10, rampDuration: 1,
            densityThreshold: 0.05, hueShift: 0, phaseSeed: 0
        )
        let retWedgeSim = WildlifeGroundAnimalSimulator()
        var retWedgeOut: [WildlifeInstance] = []
        var retWedgeBones: [simd_float4x4] = []
        var minRetHeadTrunkDist: Float = .greatestFiniteMagnitude
        for frame in 0..<800 {
            let wt = Double(frame) * 0.05
            let rD: Float = (frame < 150) ? (anchorD - 16.0 + Float(frame) * 0.05 * 2.5) : (anchorD + 160.0)
            let rS = flatCourse.sample(atDistance: Double(max(5.0, min(Float(flatCourse.totalDistance - 5.0), rD))))
            retWedgeSim.stepWithRig(
                species: .brachiosaurus, plans: [retBrachPlan], course: flatCourse, terrainQuery: retWedgeQuery,
                riderPos: rS.position, riderDist: rD, riderSpeed: 10.0, worldTime: wt, dt: 0.05,
                minDist: anchorD - 250, maxDist: anchorD + 250, density: 1.0,
                into: &retWedgeOut, outRigBones: &retWedgeBones, emitRigBones: true
            )
            if let inst = retWedgeOut.first, retWedgeBones.count >= LandAnimalRigSolver.boneCount {
                let yaw = inst.motionParams.x, cosY = cos(yaw), sinY = sin(yaw), sc = inst.positionAndScale.w
                for check in brachRigChecks {
                    let lp = retWedgeBones[check.bone.rawValue] * check.bind
                    let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                    let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                    for tree in retWedgeTrees {
                        minRetHeadTrunkDist = min(minRetHeadTrunkDist, hypot(wx - tree.x, wz - tree.z))
                    }
                }
            }
        }
        XCTAssertGreaterThanOrEqual(minRetHeadTrunkDist, 0.48 - 0.02, "Returning Brachiosaurus must never rotate head/tail through blocked wedge trunks (minDist=\(minRetHeadTrunkDist)m)")

        // Blocked-return non-freeze: place two trees on the roadward left side of a walking Brachiosaurus's home spot
        // so it flees freely outward (+right2), returns straight back to home (~pi/2 off path yaw), and has BOTH
        // alignment pivot arcs blocked while in view (>6s). Must stay in `.returning` (never freezing in `.roaming`)
        // and resume walking cleanly once the rider rides out of view.
        let freezeHomePos = s0.position + s0.right * 24.0
        let freezeHomeXZ = SIMD2<Float>(freezeHomePos.x, freezeHomePos.z)
        let freezeBlockTreeFwd = freezeHomeXZ + (tangent2 * 0.55 - right2 * 0.83) * 8.0
        let freezeBlockTreeAft = freezeHomeXZ + (-tangent2 * 0.55 - right2 * 0.83) * 8.0
        let freezeBlockTrees = [
            WildlifeTreeFootprint(x: freezeBlockTreeAft.x, z: freezeBlockTreeAft.y, trunkRadius: 0.55, groundRadius: 0.65, canopyRadius: 2.20, courseDistance: anchorD - 4.4),
            WildlifeTreeFootprint(x: freezeBlockTreeFwd.x, z: freezeBlockTreeFwd.y, trunkRadius: 0.55, groundRadius: 0.65, canopyRadius: 2.20, courseDistance: anchorD + 4.4)
        ]
        let freezeBlockQuery = WildlifeTerrainQuery(
            evaluate: { sample, side, lat in
                let p = sample.position + sample.right * (side * lat)
                return (p, 0.0, false, 0.0, 0.0)
            },
            bridgeCrossings: [], tarns: [], hasRoadsidePosts: false, treeFootprints: freezeBlockTrees
        )
        var walkBrachWps: [GroundWalkWaypoint] = []
        var walkBrachArc: Float = 0.0
        var prevBrachWP: SIMD3<Float>? = nil
        for k in 0..<36 {
            let d = anchorD + Float(k) * 3.5
            let s = flatCourse.sample(atDistance: Double(d))
            let p = s.position + s.right * 24.0
            if let prev = prevBrachWP { walkBrachArc += hypot(p.x - prev.x, p.z - prev.z) }
            prevBrachWP = p
            walkBrachWps.append(GroundWalkWaypoint(
                position: p, yaw: atan2(s.tangent.x, -s.tangent.z),
                pitch: 0, crossSlope: 0, curvature: 0, arcLength: walkBrachArc, courseDistance: d
            ))
        }
        let walkBrachPlan = GroundWalkPlan(
            species: .brachiosaurus, waypoints: walkBrachWps, isClosedLoop: false, totalLength: walkBrachArc,
            courseDistance: anchorD + 60.0, minCourseDistance: anchorD, maxCourseDistance: anchorD + 122.5,
            scale: 1.15, cruiseSpeed: brachSpec.cruiseSpeed, swingAmp: brachSpec.swingAmp, duty: brachSpec.duty,
            turnRefRadius: brachSpec.turnRefRadius, turnFootRadius: hypot(brachSpec.halfStanceX, brachSpec.wheelbase * 0.5) * 1.15,
            maxTurnYawRate: 0.3, startArcOffset: 0.0, timeOffset: 0.0, boutWalkDuration: 120.0, boutPauseDuration: 2.0,
            rampDuration: 1.0, densityThreshold: 0.05, hueShift: 0.0, phaseSeed: 0.0
        )
        let freezeSim = WildlifeGroundAnimalSimulator()
        var freezeOut: [WildlifeInstance] = []
        var freezeWT: Double = 0.0
        // 1. Scare Brachiosaurus into fleeing outward, then ride to anchorD + 115 (in view: minDist = anchorD - 25)
        //    and hold long enough (>25s) for it to walk back home and sit blocked on both pivot arcs past blockedTimer >= 6.0.
        var freezeRD = anchorD - 2.0
        for frame in 0..<900 {
            if frame < 234 {
                freezeRD = min(anchorD + 115.0, freezeRD + 10.0 * 0.05)
            }
            let rS = flatCourse.sample(atDistance: Double(min(Float(flatCourse.totalDistance - 5.0), freezeRD)))
            freezeSim.step(
                species: .brachiosaurus, plans: [walkBrachPlan], course: flatCourse, terrainQuery: freezeBlockQuery,
                riderPos: rS.position, riderDist: freezeRD, riderSpeed: frame < 234 ? 10.0 : 0.0, worldTime: freezeWT, dt: 0.05,
                minDist: freezeRD - 140, maxDist: freezeRD + 220, density: 1.0, into: &freezeOut
            )
            freezeWT += 0.05
        }
        // Assert it actually arrived near home, is still misaligned (>0.28 rad) because both pivot arcs are blocked,
        // and remained in `.returning` past the 6s blocked timer (fails immediately if `homeYawErr < 0.28` guard is removed).
        let blockedInst = try XCTUnwrap(freezeOut.first)
        let blockedDistHome = hypot(blockedInst.positionAndScale.x - freezeHomePos.x, blockedInst.positionAndScale.z - freezeHomePos.z)
        let homePathYaw = atan2(tangent2.x, -tangent2.y)
        let blockedYawErr = abs(atan2(sin(homePathYaw - blockedInst.motionParams.x), cos(homePathYaw - blockedInst.motionParams.x)))
        XCTAssertLessThan(blockedDistHome, 2.2, "Returning Brachiosaurus should have arrived near home before alignment block (dist=\(blockedDistHome)m)")
        XCTAssertGreaterThan(blockedYawErr, 0.28, "Returning Brachiosaurus should remain misaligned while both pivot arcs are trunk-blocked (yawErr=\(blockedYawErr)rad)")
        XCTAssertEqual(freezeSim.phases(for: .brachiosaurus).first, .returning, "Blocked misaligned returning Brachiosaurus must stay in .returning past 6s instead of freezing permanently in .roaming")
        // 2. Continue riding smoothly forward (no scrub!) until the Brachiosaurus passes behind minDist so the
        //    out-of-view reset runs while the plan is still inside scanMin..scanMax.
        while freezeRD < anchorD + 280.0 {
            freezeRD += 10.0 * 0.05
            let rS = flatCourse.sample(atDistance: Double(min(Float(flatCourse.totalDistance - 5.0), freezeRD)))
            freezeSim.step(
                species: .brachiosaurus, plans: [walkBrachPlan], course: flatCourse, terrainQuery: freezeBlockQuery,
                riderPos: rS.position, riderDist: freezeRD, riderSpeed: 10.0, worldTime: freezeWT, dt: 0.05,
                minDist: freezeRD - 140, maxDist: freezeRD + 220, density: 1.0, into: &freezeOut
            )
            freezeWT += 0.05
        }
        XCTAssertEqual(freezeSim.phases(for: .brachiosaurus).first, .roaming, "Blocked returning walking Brachiosaurus must reset back to .roaming once behind the render window")
        // 3. Observe the Brachiosaurus walking cleanly along its corridor (rider stays at anchorD + 280, >135m curiosity range, zero scrub).
        let farRS = flatCourse.sample(atDistance: Double(min(Float(flatCourse.totalDistance - 5.0), freezeRD)))
        var obsPos0: SIMD2<Float>? = nil
        var obsPos1: SIMD2<Float>? = nil
        for k in 0..<80 {
            freezeSim.step(
                species: .brachiosaurus, plans: [walkBrachPlan], course: flatCourse, terrainQuery: freezeBlockQuery,
                riderPos: farRS.position, riderDist: freezeRD, riderSpeed: 0.0, worldTime: freezeWT, dt: 0.05,
                minDist: anchorD - 20, maxDist: anchorD + 300, density: 1.0, into: &freezeOut
            )
            if let inst = freezeOut.first {
                let p = SIMD2<Float>(inst.positionAndScale.x, inst.positionAndScale.z)
                if k == 0 { obsPos0 = p }
                obsPos1 = p
            }
            freezeWT += 0.05
        }
        let resumedDist = (obsPos0 != nil && obsPos1 != nil) ? simd_distance(obsPos0!, obsPos1!) : 0.0
        XCTAssertGreaterThan(resumedDist, 2.0, "Blocked returning walking Brachiosaurus must resume walking after leaving render window instead of freezing permanently (moved=\(resumedDist)m)")

        // Returning mammal pivot-alignment trunk safety (Flat Meadow bear at 260 m, lat 11 m, heading tangent + 0.6 rad,
        // birch 1.55 m away at tangent + 2.3 rad with trunkRadius = 0.42 m): returning bear must choose trunk-clear pivot arc.
        do {
            let bearSpec = try XCTUnwrap(WildlifeSpecies.bear.groundWalkSpec)
            let s260 = flatCourse.sample(atDistance: 260.0)
            let t260 = simd_normalize(SIMD2<Float>(s260.tangent.x, s260.tangent.z))
            let bearHomePos = s260.position + s260.right * 11.0
            let bearHomeXZ = SIMD2<Float>(bearHomePos.x, bearHomePos.z)
            let tangYaw = atan2(t260.x, -t260.y)
            let bearHomeYaw = tangYaw + 0.6
            let birchYaw = tangYaw + 2.3
            let birchDir = SIMD2<Float>(sin(birchYaw), -cos(birchYaw))
            let birchPos = bearHomeXZ + birchDir * 1.55
            let birchTree = WildlifeTreeFootprint(x: birchPos.x, z: birchPos.y, trunkRadius: 0.42, groundRadius: 0.56, canopyRadius: 1.50, courseDistance: 260.0)
            let bearRetQuery = WildlifeTerrainQuery(
                evaluate: { sample, side, lat in
                    let p = sample.position + sample.right * (side * lat)
                    return (p, 0.0, false, 0.0, 0.0)
                },
                bridgeCrossings: [], tarns: [], hasRoadsidePosts: false, treeFootprints: [birchTree]
            )
            let bearRetPlan = GroundWalkPlan(
                species: .bear,
                waypoints: [GroundWalkWaypoint(position: bearHomePos, yaw: bearHomeYaw, pitch: 0, crossSlope: 0, curvature: 0, arcLength: 0, courseDistance: 260.0)],
                isClosedLoop: false, totalLength: 0, courseDistance: 260.0, minCourseDistance: 260.0, maxCourseDistance: 260.0,
                scale: 1.0, cruiseSpeed: bearSpec.cruiseSpeed, swingAmp: bearSpec.swingAmp, duty: bearSpec.duty,
                turnRefRadius: bearSpec.turnRefRadius, turnFootRadius: hypot(bearSpec.halfStanceX, bearSpec.wheelbase * 0.5),
                maxTurnYawRate: 0.9, startArcOffset: 0, timeOffset: 0, boutWalkDuration: 0, boutPauseDuration: 10, rampDuration: 1,
                densityThreshold: 0.05, hueShift: 0, phaseSeed: 0
            )
            let bearRetSim = WildlifeGroundAnimalSimulator()
            var bearRetOut: [WildlifeInstance] = []
            var bearRetBones: [simd_float4x4] = []
            var sawBearReturn = false
            var minBearMuzzleDist: Float = .greatestFiniteMagnitude
            for frame in 0..<450 {
                let wt = Double(frame) * 0.05
                let rD = min(Float(375.0), 260.0 + Float(frame) * 0.5)
                let rS = flatCourse.sample(atDistance: Double(rD))
                bearRetSim.stepWithRig(
                    species: .bear, plans: [bearRetPlan], course: flatCourse, terrainQuery: bearRetQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: 10.0, worldTime: wt, dt: 0.05,
                    minDist: 100.0, maxDist: 500.0, density: 1.0,
                    into: &bearRetOut, outRigBones: &bearRetBones, emitRigBones: true
                )
                if bearRetSim.phases(for: .bear).first == .returning { sawBearReturn = true }
                if let inst = bearRetOut.first, bearRetBones.count >= LandAnimalRigSolver.boneCount {
                    let yaw = inst.motionParams.x, cosY = cos(yaw), sinY = sin(yaw), sc = inst.positionAndScale.w
                    for bindPt in [
                        SIMD4<Float>(-0.07750001, 1.2609761, -1.4088295, 1.0),
                        SIMD4<Float>( 0.07750001, 1.2609761, -1.4088295, 1.0),
                        SIMD4<Float>( 0.00000000, 1.1100000, -1.7080000, 1.0)
                    ] {
                        let lp = bearRetBones[LandAnimalBone.head.rawValue] * bindPt
                        let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                        let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                        minBearMuzzleDist = min(minBearMuzzleDist, hypot(wx - birchTree.x, wz - birchTree.z))
                    }
                }
            }
            XCTAssertTrue(sawBearReturn, "Returning bear pivot regression must exercise the .returning phase")
            XCTAssertGreaterThanOrEqual(minBearMuzzleDist, birchTree.trunkRadius, "Returning bear must never pivot its muzzle through an adjacent birch trunk (minDist=\(minBearMuzzleDist)m < \(birchTree.trunkRadius)m)")
        }

        // Walking grouse full beak-to-tail clearance: scale-1.29 grouse must reject a scale-0.82 twin-birch at (0.24, 0.685)
        // whose trunk would otherwise overlap the solved tail vertex (0.175, 0.66, 0.52).
        do {
            let grouseBirch = WildlifeTreeFootprint(x: 0.24, z: 0.685, trunkRadius: 0.5084, groundRadius: 0.5576, canopyRadius: 1.50, courseDistance: 100.0)
            let grouseClear = WildlifeSpecies.walkingBird.treeClearanceRadius(for: grouseBirch, scale: 1.29)
            let centerDist = hypot(grouseBirch.x, grouseBirch.z)
            XCTAssertGreaterThan(grouseClear, centerDist, "Walking grouse clearance (\(grouseClear)m) must reject a birch at \(centerDist)m that intersects its tail")
            // Any placement accepted at distance == grouseClear keeps the tail vertex (0.175, 0.52) outside trunkRadius for every yaw
            let maxTailReach = hypot(Float(0.175), Float(0.52)) * 1.29
            XCTAssertGreaterThan(grouseClear - maxTailReach, grouseBirch.trunkRadius, "Accepted walking grouse clearance must keep tail tip clear of trunkRadius in all headings")
        }

        // Returning Brachiosaurus pivot-retry & blocked-flee tail capsule safety (Flat Meadow: scale 1, lat 20 m, heading tangent + 4.4 rad):
        //   - Birch at 8.3 m, bearing tangent + 1.6 rad: tail2R must never clip trunk during return pivot retry
        //   - Birch at 9.92 m, bearing tangent + 1.03 rad: blocked fleeing Brachiosaurus must never ramp gait and swing tailTip into trunk
        for (bLabel, birchBearOff, birchDist, expectReturn) in [
            ("pivot_retry_8.3m", Float(1.6), Float(8.3), true),
            ("blocked_flee_9.92m", Float(1.03), Float(9.92), false)
        ] {
            let s260 = flatCourse.sample(atDistance: 260.0)
            let t260 = simd_normalize(SIMD2<Float>(s260.tangent.x, s260.tangent.z))
            let brachHomePos = s260.position + s260.right * 20.0
            let brachHomeXZ = SIMD2<Float>(brachHomePos.x, brachHomePos.z)
            let tangYaw = atan2(t260.x, -t260.y)
            let brachHomeYaw = tangYaw + 4.4
            let birchYaw = tangYaw + birchBearOff
            let birchPos = brachHomeXZ + SIMD2<Float>(sin(birchYaw), -cos(birchYaw)) * birchDist
            let birchTree = WildlifeTreeFootprint(x: birchPos.x, z: birchPos.y, trunkRadius: 0.42, groundRadius: 0.52, canopyRadius: 2.05, courseDistance: 260.0)
            let brachRetQuery = WildlifeTerrainQuery(
                evaluate: { sample, side, lat in
                    let p = sample.position + sample.right * (side * lat)
                    return (p, 0.0, false, 0.0, 0.0)
                },
                bridgeCrossings: [], tarns: [], hasRoadsidePosts: false, treeFootprints: [birchTree]
            )
            let brachRetPlan = GroundWalkPlan(
                species: .brachiosaurus,
                waypoints: [GroundWalkWaypoint(position: brachHomePos, yaw: brachHomeYaw, pitch: 0, crossSlope: 0, curvature: 0, arcLength: 0, courseDistance: 260.0)],
                isClosedLoop: false, totalLength: 0, courseDistance: 260.0, minCourseDistance: 260.0, maxCourseDistance: 260.0,
                scale: 1.0, cruiseSpeed: brachSpec.cruiseSpeed, swingAmp: brachSpec.swingAmp, duty: brachSpec.duty,
                turnRefRadius: brachSpec.turnRefRadius, turnFootRadius: hypot(brachSpec.halfStanceX, brachSpec.wheelbase * 0.5),
                maxTurnYawRate: 0.3, startArcOffset: 0, timeOffset: 0, boutWalkDuration: 0, boutPauseDuration: 10, rampDuration: 1,
                densityThreshold: 0.05, hueShift: 0, phaseSeed: 0
            )
            let brachRetSim = WildlifeGroundAnimalSimulator()
            var brachRetOut: [WildlifeInstance] = []
            var brachRetBones: [simd_float4x4] = []
            var sawBrachReturn = false
            var sawBrachFlee = false
            var minBrachTailDist: Float = .greatestFiniteMagnitude
            for frame in 0..<520 {
                let wt = Double(frame) * 0.05
                let rD = min(Float(375.0), 260.0 + Float(frame) * 0.5)
                let rS = flatCourse.sample(atDistance: Double(rD))
                brachRetSim.stepWithRig(
                    species: .brachiosaurus, plans: [brachRetPlan], course: flatCourse, terrainQuery: brachRetQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: 10.0, worldTime: wt, dt: 0.05,
                    minDist: 100.0, maxDist: 500.0, density: 1.0,
                    into: &brachRetOut, outRigBones: &brachRetBones, emitRigBones: true
                )
                let curPhase = brachRetSim.phases(for: .brachiosaurus).first
                if curPhase == .returning { sawBrachReturn = true }
                if curPhase == .fleeing { sawBrachFlee = true }
                if let inst = brachRetOut.first, brachRetBones.count >= LandAnimalRigSolver.boneCount {
                    let yaw = inst.motionParams.x, cosY = cos(yaw), sinY = sin(yaw), sc = inst.positionAndScale.w
                    for check in brachRigChecks where check.label == "tailMid" || check.label == "tail2L" || check.label == "tail2R" || check.label == "tailTip" {
                        let lp = brachRetBones[check.bone.rawValue] * check.bind
                        let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                        let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                        minBrachTailDist = min(minBrachTailDist, hypot(wx - birchTree.x, wz - birchTree.z))
                    }
                }
            }
            if expectReturn {
                XCTAssertTrue(sawBrachReturn, "Returning Brachiosaurus \(bLabel) regression must exercise .returning")
            } else {
                XCTAssertTrue(sawBrachFlee, "Blocked fleeing Brachiosaurus \(bLabel) regression must exercise .fleeing")
            }
            XCTAssertGreaterThanOrEqual(minBrachTailDist, birchTree.trunkRadius, "Brachiosaurus \(bLabel) must never sweep tail through adjacent birch trunk (minDist=\(minBrachTailDist)m < \(birchTree.trunkRadius)m)")
        }
    }

    func testLargeAnimalsAvoidTreesInPinnedShowcaseReturnAndFleeRegressions() throws {
        let course = LargeAnimalFixtures.course
        let alpineData = LargeAnimalFixtures.alpine
        let forestData = LargeAnimalFixtures.forest
        let brachRigChecks = LargeAnimalFixtures.brachRigChecks
        let tricRigChecks = LargeAnimalFixtures.tricRigChecks
        let stagAntlerChecks = LargeAnimalFixtures.stagAntlerChecks
        let forestQuery = try XCTUnwrap(forestData.wildlife.terrainQuery)
        let forestTrees = forestQuery.treeFootprints
        let alpineQuery = try XCTUnwrap(alpineData.wildlife.terrainQuery)

        // Forest Valley Arcade Showcase returning Brachiosaurus relaxed-tail & emergency-shoulder conifer clearance
        //   - startD = 6300 m, startWT = 1050 s, 6 m/s, 20 fps (conifer at d = 6504 m)
        //   - startD = 6250.167 m, startWT = 1041.85 s, 6 m/s, 20 fps (emergency shoulder vs conifer at d = 6489.5 m)
        for (fvLabel, fvStartD, fvStartWT, fvEndD, targetTreeD) in [
            ("returning_tail_6300", Float(6300.0), Double(1050.0), Float(6560.0), Float(6504.0)),
            ("returning_shoulder_6250", Float(6250.167), Double(1041.85), Float(6525.0), Float(6489.5))
        ] {
            let fvBrachPlans = forestData.wildlife.walkerPlans[.brachiosaurus] ?? []
            let fvSim = WildlifeGroundAnimalSimulator()
            var fvOut: [WildlifeInstance] = []
            var fvBones: [simd_float4x4] = []
            var rD = fvStartD
            var wt = fvStartWT
            var sawReturningNearConifer = false
            while rD < fvEndD {
                let rS = course.sample(atDistance: Double(rD))
                fvSim.stepWithRig(
                    species: .brachiosaurus, plans: fvBrachPlans, course: course, terrainQuery: forestQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: 6.0, worldTime: wt, dt: 0.05,
                    minDist: rD - 120.0, maxDist: rD + 680.0, density: 1.0,
                    into: &fvOut, outRigBones: &fvBones, emitRigBones: true
                )
                let phases = fvSim.phases(for: .brachiosaurus)
                let anyReturning = phases.contains(.returning)
                for (instIdx, inst) in fvOut.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= fvBones.count else { continue }
                    for tree in forestTrees where abs(tree.courseDistance - cd) <= 72.0 {
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 25.0 {
                            let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                            if isConifer && anyReturning && abs(tree.courseDistance - targetTreeD) < 15.0 {
                                sawReturningNearConifer = true
                            }
                            if isConifer {
                                for check in brachRigChecks where check.label == "shoulder" || check.label == "tailMid" || check.label == "tail2L" || check.label == "tail2R" || check.label == "tailTip" {
                                    let lp = fvBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                    let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                    let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                    let bDist = hypot(wx - tree.x, wz - tree.z)
                                    XCTAssertGreaterThanOrEqual(
                                        bDist, tree.groundRadius - 0.15,
                                        "ForestValley \(fvLabel) Brachiosaurus \(check.label) at d=\(cd) riderD=\(rD) wt=\(wt) entered conifer branch: dist=\(bDist) < \(tree.groundRadius - 0.15)"
                                    )
                                }
                            }
                        }
                    }
                }
                rD += 6.0 * 0.05
                wt += 0.05
            }
            XCTAssertTrue(sawReturningNearConifer, "ForestValley \(fvLabel) regression must exercise returning near conifer d=\(targetTreeD) m")
        }

        // Forest Valley Arcade Showcase returning Triceratops curved-head brow-horn trunk clearance
        // (startD = 1260.009 m, startWT = 210 s, 6 m/s, 20 fps, checking trunk at d = 1458 m)
        do {
            let fvTricPlans = forestData.wildlife.walkerPlans[.triceratops] ?? []
            let tricSim = WildlifeGroundAnimalSimulator()
            var tOut: [WildlifeInstance] = []
            var tBones: [simd_float4x4] = []
            var rD: Float = 1260.009
            var wt: Double = 210.0
            var sawReturningNearTarget = false
            while rD < 1545.0 {
                let rS = course.sample(atDistance: Double(rD))
                tricSim.stepWithRig(
                    species: .triceratops, plans: fvTricPlans, course: course, terrainQuery: forestQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: 6.0, worldTime: wt, dt: 0.05,
                    minDist: rD - 120.0, maxDist: rD + 680.0, density: 1.0,
                    into: &tOut, outRigBones: &tBones, emitRigBones: true
                )
                let anyReturning = tricSim.phases(for: .triceratops).contains(.returning)
                for (instIdx, inst) in tOut.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= tBones.count else { continue }
                    for tree in forestTrees where abs(tree.courseDistance - cd) <= 72.0 {
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 18.0 {
                            if anyReturning && abs(tree.courseDistance - 1458.0) < 15.0 {
                                sawReturningNearTarget = true
                            }
                            for check in tricRigChecks where check.label == "browHornL" || check.label == "browHornR" || check.label == "snout" {
                                let lp = tBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                let bDist = hypot(wx - tree.x, wz - tree.z)
                                XCTAssertGreaterThanOrEqual(
                                    bDist, tree.trunkRadius,
                                    "ForestValley returning Triceratops \(check.label) at d=\(cd) riderD=\(rD) wt=\(wt) penetrated trunk: dist=\(bDist) < \(tree.trunkRadius)"
                                )
                            }
                        }
                    }
                }
                rD += 6.0 * 0.05
                wt += 0.05
            }
            XCTAssertTrue(sawReturningNearTarget, "ForestValley returning Triceratops brow-horn regression must exercise returning near d=1458 m trunk")
        }

        // Alpine High Arcade Showcase fleeing Brachiosaurus curved-head running-extension trunk clearance
        // (startD = 2940 m, startWT = 0 s, 7 m/s, 20 fps, checking trunk at d = 3112 m)
        do {
            let ahBrachPlans = alpineData.wildlife.walkerPlans[.brachiosaurus] ?? []
            let ahTrees = alpineQuery.treeFootprints
            let ahSim = WildlifeGroundAnimalSimulator()
            var ahOut: [WildlifeInstance] = []
            var ahBones: [simd_float4x4] = []
            var rD: Float = 2940.0
            var wt: Double = 0.0
            var sawFleeNear3112 = false
            while rD < 3145.0 {
                let rS = course.sample(atDistance: Double(rD))
                ahSim.stepWithRig(
                    species: .brachiosaurus, plans: ahBrachPlans, course: course, terrainQuery: alpineQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: 7.0, worldTime: wt, dt: 0.05,
                    minDist: rD - 120.0, maxDist: rD + 680.0, density: 1.0,
                    into: &ahOut, outRigBones: &ahBones, emitRigBones: true
                )
                let anyFlee = ahSim.phases(for: .brachiosaurus).contains(.fleeing)
                for (instIdx, inst) in ahOut.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= ahBones.count else { continue }
                    for tree in ahTrees where abs(tree.courseDistance - cd) <= 72.0 {
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 25.0 {
                            if anyFlee && abs(tree.courseDistance - 3112.0) < 15.0 {
                                sawFleeNear3112 = true
                            }
                            for check in brachRigChecks where check.label == "head" || check.label == "neck" {
                                let lp = ahBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                let bDist = hypot(wx - tree.x, wz - tree.z)
                                XCTAssertGreaterThanOrEqual(
                                    bDist, tree.trunkRadius,
                                    "AlpineHigh fleeing Brachiosaurus \(check.label) at d=\(cd) riderD=\(rD) wt=\(wt) entered trunk: dist=\(bDist) < \(tree.trunkRadius)"
                                )
                            }
                        }
                    }
                }
                rD += 7.0 * 0.05
                wt += 0.05
            }
            XCTAssertTrue(sawFleeNear3112, "AlpineHigh fleeing Brachiosaurus curved-head regression must exercise fleeing near d=3112 m tree")
        }

        // Forest Valley Arcade Showcase returning Triceratops conifer tail coverage (8 m/s wt=12 s & 7 m/s wt=0 s,
        // checking conifer at d = 167.5 m for both return-pause gait and stationary idle tail sway).
        for (tLabel, tSpeed, tStartWT) in [("8ms_wt12", Float(8.0), Double(12.0)), ("7ms_wt0", Float(7.0), Double(0.0))] {
            let fvTricPlans = forestData.wildlife.walkerPlans[.triceratops] ?? []
            let tSim = WildlifeGroundAnimalSimulator()
            var tOut: [WildlifeInstance] = []
            var tBones: [simd_float4x4] = []
            var rD: Float = 15.0
            var wt = tStartWT
            var sawReturningNear167 = false
            while rD < 245.0 {
                let rS = course.sample(atDistance: Double(rD))
                tSim.stepWithRig(
                    species: .triceratops, plans: fvTricPlans, course: course, terrainQuery: forestQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: tSpeed, worldTime: wt, dt: 0.05,
                    minDist: rD - 120.0, maxDist: rD + 680.0, density: 1.0,
                    into: &tOut, outRigBones: &tBones, emitRigBones: true
                )
                let anyReturning = tSim.phases(for: .triceratops).contains(.returning)
                for (instIdx, inst) in tOut.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= tBones.count else { continue }
                    for tree in forestTrees where abs(tree.courseDistance - cd) <= 72.0 {
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 25.0 {
                            let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                            if isConifer && anyReturning && abs(tree.courseDistance - 167.5) < 15.0 {
                                sawReturningNear167 = true
                            }
                            if isConifer {
                                for check in tricRigChecks where check.label == "tailMid" || check.label == "tailTip" {
                                    let lp = tBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                    let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                    let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                    let bDist = hypot(wx - tree.x, wz - tree.z)
                                    XCTAssertGreaterThanOrEqual(
                                        bDist, tree.groundRadius - 0.15,
                                        "ForestValley \(tLabel) Triceratops \(check.label) at d=\(cd) riderD=\(rD) wt=\(wt) entered conifer branch: dist=\(bDist) < \(tree.groundRadius - 0.15)"
                                    )
                                }
                            }
                        }
                    }
                }
                rD += tSpeed * 0.05
                wt += 0.05
            }
            XCTAssertTrue(sawReturningNear167, "ForestValley \(tLabel) Triceratops coverage must exercise returning near d=167.5 m conifer")
        }

        // Forest Valley Arcade Showcase returning Stag idle grazing/antler conifer clearance
        // (7 m/s, 20 fps around d = 4474 m conifer)
        do {
            let fvStagPlans = forestData.wildlife.walkerPlans[.stag] ?? []
            let sSim = WildlifeGroundAnimalSimulator()
            var sOut: [WildlifeInstance] = []
            var sBones: [simd_float4x4] = []
            var rD: Float = 4350.0
            var wt: Double = Double((4350.0 - 15.0) / 7.0)
            var sawStagReturningNear4474 = false
            while rD < 4630.0 {
                let rS = course.sample(atDistance: Double(rD))
                sSim.stepWithRig(
                    species: .stag, plans: fvStagPlans, course: course, terrainQuery: forestQuery,
                    riderPos: rS.position, riderDist: rD, riderSpeed: 7.0, worldTime: wt, dt: 0.05,
                    minDist: rD - 120.0, maxDist: rD + 680.0, density: 1.0,
                    into: &sOut, outRigBones: &sBones, emitRigBones: true
                )
                let anyReturning = sSim.phases(for: .stag).contains(.returning)
                for (instIdx, inst) in sOut.enumerated() {
                    let cd = inst.motionParams.w, sc = inst.positionAndScale.w, yaw = inst.motionParams.x
                    let cosY = cos(yaw), sinY = sin(yaw)
                    let baseBoneIdx = instIdx * LandAnimalRigSolver.boneCount
                    guard baseBoneIdx + LandAnimalRigSolver.boneCount <= sBones.count else { continue }
                    for tree in forestTrees where abs(tree.courseDistance - cd) <= 72.0 {
                        if hypot(inst.positionAndScale.x - tree.x, inst.positionAndScale.z - tree.z) < 16.0 {
                            let isConifer = tree.groundRadius > tree.trunkRadius + 0.5
                            if isConifer && anyReturning && abs(tree.courseDistance - 4474.0) < 15.0 {
                                sawStagReturningNear4474 = true
                            }
                            if isConifer {
                                for check in stagAntlerChecks {
                                    let lp = sBones[baseBoneIdx + check.bone.rawValue] * check.bind
                                    let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                                    let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                                    let bDist = hypot(wx - tree.x, wz - tree.z)
                                    XCTAssertGreaterThanOrEqual(
                                        bDist, tree.groundRadius - 0.15,
                                        "ForestValley returning Stag \(check.label) at d=\(cd) riderD=\(rD) wt=\(wt) entered conifer branch: dist=\(bDist) < \(tree.groundRadius - 0.15)"
                                    )
                                }
                            }
                        }
                    }
                }
                rD += 7.0 * 0.05
                wt += 0.05
            }
            XCTAssertTrue(sawStagReturningNear4474, "ForestValley returning Stag antler regression must exercise returning near d=4474 m conifer")
        }

        // Fleeing Stag hind legs (riderD = 8325.593 m, wt = 603.88 s) and twin-birch Brachiosaurus shoulder (riderD = 4637.2837 m, wt = 756.16 s, 8 m/s)
        verifyFleeingHindLegsClearTrunks([
            ("Showcase_FV_stag_hindLeg", .stag, forestData.wildlife.walkerPlans[.stag] ?? [], course, forestQuery, 8325.593, 603.88, [
                (18, 19, 0.500, SIMD4<Float>(-0.16168702, 0.4960305, 0.6777943, 1.0), "leftHindLeg"),
                (22, 23, 0.500, SIMD4<Float>( 0.16168702, 0.4960305, 0.6777943, 1.0), "rightHindLeg")
            ])
        ])
        verifyBrachiosaurusMeshVerticesClearTrees([
            ("Showcase_FV_brach_shoulder", forestData.wildlife.walkerPlans[.brachiosaurus] ?? [], course, forestQuery, 4637.2837, 756.16, true, false, [
                (2, 2, 0.0, SIMD4<Float>(-1.4303709, 4.606793, -2.3087676, 1.0), "leftShoulder"),
                (2, 2, 0.0, SIMD4<Float>( 1.4303709, 4.606793, -2.3087676, 1.0), "rightShoulder")
            ])
        ])
    }

    func testLargeAnimalsAvoidTreesWhenTurningBesideConifersOnFlatMeadow() throws {
        let flatCourse = LargeAnimalFixtures.flatMeadow
        let brachRigChecks = LargeAnimalFixtures.brachRigChecks
        let tricRigChecks = LargeAnimalFixtures.tricRigChecks
        let stagAntlerChecks = LargeAnimalFixtures.stagAntlerChecks

        // Flat Meadow fleeing Triceratops curved-head brow-horn conifer clearance:
        // stationary scale-1 Triceratops at 260 m, lat 18 m, heading tangent + 5.2 rad; variant-2 conifer 6 m away at
        // tangent + 0.1 rad (groundRadius = 2.30 m). Turning to flee must keep brow horns outside the woody envelope.
        do {
            let tricSpec = try XCTUnwrap(WildlifeSpecies.triceratops.groundWalkSpec)
            let s260 = flatCourse.sample(atDistance: 260.0)
            let t260 = simd_normalize(SIMD2<Float>(s260.tangent.x, s260.tangent.z))
            let tricPos = s260.position + s260.right * 18.0
            let tricXZ = SIMD2<Float>(tricPos.x, tricPos.z)
            let tangYaw = atan2(t260.x, -t260.y)
            let tricYaw = tangYaw + 5.2
            let conifYaw = tangYaw + 0.1
            let conifPos = tricXZ + SIMD2<Float>(sin(conifYaw), -cos(conifYaw)) * 6.0
            for conifScale in [Float(0.75737476), Float(0.7606677)] {
                let conifR = NatureMeshBuilder.coniferWoodyBarkRadii[2] * conifScale
                let conifTree = WildlifeTreeFootprint(x: conifPos.x, z: conifPos.y, trunkRadius: 0.34, groundRadius: conifR, canopyRadius: conifR, courseDistance: 260.0)
                let tricConifQuery = WildlifeTerrainQuery(
                    evaluate: { sample, side, lat in
                        let p = sample.position + sample.right * (side * lat)
                        return (p, 0.0, false, 0.0, 0.0)
                    },
                    bridgeCrossings: [], tarns: [], hasRoadsidePosts: false, treeFootprints: [conifTree]
                )
                let tricConifPlan = GroundWalkPlan(
                    species: .triceratops,
                    waypoints: [GroundWalkWaypoint(position: tricPos, yaw: tricYaw, pitch: 0, crossSlope: 0, curvature: 0, arcLength: 0, courseDistance: 260.0)],
                    isClosedLoop: false, totalLength: 0, courseDistance: 260.0, minCourseDistance: 260.0, maxCourseDistance: 260.0,
                    scale: 1.0, cruiseSpeed: tricSpec.cruiseSpeed, swingAmp: tricSpec.swingAmp, duty: tricSpec.duty,
                    turnRefRadius: tricSpec.turnRefRadius, turnFootRadius: hypot(tricSpec.halfStanceX, tricSpec.wheelbase * 0.5),
                    maxTurnYawRate: 0.45, startArcOffset: 0, timeOffset: 0, boutWalkDuration: 0, boutPauseDuration: 10, rampDuration: 1,
                    densityThreshold: 0.05, hueShift: 0, phaseSeed: 0
                )
                let tcSim = WildlifeGroundAnimalSimulator()
                var tcOut: [WildlifeInstance] = []
                var tcBones: [simd_float4x4] = []
                var sawTricFlee = false
                var sawTricReturn = false
                var minHornDist: Float = .greatestFiniteMagnitude
                for frame in 0..<200 {
                    let wt = Double(frame) * 0.05
                    let rD = 260.0 + Float(frame) * 0.5
                    let rS = flatCourse.sample(atDistance: Double(rD))
                    tcSim.stepWithRig(
                        species: .triceratops, plans: [tricConifPlan], course: flatCourse, terrainQuery: tricConifQuery,
                        riderPos: rS.position, riderDist: rD, riderSpeed: 10.0, worldTime: wt, dt: 0.05,
                        minDist: 100.0, maxDist: 500.0, density: 1.0,
                        into: &tcOut, outRigBones: &tcBones, emitRigBones: true
                    )
                    let ph = tcSim.phases(for: .triceratops).first
                    if ph == .fleeing { sawTricFlee = true }
                    if ph == .returning { sawTricReturn = true }
                    if let inst = tcOut.first, tcBones.count >= LandAnimalRigSolver.boneCount {
                        let yaw = inst.motionParams.x, cosY = cos(yaw), sinY = sin(yaw), sc = inst.positionAndScale.w
                        for check in tricRigChecks where check.label == "browHornL" || check.label == "browHornR" {
                            let lp = tcBones[check.bone.rawValue] * check.bind
                            let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                            let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                            minHornDist = min(minHornDist, hypot(wx - conifTree.x, wz - conifTree.z))
                        }
                    }
                }
                XCTAssertTrue(sawTricFlee, "Flat Meadow Triceratops brow-horn conifer regression (scale=\(conifScale)) must exercise .fleeing")
                XCTAssertTrue(sawTricReturn, "Flat Meadow Triceratops brow-horn conifer regression (scale=\(conifScale)) must exercise .returning grazing decay")
                XCTAssertGreaterThanOrEqual(minHornDist, conifTree.groundRadius, "Fleeing/returning Triceratops brow horn must never enter conifer woody radius (scale=\(conifScale), minDist=\(minHornDist)m < \(conifTree.groundRadius)m)")
            }

            // Flat Meadow fleeing Brachiosaurus tail-wave conifer regression:
            // 1. Placement (`isPoseClearOfTrees`) must reject the inter-station gap at 9.04 m / tangYaw + 4.486.
            // 2. Even if forced into that gap, runtime fleeing must not whip the tail tip into the woody radius.
            // 3. At the tightest legal placement just outside `isPoseClearOfTrees`, ALL tail checkpoints must stay
            //    strictly outside the conifer woody radius across 200 frames of fleeing & returning.
            let brachSpec = try XCTUnwrap(WildlifeSpecies.brachiosaurus.groundWalkSpec)
            let brachPos = s260.position + s260.right * 18.0
            let brachXZ = SIMD2<Float>(brachPos.x, brachPos.z)
            let brachYaw = tangYaw + 1.0
            let bConifR = NatureMeshBuilder.coniferWoodyBarkRadii[2] * 0.83
            // Binary-search the tightest legal angle offset at 9.55 m where `isPoseClearOfTrees` accepts the pose
            var loAng: Float = 4.486, hiAng: Float = 5.20
            for _ in 0..<24 {
                let mid = 0.5 * (loAng + hiAng)
                let a = tangYaw + mid
                let p = brachXZ + SIMD2<Float>(sin(a), -cos(a)) * 9.55
                let tr = WildlifeTreeFootprint(x: p.x, z: p.y, trunkRadius: 0.34, groundRadius: bConifR, canopyRadius: bConifR, courseDistance: 260.0)
                if WildlifeSystem.isPoseClearOfTrees(brachXZ, yaw: brachYaw, species: .brachiosaurus, scale: 1.0, courseD: 260.0, treeFootprints: [tr]) {
                    hiAng = mid
                } else {
                    loAng = mid
                }
            }
            let brachTailCases: [(label: String, dist: Float, angleOff: Float, expectPlaced: Bool, checkAllTailPts: Bool)] = [
                ("inter_station_gap", 9.04, 4.486, false, false),
                ("tight_legal_placement", 9.55, hiAng + 0.002, true, true)
            ]
            for bCase in brachTailCases {
                let bConifAngle = tangYaw + bCase.angleOff
                let bConifPos = brachXZ + SIMD2<Float>(sin(bConifAngle), -cos(bConifAngle)) * bCase.dist
                let bConifTree = WildlifeTreeFootprint(x: bConifPos.x, z: bConifPos.y, trunkRadius: 0.34, groundRadius: bConifR, canopyRadius: bConifR, courseDistance: 260.0)
                let poseClear = WildlifeSystem.isPoseClearOfTrees(
                    brachXZ, yaw: brachYaw, species: .brachiosaurus, scale: 1.0, courseD: 260.0,
                    treeFootprints: [bConifTree]
                )
                XCTAssertEqual(poseClear, bCase.expectPlaced, "Brachiosaurus placement check (\(bCase.label)) expected \(bCase.expectPlaced)")
                let brachConifQuery = WildlifeTerrainQuery(
                    evaluate: { sample, side, lat in
                        let p = sample.position + sample.right * (side * lat)
                        return (p, 0.0, false, 0.0, 0.0)
                    },
                    bridgeCrossings: [], tarns: [], hasRoadsidePosts: false, treeFootprints: [bConifTree]
                )
                let brachConifPlan = GroundWalkPlan(
                    species: .brachiosaurus,
                    waypoints: [GroundWalkWaypoint(position: brachPos, yaw: brachYaw, pitch: 0, crossSlope: 0, curvature: 0, arcLength: 0, courseDistance: 260.0)],
                    isClosedLoop: false, totalLength: 0, courseDistance: 260.0, minCourseDistance: 260.0, maxCourseDistance: 260.0,
                    scale: 1.0, cruiseSpeed: brachSpec.cruiseSpeed, swingAmp: brachSpec.swingAmp, duty: brachSpec.duty,
                    turnRefRadius: brachSpec.turnRefRadius, turnFootRadius: hypot(brachSpec.halfStanceX, brachSpec.wheelbase * 0.5),
                    maxTurnYawRate: 0.30, startArcOffset: 0, timeOffset: 0, boutWalkDuration: 0, boutPauseDuration: 10, rampDuration: 1,
                    densityThreshold: 0.05, hueShift: 0, phaseSeed: 0
                )
                let bcSim = WildlifeGroundAnimalSimulator()
                var bcOut: [WildlifeInstance] = []
                var bcBones: [simd_float4x4] = []
                var sawBrachFlee = false
                var minBrachTailDist: Float = .greatestFiniteMagnitude
                var minBrachTailInfo = ""
                for frame in 0..<200 {
                    let wt = Double(frame) * 0.05
                    let rD = 260.0 + Float(frame) * 0.5
                    let rS = flatCourse.sample(atDistance: Double(rD))
                    bcSim.stepWithRig(
                        species: .brachiosaurus, plans: [brachConifPlan], course: flatCourse, terrainQuery: brachConifQuery,
                        riderPos: rS.position, riderDist: rD, riderSpeed: 10.0, worldTime: wt, dt: 0.05,
                        minDist: 100.0, maxDist: 500.0, density: 1.0,
                        into: &bcOut, outRigBones: &bcBones, emitRigBones: true
                    )
                    if bcSim.phases(for: .brachiosaurus).first == .fleeing { sawBrachFlee = true }
                    if let inst = bcOut.first, bcBones.count >= LandAnimalRigSolver.boneCount {
                        let yaw = inst.motionParams.x, cosY = cos(yaw), sinY = sin(yaw), sc = inst.positionAndScale.w
                        for check in brachRigChecks where (bCase.checkAllTailPts
                            ? (check.label == "tailBase" || check.label == "tailMid" || check.label == "tail2L" || check.label == "tail2R" || check.label == "tailTip")
                            : (check.label == "tailTip")) {
                            let lp = bcBones[check.bone.rawValue] * check.bind
                            let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                            let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                            let d = hypot(wx - bConifTree.x, wz - bConifTree.z)
                            if d < minBrachTailDist {
                                minBrachTailDist = d
                                minBrachTailInfo = "frame=\(frame) label=\(check.label) gait=\(inst.behaviorParams.w)"
                            }
                        }
                    }
                }
                XCTAssertTrue(sawBrachFlee, "Flat Meadow Brachiosaurus tail-wave conifer regression (\(bCase.label)) must exercise .fleeing")
                XCTAssertGreaterThanOrEqual(minBrachTailDist, bConifTree.groundRadius, "Fleeing Brachiosaurus waving tail (\(bCase.label)) must never enter conifer woody radius (minDist=\(minBrachTailDist)m < \(bConifTree.groundRadius)m, \(minBrachTailInfo))")
            }

            // Flat Meadow offline fleeing snapshot tail-capsule & tail-wave regressions:
            // Both initial poses pass `isPoseClearOfTrees`, but rotating to the escape heading + full gait must not
            // sweep `tail2R` or `tailTip` into the variant-2 conifer woody radius.
            let r260 = simd_normalize(SIMD2<Float>(s260.right.x, s260.right.z))
            let snapCases: [(label: String, rOff: Float, tOff: Float)] = [
                ("snapshot_escape_tail2R", -8.15, -3.04),
                ("snapshot_escape_tailTip", -10.28, -3.54)
            ]
            for sCase in snapCases {
                let treePos = brachXZ + r260 * sCase.rOff + t260 * sCase.tOff
                let snapTree = WildlifeTreeFootprint(x: treePos.x, z: treePos.y, trunkRadius: 0.34, groundRadius: bConifR, canopyRadius: bConifR, courseDistance: 260.0)
                XCTAssertTrue(
                    WildlifeSystem.isPoseClearOfTrees(brachXZ, yaw: tangYaw, species: .brachiosaurus, scale: 1.0, courseD: 260.0, treeFootprints: [snapTree]),
                    "Offline fleeing snapshot fixture (\(sCase.label)) initial pose must pass placement clearance"
                )
                let snapQuery = WildlifeTerrainQuery(
                    evaluate: { sample, side, lat in
                        let p = sample.position + sample.right * (side * lat)
                        return (p, 0.0, false, 0.0, 0.0)
                    },
                    bridgeCrossings: [], tarns: [], hasRoadsidePosts: false, treeFootprints: [snapTree]
                )
                let snapPlan = GroundWalkPlan(
                    species: .brachiosaurus,
                    waypoints: [GroundWalkWaypoint(position: brachPos, yaw: tangYaw, pitch: 0, crossSlope: 0, curvature: 0, arcLength: 0, courseDistance: 260.0)],
                    isClosedLoop: false, totalLength: 0, courseDistance: 260.0, minCourseDistance: 260.0, maxCourseDistance: 260.0,
                    scale: 1.0, cruiseSpeed: brachSpec.cruiseSpeed, swingAmp: brachSpec.swingAmp, duty: brachSpec.duty,
                    turnRefRadius: brachSpec.turnRefRadius, turnFootRadius: hypot(brachSpec.halfStanceX, brachSpec.wheelbase * 0.5),
                    maxTurnYawRate: 0.30, startArcOffset: 0, timeOffset: 0, boutWalkDuration: 0, boutPauseDuration: 10, rampDuration: 1,
                    densityThreshold: 0.05, hueShift: 0, phaseSeed: 0
                )
                var snapOut: [WildlifeInstance] = []
                var snapBones: [simd_float4x4] = []
                WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                    species: .brachiosaurus, plans: [snapPlan], course: flatCourse, terrainQuery: snapQuery,
                    riderPos: s260.position, riderSpeed: 10.0, worldTime: 0.0,
                    minDist: 100.0, maxDist: 500.0, density: 1.0,
                    into: &snapOut, outRigBones: &snapBones, emitRigBones: true
                )
                let inst = try XCTUnwrap(snapOut.first, "Offline fleeing snapshot (\(sCase.label)) must emit Brachiosaurus instance")
                XCTAssertGreaterThanOrEqual(snapBones.count, LandAnimalRigSolver.boneCount)
                let yaw = inst.motionParams.x, cosY = cos(yaw), sinY = sin(yaw), sc = inst.positionAndScale.w
                for check in brachRigChecks where check.label == "tailBase" || check.label == "tailMid" || check.label == "tail2L" || check.label == "tail2R" || check.label == "tailTip" {
                    let lp = snapBones[check.bone.rawValue] * check.bind
                    let wx = inst.positionAndScale.x + (lp.x * cosY - lp.z * sinY) * sc
                    let wz = inst.positionAndScale.z + (lp.x * sinY + lp.z * cosY) * sc
                    let d = hypot(wx - snapTree.x, wz - snapTree.z)
                    XCTAssertGreaterThanOrEqual(
                        d, snapTree.groundRadius,
                        "Offline fleeing snapshot (\(sCase.label)) \(check.label) penetrated conifer branch: dist=\(d)m < \(snapTree.groundRadius)m"
                    )
                }
            }

            // Roaming full-gait tail-sway placement boundary regression:
            // Any Brachiosaurus or Triceratops pose accepted by `WildlifeSystem.isPoseClearOfTrees` must keep its
            // solved `tailTip` outside the conifer woody radius at full gait = 1.0 across all stride phases and
            // gentle turn bends (`turnBias ∈ {0, ±0.15}`).
            let roamConifR = NatureMeshBuilder.coniferWoodyBarkRadii[0] * 0.8
            let roamTailTests: [(species: WildlifeSpecies, tailZ: Float, tipBind: SIMD4<Float>, spec: WildlifeGroundWalkSpec)] = [
                (.brachiosaurus, 10.3, SIMD4<Float>(0.0, 2.15, 10.45, 1), brachSpec),
                (.brachiosaurus,  9.4, SIMD4<Float>(0.0, 2.15, 10.45, 1), brachSpec),
                (.triceratops,    5.0, SIMD4<Float>(0.0, 0.96,  5.18, 1), tricSpec)
            ]
            var rigBuf: [simd_float4x4] = []
            for rTest in roamTailTests {
                for tb in [Float(0.0), Float(0.15), Float(-0.15)] {
                    var loX: Float = roamConifR, hiX: Float = roamConifR + 6.0
                    for _ in 0..<24 {
                        let mid = 0.5 * (loX + hiX)
                        let tr = WildlifeTreeFootprint(x: mid, z: rTest.tailZ, trunkRadius: 0.38, groundRadius: roamConifR, canopyRadius: roamConifR, courseDistance: 0.0)
                        if WildlifeSystem.isPoseClearOfTrees(.zero, yaw: 0.0, species: rTest.species, scale: 1.0, courseD: 0.0, treeFootprints: [tr], turnBend: tb) {
                            hiX = mid
                        } else {
                            loX = mid
                        }
                    }
                    let treeX = hiX + 0.005
                    let tr = WildlifeTreeFootprint(x: treeX, z: rTest.tailZ, trunkRadius: 0.38, groundRadius: roamConifR, canopyRadius: roamConifR, courseDistance: 0.0)
                    XCTAssertTrue(
                        WildlifeSystem.isPoseClearOfTrees(.zero, yaw: 0.0, species: rTest.species, scale: 1.0, courseD: 0.0, treeFootprints: [tr], turnBend: tb),
                        "Boundary placement for \(rTest.species) z=\(rTest.tailZ) tb=\(tb) should pass isPoseClearOfTrees"
                    )
                    var minTipDist: Float = .greatestFiniteMagnitude
                    for pIdx in 0..<72 {
                        let phase = Float(pIdx) * (Float.pi * 2.0 / 72.0)
                        let poseIn = LandAnimalPoseInput(
                            worldTime: Double(pIdx) * 0.25, animSeed: 0.0, stridePhase: phase,
                            gaitBlend: 1.0, runBlend: 0.0, turnBias: tb,
                            terrainPitch: 0.0, terrainCrossSlope: 0.0,
                            lookYaw: 0.0, alertLevel: 0.0, headPitch: 0.0,
                            walkDuty: rTest.spec.duty, runDuty: rTest.spec.runDuty,
                            swingAmp: rTest.spec.swingAmp, runStrideBoost: rTest.spec.runStrideBoost
                        )
                        LandAnimalRigSolver.solveRig(species: rTest.species, input: poseIn, into: &rigBuf)
                        let lp = rigBuf[LandAnimalBone.tail2.rawValue] * rTest.tipBind
                        minTipDist = min(minTipDist, hypot(lp.x - treeX, lp.z - rTest.tailZ))
                    }
                    XCTAssertGreaterThanOrEqual(
                        minTipDist, roamConifR,
                        "Roaming \(rTest.species) (z=\(rTest.tailZ), turnBias=\(tb)) accepted by isPoseClearOfTrees clipped conifer with tailTip: dist=\(minTipDist)m < \(roamConifR)m"
                    )
                }
            }

            // Strong-turn swept-tail wedge & distal tip-arc regressions (covering Astra & Opus R22 findings):
            // 1. Direct rejections of trees inside the turning wedge and beyond the straight tail tip.
            let wedgeBirch = WildlifeTreeFootprint(x: 1.62, z: 8.15, trunkRadius: 0.42, groundRadius: 0.42, canopyRadius: 0.42, courseDistance: 0.0)
            XCTAssertFalse(
                WildlifeSystem.isPoseClearOfTrees(.zero, yaw: 0.0, species: .brachiosaurus, scale: 1.0, courseD: 0.0, treeFootprints: [wedgeBirch], turnBend: 0.6),
                "Brachiosaurus strong-turn birch at (1.62, 8.15) with bend=0.6 must be rejected by swept tail sector"
            )
            let distalConif = WildlifeTreeFootprint(x: 4.0, z: 11.0, trunkRadius: 0.34, groundRadius: bConifR, canopyRadius: bConifR, courseDistance: 0.0)
            XCTAssertFalse(
                WildlifeSystem.isPoseClearOfTrees(.zero, yaw: 0.0, species: .brachiosaurus, scale: 1.0, courseD: 0.0, treeFootprints: [distalConif], turnBend: 1.0),
                "Brachiosaurus distal conifer at (4.0, 11.0) with bend=1.0 must be rejected by swept tail sector"
            )
            let wedgeBroadleaf = WildlifeTreeFootprint(x: 2.5, z: 8.0, trunkRadius: 0.55, groundRadius: 0.69, canopyRadius: 0.69, courseDistance: 0.0)
            XCTAssertFalse(
                WildlifeSystem.isPoseClearOfTrees(.zero, yaw: 0.0, species: .brachiosaurus, scale: 1.0, courseD: 0.0, treeFootprints: [wedgeBroadleaf], turnBend: 1.0),
                "Brachiosaurus strong-turn broadleaf at (2.5, 8.0) with bend=1.0 must be rejected by swept tail sector"
            )
            // Turning Triceratops curved-head birch rejection (`(-1.60, -3.40)`, bend = -1)
            let tricTurnBirch = WildlifeTreeFootprint(x: -1.60, z: -3.40, trunkRadius: 0.42, groundRadius: 0.42, canopyRadius: 0.42, courseDistance: 0.0)
            XCTAssertFalse(
                WildlifeSystem.isPoseClearOfTrees(.zero, yaw: 0.0, species: .triceratops, scale: 1.0, courseD: 0.0, treeFootprints: [tricTurnBirch], turnBend: -1.0),
                "Turning Triceratops curved head must reject birch at (-1.60, -3.40) with bend=-1.0"
            )
            // Downhill / cross-slope Brachiosaurus distal tail reach rejection (`(4.15, 12.41)`, conifer v2 scale 0.82, bend = 1)
            let slopeConifR = NatureMeshBuilder.coniferWoodyBarkRadii[2] * 0.82
            let slopeConif = WildlifeTreeFootprint(x: 4.15, z: 12.41, trunkRadius: 0.34, groundRadius: slopeConifR, canopyRadius: slopeConifR, courseDistance: 0.0)
            XCTAssertFalse(
                WildlifeSystem.isPoseClearOfTrees(.zero, yaw: 0.0, species: .brachiosaurus, scale: 1.0, courseD: 0.0, treeFootprints: [slopeConif], turnBend: 1.0),
                "Downhill/cross-slope Brachiosaurus swept tail sector must reject conifer at (4.15, 12.41) with bend=1.0"
            )
            // 2. Full 2D grid scan across strong turns (`tb ∈ {0.5, 0.6, 0.8, 1.0, -0.6, -1.0}`) and representative
            //    flat + downhill/cross-slope terrain poses for both conifers and birches/broadleaves, verifying EVERY
            //    accepted pose keeps all solved tail checkpoints clear.
            let gridSpeciesConfigs: [(
                species: WildlifeSpecies,
                spec: WildlifeGroundWalkSpec,
                checks: [(bone: LandAnimalBone, bind: SIMD4<Float>, pad: Float, label: String)],
                xRange: ClosedRange<Int>,
                zRange: ClosedRange<Int>
            )] = [
                (.brachiosaurus, brachSpec, brachRigChecks.filter { ["tailMid", "tail2L", "tail2R", "tailTip"].contains($0.label) }, -20...20, 6...28),
                (.triceratops, tricSpec, tricRigChecks.filter { ["tailMid", "tailTip"].contains($0.label) }, -12...12, 4...16)
            ]
            let gridTrees: [(label: String, trunkR: Float, groundR: Float)] = [
                ("conifer_v2", 0.34, bConifR),
                ("broadleaf",  0.55, 0.69),
                ("birch",      0.42, 0.42)
            ]
            let gridSlopes: [(label: String, pitch: Float, crossSlope: Float)] = [
                ("flat", 0.0, 0.0),
                ("downhill_right", -0.22, 0.26),
                ("downhill_left",  -0.22, -0.26)
            ]
            for cfg in gridSpeciesConfigs {
                for tb in [Float(0.5), Float(0.6), Float(0.8), Float(1.0), Float(-0.6), Float(-1.0)] {
                    // Pre-solve 36 stride phases × representative slopes once per (species, tb) so the grid scan is instant
                    var solvedTailPts: [(SIMD2<Float>, String)] = []
                    solvedTailPts.reserveCapacity(36 * gridSlopes.count * cfg.checks.count)
                    for sl in gridSlopes {
                        for pIdx in 0..<36 {
                            let phase = Float(pIdx) * (Float.pi * 2.0 / 36.0)
                            let poseIn = LandAnimalPoseInput(
                                worldTime: Double(pIdx) * 0.25, animSeed: 0.0, stridePhase: phase,
                                gaitBlend: 1.0, runBlend: 0.0, turnBias: tb,
                                terrainPitch: sl.pitch, terrainCrossSlope: sl.crossSlope,
                                lookYaw: 0.0, alertLevel: 0.0, headPitch: 0.0,
                                walkDuty: cfg.spec.duty, runDuty: cfg.spec.runDuty,
                                swingAmp: cfg.spec.swingAmp, runStrideBoost: cfg.spec.runStrideBoost
                            )
                            LandAnimalRigSolver.solveRig(species: cfg.species, input: poseIn, into: &rigBuf)
                            for ch in cfg.checks {
                                let lp = rigBuf[ch.bone.rawValue] * ch.bind
                                solvedTailPts.append((SIMD2<Float>(lp.x, lp.z), "\(sl.label):\(ch.label)"))
                            }
                        }
                    }
                    for gTree in gridTrees {
                        for xi in cfg.xRange {
                            let tx = Float(xi) * 0.5
                            for zi in cfg.zRange {
                                let tz = Float(zi) * 0.5
                                let tr = WildlifeTreeFootprint(x: tx, z: tz, trunkRadius: gTree.trunkR, groundRadius: gTree.groundR, canopyRadius: gTree.groundR, courseDistance: 0.0)
                                guard WildlifeSystem.isPoseClearOfTrees(.zero, yaw: 0.0, species: cfg.species, scale: 1.0, courseD: 0.0, treeFootprints: [tr], turnBend: tb) else {
                                    continue
                                }
                                for (pt, lbl) in solvedTailPts {
                                    let d = hypot(pt.x - tx, pt.y - tz)
                                    XCTAssertGreaterThanOrEqual(
                                        d, gTree.groundR,
                                        "2D tail-sector grid scan: \(cfg.species) \(gTree.label) at (\(tx),\(tz)) tb=\(tb) accepted by isPoseClearOfTrees clipped \(lbl): dist=\(d)m < \(gTree.groundR)m"
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Downhill fleeing Brachiosaurus head/muzzle conifer trunk regression (Astra R24):
            // Flat Meadow at 260 m, lat 24 m, facing outward, pitch -0.22, crossSlope 0.26; conifer v2 (scale 1.02)
            // at animal-local (-0.29577, -8.71814). Both placement and offline snapshot must keep the solved skull
            // vertex `(0, 12.138504, -7.215827)` clear of the trunk.
            let dhBrachPos = s260.position + s260.right * 24.0
            let dhBrachXZ = SIMD2<Float>(dhBrachPos.x, dhBrachPos.z)
            let dhYaw = atan2(r260.x, -r260.y)
            let dhFwd = SIMD2<Float>(sin(dhYaw), -cos(dhYaw))
            let dhRight = SIMD2<Float>(cos(dhYaw), sin(dhYaw))
            let dhTreeXZ = dhBrachXZ + dhRight * (-0.29577) + dhFwd * 8.71814
            let dhConifR = NatureMeshBuilder.coniferWoodyBarkRadii[2] * 1.02
            let dhTree = WildlifeTreeFootprint(x: dhTreeXZ.x, z: dhTreeXZ.y, trunkRadius: 0.34 * 1.02, groundRadius: dhConifR, canopyRadius: dhConifR, courseDistance: 260.0)
            XCTAssertFalse(
                WildlifeSystem.isPoseClearOfTrees(dhBrachXZ, yaw: dhYaw, species: .brachiosaurus, scale: 1.0, courseD: 260.0, treeFootprints: [dhTree]),
                "Downhill Brachiosaurus placement must reject conifer trunk at animal-local (-0.296, -8.718)"
            )
            let dhQuery = WildlifeTerrainQuery(
                evaluate: { sample, side, lat in
                    let p = sample.position + sample.right * (side * lat)
                    return (p, 0.0, false, 0.0, 0.0)
                },
                bridgeCrossings: [], tarns: [], hasRoadsidePosts: false, treeFootprints: [dhTree]
            )
            let dhPlan = GroundWalkPlan(
                species: .brachiosaurus,
                waypoints: [GroundWalkWaypoint(position: dhBrachPos, yaw: dhYaw, pitch: -0.22, crossSlope: 0.26, curvature: 0, arcLength: 0, courseDistance: 260.0)],
                isClosedLoop: false, totalLength: 0, courseDistance: 260.0, minCourseDistance: 260.0, maxCourseDistance: 260.0,
                scale: 1.0, cruiseSpeed: brachSpec.cruiseSpeed, swingAmp: brachSpec.swingAmp, duty: brachSpec.duty,
                turnRefRadius: brachSpec.turnRefRadius, turnFootRadius: hypot(brachSpec.halfStanceX, brachSpec.wheelbase * 0.5),
                maxTurnYawRate: 0.30, startArcOffset: 0, timeOffset: 0, boutWalkDuration: 0, boutPauseDuration: 10, rampDuration: 1,
                densityThreshold: 0.05, hueShift: -0.09140875, phaseSeed: 5.846853
            )
            var dhOut: [WildlifeInstance] = []
            var dhBones: [simd_float4x4] = []
            WildlifeGroundAnimalSimulator.evaluateSnapshotWithRig(
                species: .brachiosaurus, plans: [dhPlan], course: flatCourse, terrainQuery: dhQuery,
                riderPos: s260.position, riderSpeed: 8.0, worldTime: 16.75,
                minDist: 100.0, maxDist: 500.0, density: 1.0,
                into: &dhOut, outRigBones: &dhBones, emitRigBones: true
            )
            let dhInst = try XCTUnwrap(dhOut.first)
            XCTAssertLessThan(dhInst.behaviorParams.w, 0.5, "Downhill Brachiosaurus snapshot must not force full fleeing gait into forward conifer trunk")
            let dhCosY = cos(dhInst.motionParams.x), dhSinY = sin(dhInst.motionParams.x), dhSc = dhInst.positionAndScale.w
            let dhSkullLP = dhBones[LandAnimalBone.head.rawValue] * SIMD4<Float>(0.0, 12.138504, -7.215827, 1.0)
            let dhSkullWX = dhInst.positionAndScale.x + (dhSkullLP.x * dhCosY - dhSkullLP.z * dhSinY) * dhSc
            let dhSkullWZ = dhInst.positionAndScale.z + (dhSkullLP.x * dhSinY + dhSkullLP.z * dhCosY) * dhSc
            let dhSkullDist = hypot(dhSkullWX - dhTree.x, dhSkullWZ - dhTree.z)
            XCTAssertGreaterThanOrEqual(
                dhSkullDist, dhTree.trunkRadius + 0.5,
                "Downhill Brachiosaurus snapshot skull vertex must stay well clear of conifer trunk centerline (dist=\(dhSkullDist)m)"
            )

            // Downhill + cross-slope browsing Brachiosaurus lateral scan conifer trunk regression (Astra R25):
            // Flat Meadow at 260 m, lat 28 m, facing outward, pitch -0.22, crossSlope -0.26; conifer v2 (scale 0.965)
            // at animal-local (1.73, -7.99). Placement must reject the tree so scanning muzzle `(0.23, 12.22, -7.08)`
            // never enters the trunk radius.
            let brBrachPos = s260.position + s260.right * 28.0
            let brBrachXZ = SIMD2<Float>(brBrachPos.x, brBrachPos.z)
            let brTreeXZ = brBrachXZ + dhRight * 1.73 + dhFwd * 7.99
            let brConifR = NatureMeshBuilder.coniferWoodyBarkRadii[2] * 0.965
            let brTree = WildlifeTreeFootprint(x: brTreeXZ.x, z: brTreeXZ.y, trunkRadius: 0.3486, groundRadius: brConifR, canopyRadius: brConifR, courseDistance: 260.0)
            XCTAssertFalse(
                WildlifeSystem.isPoseClearOfTrees(brBrachXZ, yaw: dhYaw, species: .brachiosaurus, scale: 1.0, courseD: 260.0, treeFootprints: [brTree]),
                "Browsing Brachiosaurus placement must reject conifer trunk at animal-local (1.73, -7.99) within scanning/cross-slope reach"
            )

            // Curved-head & antler 2D sweep regression for Triceratops and Stag across strong turns & slopes (Opus R24):
            let stagSpec = try XCTUnwrap(WildlifeSpecies.stag.groundWalkSpec)
            let headSweepConfigs: [(
                species: WildlifeSpecies,
                spec: WildlifeGroundWalkSpec,
                checks: [(bone: LandAnimalBone, bind: SIMD4<Float>, pad: Float, label: String)],
                xRange: ClosedRange<Int>,
                zRange: ClosedRange<Int>
            )] = [
                (.triceratops, tricSpec, tricRigChecks.filter { ["snout", "browHornL", "browHornR", "frill", "frillTipL", "frillTipR"].contains($0.label) }, -12...12, -12...(-2)),
                (.stag, stagSpec, stagAntlerChecks, -8...8, -8...0)
            ]
            for hCfg in headSweepConfigs {
                for tb in [Float(-1.0), Float(-0.6), Float(0.6), Float(1.0)] {
                    var solvedHeadPts: [(SIMD2<Float>, String)] = []
                    for sl in gridSlopes {
                        for pIdx in 0..<18 {
                            let phase = Float(pIdx) * (Float.pi * 2.0 / 18.0)
                            let poseIn = LandAnimalPoseInput(
                                worldTime: Double(pIdx) * 0.25, animSeed: 0.0, stridePhase: phase,
                                gaitBlend: 1.0, runBlend: 0.0, turnBias: tb,
                                terrainPitch: sl.pitch, terrainCrossSlope: sl.crossSlope,
                                lookYaw: 0.0, alertLevel: 0.0, headPitch: 0.0,
                                walkDuty: hCfg.spec.duty, runDuty: hCfg.spec.runDuty,
                                swingAmp: hCfg.spec.swingAmp, runStrideBoost: hCfg.spec.runStrideBoost
                            )
                            LandAnimalRigSolver.solveRig(species: hCfg.species, input: poseIn, into: &rigBuf)
                            for ch in hCfg.checks {
                                let lp = rigBuf[ch.bone.rawValue] * ch.bind
                                solvedHeadPts.append((SIMD2<Float>(lp.x, lp.z), "\(sl.label):\(ch.label)"))
                            }
                        }
                    }
                    for gTree in gridTrees {
                        for xi in hCfg.xRange {
                            let tx = Float(xi) * 0.5
                            for zi in hCfg.zRange {
                                let tz = Float(zi) * 0.5
                                let tr = WildlifeTreeFootprint(x: tx, z: tz, trunkRadius: gTree.trunkR, groundRadius: gTree.groundR, canopyRadius: gTree.groundR, courseDistance: 0.0)
                                guard WildlifeSystem.isPoseClearOfTrees(.zero, yaw: 0.0, species: hCfg.species, scale: 1.0, courseD: 0.0, treeFootprints: [tr], turnBend: tb) else {
                                    continue
                                }
                                for (pt, lbl) in solvedHeadPts {
                                    let d = hypot(pt.x - tx, pt.y - tz)
                                    XCTAssertGreaterThanOrEqual(
                                        d, gTree.groundR,
                                        "2D head/antler sweep: \(hCfg.species) \(gTree.label) at (\(tx),\(tz)) tb=\(tb) accepted by isPoseClearOfTrees clipped \(lbl): dist=\(d)m < \(gTree.groundR)m"
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    @MainActor
    func testWorkoutIntensitySliderScalingZonesSoftErgAndReset() {
        let suiteName = "com.ride.tests.intensity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let workout = Workout(
            name: "VO2 Intensity Test",
            subtitle: "120% intervals",
            category: "Test",
            intervals: [
                WorkoutInterval(name: "VO2 Push", duration: 60, startPowerFraction: 1.20),
                WorkoutInterval(name: "Tempo Parity", duration: 60, startPowerFraction: 0.70),
                WorkoutInterval(name: "Recovery", duration: 60, startPowerFraction: 0.40)
            ]
        )
        let engine = makeIsolatedEngine(workout: workout, userDefaults: defaults)
        engine.ftp = 250
        engine.ergControlMode = .strictERG
        engine.softErgPreferredCadence = 88.0
        engine.resetSoftErgCalibration()

        // 1. Baseline 100% -> 120% of 250 W = 300 W (VO2 Max)
        XCTAssertEqual(engine.intensityBias, 1.0, accuracy: 1e-6)
        XCTAssertEqual(engine.targetWatts, 300.0, accuracy: 0.5)
        XCTAssertEqual(engine.currentZone, .vo2Max)

        // 2. TrainerRoad multiplicative 1% stepping: 95% of 120% = 114% FTP = 285 W
        for _ in 0..<5 {
            engine.adjustIntensity(delta: -0.01)
        }
        XCTAssertEqual(engine.intensityBias, 0.95, accuracy: 1e-6)
        XCTAssertEqual(engine.targetWatts, 285.0, accuracy: 0.5)
        XCTAssertEqual(engine.currentZone, .vo2Max)
        // Next interval is 70% * 250 * 0.95 = 166.25 -> 166 W
        XCTAssertEqual(engine.nextIntervalSummary?.contains("166W"), true, "Next interval summary should scale 175W * 0.95 -> 166W, got \(engine.nextIntervalSummary ?? "nil")")

        // 3. Dropping further updates currentZone live (120% * 75% = 90% -> Sweet Spot)
        engine.setIntensityBias(0.75)
        XCTAssertEqual(engine.targetWatts, 225.0, accuracy: 0.5)
        XCTAssertEqual(engine.currentZone, .sweetSpot)

        // 4. Bounds (50%–200%), 1% quantization, and non-finite guards
        engine.setIntensityBias(0.20)
        XCTAssertEqual(engine.intensityBias, 0.50, accuracy: 1e-6)
        XCTAssertEqual(engine.targetWatts, 150.0, accuracy: 0.5)
        XCTAssertEqual(engine.currentZone, .endurance)

        engine.setIntensityBias(2.80)
        XCTAssertEqual(engine.intensityBias, 2.00, accuracy: 1e-6)
        XCTAssertEqual(engine.targetWatts, 600.0, accuracy: 0.5)
        XCTAssertEqual(engine.currentZone, .anaerobic)

        engine.setIntensityBias(0.934)
        XCTAssertEqual(engine.intensityBias, 0.93, accuracy: 1e-6)

        XCTAssertEqual(RideEngine.clampedIntensityBias(.nan), 1.0, accuracy: 1e-6)
        XCTAssertEqual(RideEngine.clampedIntensityBias(.infinity), 1.0, accuracy: 1e-6)

        // 5. CourseGate road-sign parity: scaled watts (with 30W floor), exact half-watt rounding, and scaled zones
        let recoveryGate = engine.course.gates.first { !$0.isFinish && $0.nextStartPowerFraction < 0.5 }
        XCTAssertNotNil(recoveryGate)
        if let gate = recoveryGate {
            XCTAssertEqual(gate.nextPowerWatts(ftp: 250, intensityBias: 0.50).start, 50)
            XCTAssertEqual(gate.nextPowerWatts(ftp: 100, intensityBias: 0.50).start, 30, "Road signs must match 30W floor")
            XCTAssertEqual(gate.effectiveNextZone(ftp: 250, intensityBias: 2.00), .tempo, "40% * 200% = 80% -> Tempo")
        }
        // Half-watt tie-break parity: 0.70 * 250 * 0.66 = 115.5 -> 116 W on both engine and road sign
        let tempoGate = engine.course.gates.first { !$0.isFinish && abs($0.nextStartPowerFraction - 0.70) < 0.01 }
        XCTAssertNotNil(tempoGate)
        if let gate = tempoGate {
            let engineWatts = Int(workout.targetWatts(at: 70, ftp: 250, intensityBias: 0.66).rounded())
            XCTAssertEqual(engineWatts, 116)
            XCTAssertEqual(gate.nextPowerWatts(ftp: 250, intensityBias: 0.66).start, engineWatts, "Road sign watts must match engine rounding")
        }

        // 6. Soft-ERG non-destructive intensity re-targeting: preserves guardrail & slews smoothly while riding, updates immediately when paused
        var ctrl = AutoGearSoftErgController(preferredCadenceRPM: 88.0, drivetrainScale: 1.0)
        ctrl.resetForSegment(targetWatts: 300.0)
        // Build up a real positive guardrail offset by pedaling below target
        for _ in 0..<25 {
            ctrl.step(targetWatts: 300.0, actualWatts: 220.0, actualCadenceRPM: 88.0, dt: 0.5, allowDrivetrainLearning: false)
        }
        let guardrailBefore = ctrl.guardrailOffsetPercent
        let rollingBefore = ctrl.rollingWatts
        let commandedBefore = ctrl.commandedGradePercent
        XCTAssertGreaterThan(guardrailBefore, 0.25, "Expected positive Soft-ERG guardrail before intensity nudge")
        // Live 1% nudge (300W -> 297W): must NOT wipe guardrail, rollingWatts, or jump commandedGrade instantaneously
        ctrl.retarget(targetWatts: 297.0, snapCommandedGrade: false)
        XCTAssertEqual(ctrl.guardrailOffsetPercent, guardrailBefore, accuracy: 1e-9, "Live intensity change must preserve Soft-ERG guardrail")
        XCTAssertEqual(ctrl.rollingWatts, rollingBefore, accuracy: 1e-9, "Live intensity change must preserve Soft-ERG rolling watts")
        XCTAssertEqual(ctrl.commandedGradePercent, commandedBefore, accuracy: 1e-9, "Live riding retarget must let step() slew grade smoothly")
        XCTAssertLessThan(ctrl.baseGradePercent, AutoGearSoftErgController.solveBaseGradePercent(targetWatts: 300.0, preferredCadenceRPM: 88.0, drivetrainScale: 1.0))

        // Large intensity drop during live riding must slew smoothly (<= 5%/s) rather than jumping instantaneously
        let preDropCommanded = ctrl.commandedGradePercent
        ctrl.retarget(targetWatts: 210.0, snapCommandedGrade: false)
        ctrl.step(targetWatts: 210.0, actualWatts: 220.0, actualCadenceRPM: 88.0, dt: 0.1, allowDrivetrainLearning: false)
        XCTAssertLessThan(ctrl.commandedGradePercent, preDropCommanded)
        XCTAssertLessThanOrEqual(preDropCommanded - ctrl.commandedGradePercent, 0.51, "Soft-ERG grade slew must respect 5%/s rate limit")

        // Engine-level Soft-ERG check (isolated calibration: 88 RPM, 1.0 scale)
        engine.ergControlMode = .softERG
        engine.resetIntensity()
        XCTAssertEqual(engine.intensityBias, 1.0, accuracy: 1e-6)
        let gradeAt100 = engine.softErgCommandedGradePercent
        engine.setIntensityBias(0.70)
        // Advance clock so live Soft-ERG slews smoothly toward 70% target
        for _ in 0..<20 {
            engine.advanceClock(dt: 0.05)
        }
        let gradeAt70 = engine.softErgCommandedGradePercent
        XCTAssertLessThan(gradeAt70, gradeAt100, "Lowering intensity in Soft-ERG should smoothly reduce commanded grade")

        // When paused, Soft-ERG updates commandedGradePercent immediately without waiting for clock ticks
        engine.togglePlayPause()
        XCTAssertFalse(engine.isPlaying)
        let pausedGradeAt70 = engine.softErgCommandedGradePercent
        engine.setIntensityBias(1.00)
        XCTAssertGreaterThan(engine.softErgCommandedGradePercent, pausedGradeAt70, "Paused Soft-ERG intensity change should update previewed grade immediately")

        // 7. Selecting a new workout resets intensity back to 100% WITHOUT pushing a stale Soft-ERG guardrail first,
        //    and every arcadeShowcase gate matches nextZone at 100%
        engine.togglePlayPause() // resume playing so we can build up a real Soft-ERG guardrail
        XCTAssertTrue(engine.isPlaying)
        engine.setIntensityBias(0.85)
        engine.simulatedEffortMultiplier = 0.50 // pedal well below target so guardrail climbs
        for _ in 0..<80 {
            engine.advanceClock(dt: 0.25)
        }
        XCTAssertGreaterThan(engine.softErgGradeOffsetPercent, 0.25, "Expected non-zero guardrail before selectWorkout regression check")
        let expectedNewGrade = AutoGearSoftErgController.solveBaseGradePercent(
            targetWatts: Workout.arcadeShowcase.targetWatts(at: 0, ftp: engine.ftp, intensityBias: 1.0),
            preferredCadenceRPM: 88.0,
            drivetrainScale: engine.softErgDrivetrainScale
        )
        var publishedGradesDuringSelect: [Double] = []
        var pushedDuringSelect: [(ErgControlMode, Double, Double)] = []
        let gradeSub = engine.$softErgCommandedGradePercent.dropFirst().sink { publishedGradesDuringSelect.append($0) }
        engine.onTrainerControlPushForTesting = { mode, watts, grade in
            pushedDuringSelect.append((mode, watts, grade))
        }
        engine.selectWorkout(Workout.arcadeShowcase, startPlaying: false)
        engine.onTrainerControlPushForTesting = nil
        gradeSub.cancel()
        XCTAssertEqual(engine.intensityBias, 1.0, accuracy: 1e-6)
        XCTAssertEqual(engine.softErgGradeOffsetPercent, 0.0, accuracy: 1e-9, "selectWorkout must clear prior guardrail")
        XCTAssertEqual(engine.softErgCommandedGradePercent, expectedNewGrade, accuracy: 1e-6)
        XCTAssertEqual(pushedDuringSelect.count, 1, "selectWorkout must emit exactly one post-reset trainer control command")
        if let first = pushedDuringSelect.first {
            XCTAssertEqual(first.0, .softERG)
            XCTAssertEqual(first.2, expectedNewGrade, accuracy: 1e-6, "selectWorkout command must carry post-reset Soft-ERG grade")
        }
        XCTAssertFalse(
            publishedGradesDuringSelect.contains(where: { abs($0 - expectedNewGrade) > 1e-4 }),
            "selectWorkout must not emit a stale pre-reset Soft-ERG grade before controller reset: \(publishedGradesDuringSelect)"
        )
        for gate in engine.course.gates {
            XCTAssertEqual(gate.effectiveNextZone(ftp: engine.ftp, intensityBias: 1.0), gate.nextZone, "Gate '\(gate.label)' effectiveNextZone(1.0) must match nextZone")
        }

        // 7a. Recovery restoration must suppress intermediate trainer pushes across FTP, mode, and intensity updates
        let recTempDir = FileManager.default.temporaryDirectory.appendingPathComponent("ride_intensity_rec_\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: recTempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: recTempDir) }

        let recoveryWorkout = Workout(
            name: "Recovery Target Test",
            intervals: [
                WorkoutInterval(name: "Steady", duration: 120, startPowerFraction: 0.65)
            ]
        )
        let recSuite = "com.ride.tests.intensity.rec.\(UUID().uuidString)"
        let recDefaults = UserDefaults(suiteName: recSuite)!
        defer { recDefaults.removePersistentDomain(forName: recSuite) }

        let recRecorder1 = ActivityRecorder(activitiesDirectory: recTempDir, iCloudMirrorDirectory: nil)
        let recBle1 = BluetoothFTMSTrainer(userDefaults: recDefaults, persistRememberedDevices: false)
        let recEngine1 = makeIsolatedEngine(
            workout: recoveryWorkout,
            activityRecorder: recRecorder1,
            bluetoothTrainer: recBle1,
            startPlaying: false,
            userDefaults: recDefaults
        )
        recEngine1.trainerMode = .bluetooth
        recEngine1.ftp = 285
        recEngine1.ergControlMode = .softERG
        recEngine1.setIntensityBias(1.05)
        let tRec0 = Date(timeIntervalSince1970: 1_760_000_000)
        for sec in 0..<5 {
            let ts = tRec0.addingTimeInterval(Double(sec))
            recEngine1.injectTelemetryForTesting(TrainerTelemetry(watts: 190, cadenceRPM: 88, heartRateBPM: 140, timestamp: ts))
            recEngine1.advanceClock(dt: 1.0, now: ts)
        }
        recEngine1.flushRecoveryCheckpoint(now: tRec0.addingTimeInterval(5), sync: true)

        let recRecorder2 = ActivityRecorder(activitiesDirectory: recTempDir, iCloudMirrorDirectory: nil)
        let recBle2 = BluetoothFTMSTrainer(userDefaults: recDefaults, persistRememberedDevices: false)
        let recEngine2 = makeIsolatedEngine(
            workout: workout,
            activityRecorder: recRecorder2,
            bluetoothTrainer: recBle2,
            startPlaying: true,
            userDefaults: recDefaults
        )
        // Build up a stale Soft-ERG guardrail + different FTP/bias before resuming the recovered ride
        recEngine2.ftp = 240
        recEngine2.ergControlMode = .softERG
        recEngine2.softErgPreferredCadence = 88.0
        recEngine2.resetSoftErgCalibration()
        recEngine2.setIntensityBias(0.85)
        for _ in 0..<80 {
            recEngine2.advanceClock(dt: 0.25)
        }
        XCTAssertGreaterThan(recEngine2.softErgGradeOffsetPercent, 0.25)

        var pushedDuringRecovery: [(ErgControlMode, Double, Double)] = []
        recEngine2.onTrainerControlPushForTesting = { mode, watts, grade in
            pushedDuringRecovery.append((mode, watts, grade))
        }
        XCTAssertTrue(recEngine2.resumeRecoveredRide())
        recEngine2.onTrainerControlPushForTesting = nil

        let expectedRecWatts = max(30.0, (0.65 * 285.0 * 1.05).rounded())
        let expectedRecGrade = AutoGearSoftErgController.solveBaseGradePercent(
            targetWatts: expectedRecWatts,
            preferredCadenceRPM: 88.0,
            drivetrainScale: recEngine2.softErgDrivetrainScale
        )
        XCTAssertEqual(pushedDuringRecovery.count, 1, "resumeRecoveredRide must send exactly one post-reset trainer control command, got \(pushedDuringRecovery)")
        if let cmd = pushedDuringRecovery.first {
            XCTAssertEqual(cmd.0, .softERG)
            XCTAssertEqual(cmd.1, expectedRecWatts, accuracy: 0.5)
            XCTAssertEqual(cmd.2, expectedRecGrade, accuracy: 1e-6, "resumeRecoveredRide command must not carry stale pre-recovery guardrail")
        }

        // 7b. Low-FTP 30W floor zone parity across HUD, road signs, and workout profile (50 W FTP, 40% * 50% -> 30 W = 60% FTP = Endurance)
        let lowFtpWorkout = Workout(
            name: "Low FTP Floor Test",
            intervals: [
                WorkoutInterval(name: "Easy", duration: 60, startPowerFraction: 0.40),
                WorkoutInterval(name: "Easy 2", duration: 60, startPowerFraction: 0.40)
            ]
        )
        let lowFtpEngine = makeIsolatedEngine(workout: lowFtpWorkout, userDefaults: defaults)
        lowFtpEngine.ftp = 50
        lowFtpEngine.setIntensityBias(0.50)
        XCTAssertEqual(lowFtpEngine.targetWatts, 30.0, accuracy: 0.5)
        XCTAssertEqual(lowFtpEngine.currentZone, .endurance, "30 W at 50 W FTP is 60% FTP -> Endurance")
        if let lowGate = lowFtpEngine.course.gates.first(where: { !$0.isFinish }) {
            XCTAssertEqual(lowGate.effectiveNextZone(ftp: 50, intensityBias: 0.50), .endurance, "Road sign zone must honor 30 W floor at low FTP")
        }

        // 7c. Four-digit ramp wattage fits inside road-sign plate width without truncation
        let wideRampText = "1000→1200W"
        let wideRampFontSize = SectionSignBuilder.heroPowerFontSize(for: wideRampText, isRamp: true, maxWidth: 464)
        let wideRampWidth = (wideRampText as NSString).size(withAttributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: wideRampFontSize, weight: .black)]).width
        XCTAssertLessThanOrEqual(wideRampWidth, 464.0, "4-digit ramp road sign label must fit within 464 pt plate width")

        // 7d. Desk Simulator aligns with the engine's 30 W minimum floor
        let simTrainer = SimulatedTrainer()
        simTrainer.setTargetERGPower(watts: 30)
        XCTAssertEqual(simTrainer.targetWatts, 30.0, accuracy: 1e-6)
        simTrainer.setTargetERGPower(watts: 15)
        XCTAssertEqual(simTrainer.targetWatts, 30.0, accuracy: 1e-6)

        // 8. Slider mapping: all 151 percentages (50..200) must be monotonic, reachable, and round-trip in both normalized and inset pixel coordinates
        let trackWidth: CGFloat = 190.0
        var prevNorm = -1.0
        for pct in 50...200 {
            let b = Double(pct) / 100.0
            let norm = IntensitySliderMapping.normalizedPosition(for: b)
            XCTAssertGreaterThan(norm, prevNorm, "Slider mapping must be strictly monotonic at \(pct)%")
            prevNorm = norm
            XCTAssertEqual(IntensitySliderMapping.bias(forNormalizedPosition: norm), b, accuracy: 1e-6, "Normalized round-trip failed at \(pct)%")
            let x = IntensitySliderMapping.thumbX(for: b, trackWidth: trackWidth)
            XCTAssertEqual(IntensitySliderMapping.bias(forTrackX: x, trackWidth: trackWidth), b, accuracy: 1e-6, "Track pixel round-trip failed at \(pct)% (x=\(x))")
        }
        XCTAssertEqual(IntensitySliderMapping.normalizedPosition(for: 0.50), 0.0, accuracy: 1e-6)
        XCTAssertEqual(IntensitySliderMapping.normalizedPosition(for: 1.00), 0.5, accuracy: 1e-6)
        XCTAssertEqual(IntensitySliderMapping.normalizedPosition(for: 2.00), 1.0, accuracy: 1e-6)
        XCTAssertEqual(IntensitySliderMapping.bias(forNormalizedPosition: 0.49), 1.00, accuracy: 1e-6, "Magnetic detent near 100%")
        XCTAssertEqual(IntensitySliderMapping.bias(forNormalizedPosition: 0.51), 1.00, accuracy: 1e-6, "Magnetic detent near 100%")
        XCTAssertEqual(IntensitySliderMapping.bias(forNormalizedPosition: .nan), 1.00, accuracy: 1e-6)

        // 9. Workout profile 30 W floor (including ramps crossing 30 W)
        let flatLow = WorkoutProfileView.effectiveIntervalProfile(startPowerFraction: 0.40, endPowerFraction: 0.40, intensityBias: 0.50, ftp: 100.0)
        XCTAssertEqual(flatLow.count, 2)
        XCTAssertEqual(flatLow[0].fraction, 0.30, accuracy: 1e-6, "40% * 50% of 100W = 20W must clamp to 30W (0.30 FTP)")
        XCTAssertEqual(flatLow[1].fraction, 0.30, accuracy: 1e-6)

        let rampCross = WorkoutProfileView.effectiveIntervalProfile(startPowerFraction: 0.40, endPowerFraction: 0.80, intensityBias: 0.50, ftp: 100.0)
        XCTAssertEqual(rampCross.count, 3, "Ramp crossing 30W floor (20W -> 40W) should insert inflection vertex")
        XCTAssertEqual(rampCross[0].t, 0.0, accuracy: 1e-6)
        XCTAssertEqual(rampCross[0].fraction, 0.30, accuracy: 1e-6)
        XCTAssertEqual(rampCross[1].t, 0.5, accuracy: 1e-6)
        XCTAssertEqual(rampCross[1].fraction, 0.30, accuracy: 1e-6)
        XCTAssertEqual(rampCross[2].t, 1.0, accuracy: 1e-6)
        XCTAssertEqual(rampCross[2].fraction, 0.40, accuracy: 1e-6)

        // 10. 3D sign texture rebuild coalescing during live intensity drag vs immediate rebuild on snapshot/FTP change
        let key100 = MetalRideRenderer.SignCacheKey(ftpTenths: 2500, biasPercent: 100, ergMode: .strictERG, unitSystem: .metric)
        let key99 = MetalRideRenderer.SignCacheKey(ftpTenths: 2500, biasPercent: 99, ergMode: .strictERG, unitSystem: .metric)
        let keyFtp = MetalRideRenderer.SignCacheKey(ftpTenths: 2600, biasPercent: 100, ergMode: .strictERG, unitSystem: .metric)
        XCTAssertFalse(
            MetalRideRenderer.shouldRebuildSignTextures(geometryChanged: false, isSnapshot: false, previousKey: key100, newKey: key99, now: 10.05, lastRebuildTime: 10.00),
            "Rapid bias-only changes within throttle window must coalesce"
        )
        XCTAssertTrue(
            MetalRideRenderer.shouldRebuildSignTextures(geometryChanged: false, isSnapshot: false, previousKey: key100, newKey: key99, now: 10.25, lastRebuildTime: 10.00),
            "Bias-only change must catch up once throttle interval elapses"
        )
        XCTAssertTrue(
            MetalRideRenderer.shouldRebuildSignTextures(geometryChanged: false, isSnapshot: true, previousKey: key100, newKey: key99, now: 10.01, lastRebuildTime: 10.00),
            "Offline snapshot rendering must bypass bias throttle"
        )
        XCTAssertTrue(
            MetalRideRenderer.shouldRebuildSignTextures(geometryChanged: false, isSnapshot: false, previousKey: key100, newKey: keyFtp, now: 10.01, lastRebuildTime: 10.00),
            "FTP/mode/unit changes must rebuild immediately"
        )
    }

    @MainActor
    func testRideEnginePersistedSettingsRespectInjectedUserDefaults() throws {
        let suiteA = makeIsolatedDefaults()
        let suiteB = makeIsolatedDefaults()
        let jerseyAppSupport = makeIsolatedTempDirectory("ride-jersey-reload")

        // Mutate all settings that previously read/wrote UserDefaults.standard directly.
        let writer = makeIsolatedEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            userDefaults: suiteA,
            appSupportDirectory: jerseyAppSupport
        )
        var customWildlife = WildlifeDensitySettings.default
        customWildlife[.stag] = 0.25
        customWildlife[.brachiosaurus] = 0.0
        writer.wildlifeDensities = customWildlife
        writer.sectionMarkerStyle = .overheadGate
        writer.continueAfterWorkout = false
        writer.renderPerformance = RenderPerformanceSettings(quality: .quiet, renderScale: 0.65, maxFPS: .fps30)
        var customAppearance = RiderAppearanceSettings.default
        customAppearance.useCustomJerseyColor = true
        customAppearance.jerseyColor = RiderColor(red: 0.15, green: 0.72, blue: 0.44)
        writer.riderAppearance = customAppearance
        var customJersey = CustomJerseySettings.default
        customJersey.isEnabled = true
        customJersey.zoom = 2.25
        customJersey.flipHorizontal = true
        writer.customJersey = customJersey

        // A second engine sharing suiteA reloads all persisted values, including customJersey via loadSavedCustomJersey().
        let reloaded = makeIsolatedEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: true,
            userDefaults: suiteA,
            appSupportDirectory: jerseyAppSupport
        )
        XCTAssertEqual(reloaded.wildlifeDensities, customWildlife)
        XCTAssertEqual(reloaded.sectionMarkerStyle, .overheadGate)
        XCTAssertFalse(reloaded.continueAfterWorkout)
        XCTAssertEqual(reloaded.renderPerformance, writer.renderPerformance)
        XCTAssertEqual(reloaded.riderAppearance, customAppearance)
        XCTAssertEqual(reloaded.customJersey.zoom, 2.25, accuracy: 1e-6)
        XCTAssertTrue(reloaded.customJersey.flipHorizontal)
        XCTAssertFalse(reloaded.customJersey.isEnabled, "Without a persisted jersey photo in isolated storage, reload must disable custom jersey cleanly")

        // An engine using a separate suiteB stays completely isolated from suiteA.
        let isolated = makeIsolatedEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: true,
            userDefaults: suiteB,
            appSupportDirectory: makeIsolatedTempDirectory("ride-jersey-isolated")
        )
        XCTAssertEqual(isolated.wildlifeDensities, .default)
        XCTAssertEqual(isolated.sectionMarkerStyle, .roadSign)
        XCTAssertTrue(isolated.continueAfterWorkout)
        XCTAssertEqual(isolated.renderPerformance, .high)
        XCTAssertEqual(isolated.riderAppearance, .default)
        XCTAssertEqual(isolated.customJersey, .default)

        // Legacy wildlife density keys migrate from the injected suite rather than UserDefaults.standard.
        let legacySuite = makeIsolatedDefaults()
        legacySuite.set(0.35, forKey: "ride.wildlifeDensity")
        legacySuite.set(false, forKey: "ride.includePrehistoricWildlife")
        let migrated = makeIsolatedEngine(workout: .arcadeShowcase, userDefaults: legacySuite)
        XCTAssertEqual(migrated.wildlifeDensities[.stag], 0.35, accuracy: 1e-6)
        XCTAssertEqual(migrated.wildlifeDensities[.brachiosaurus], 0.0, accuracy: 1e-6)
    }
}

/// Read-only inputs shared by the `testLargeAnimalsAvoidTrees…` tests. Each is built at most once per process: a serial run
/// shares the worlds, and a parallel run (one process per test) only builds the ones that test needs.
private enum LargeAnimalFixtures {
    typealias RigCheck = (bone: LandAnimalBone, bind: SIMD4<Float>, pad: Float, label: String)

    /// Pinned historical-coordinate tree/corridor regression course (d=167.5m, d=1458m, d=8373m, etc.)
    static let course = RideTests.makePinnedGeometryFixtureCourse(from: .arcadeShowcase)
    static let alpine = AlpineHighMeshBuilder.buildCourseData(course: course)
    static let forest = NatureMeshBuilder.buildCourseData(course: course)
    static let valleyBuild: RiverValleyCourseBuild = RiverValleyMeshBuilder.build(for: course)
    static let valley: NatureCourseData = valleyBuild.data
    static let valleyCourse: Course = valleyBuild.adaptedCourse

    static let flatMeadow = CourseGenerator.generate(from: Workout(
        name: "Flat Meadow",
        subtitle: "",
        category: "Test",
        intervals: [WorkoutInterval(name: "Endurance", duration: 90, startPowerFraction: 0.65)]
    ))

    static let brachRigChecks: [RigCheck] = [
        (.thorax, SIMD4<Float>( 0.00,  4.95, -2.90, 1), 0.25, "shoulder"),
        (.head,   SIMD4<Float>( 0.00, 12.22, -7.08, 1), 0.15, "head"),
        (.neck1,  SIMD4<Float>( 0.00,  9.12, -4.62, 1), 0.25, "neck"),
        (.pelvis, SIMD4<Float>( 0.00,  3.80,  1.95, 1), 0.90, "rearTorso"),
        (.tail0,  SIMD4<Float>( 0.00,  3.65,  2.95, 1), 0.65, "tailBase"),
        (.tail1,  SIMD4<Float>( 0.00,  2.55,  7.05, 1), 0.18, "tailMid"),
        (.tail2,  SIMD4<Float>(-0.22,  2.32,  8.35, 1), 0.05, "tail2L"),
        (.tail2,  SIMD4<Float>( 0.22,  2.32,  8.35, 1), 0.05, "tail2R"),
        (.tail2,  SIMD4<Float>( 0.00,  2.15, 10.45, 1), 0.05, "tailTip")
    ]

    static let tricRigChecks: [RigCheck] = [
        (.head,  SIMD4<Float>( 0.00, 1.24, -3.68, 1), 0.06, "snout"),
        (.head,  SIMD4<Float>(-0.48, 2.34, -3.76, 1), 0.04, "browHornL"),
        (.head,  SIMD4<Float>( 0.48, 2.34, -3.76, 1), 0.04, "browHornR"),
        (.head,  SIMD4<Float>( 0.00, 1.98, -2.34, 1), 0.12, "frill"),
        (.head,  SIMD4<Float>(-1.39, 2.82, -1.84, 1), 0.04, "frillTipL"),
        (.head,  SIMD4<Float>( 1.39, 2.82, -1.84, 1), 0.04, "frillTipR"),
        (.tail1, SIMD4<Float>( 0.00, 1.12,  3.88, 1), 0.08, "tailMid"),
        (.tail2, SIMD4<Float>( 0.00, 0.96,  5.18, 1), 0.05, "tailTip")
    ]

    static let stagAntlerChecks: [RigCheck] = [
        (.head, SIMD4<Float>(-0.43, 2.68, -0.78, 1.0), 0.02, "antlerBeamL"),
        (.head, SIMD4<Float>( 0.43, 2.68, -0.78, 1.0), 0.02, "antlerBeamR"),
        (.head, SIMD4<Float>(-0.50, 2.67, -0.96, 1.0), 0.02, "antlerTineL"),
        (.head, SIMD4<Float>( 0.50, 2.67, -0.96, 1.0), 0.02, "antlerTineR"),
        (.head, SIMD4<Float>( 0.00, 1.86, -1.34, 1.0), 0.04, "stagSnout")
    ]
}
