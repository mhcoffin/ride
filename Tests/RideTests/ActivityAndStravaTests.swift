import AuthenticationServices
import XCTest
import MetalKit
import simd
@testable import Ride

final class ActivityAndStravaTests: XCTestCase {
    private var tempRoot: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("ride-activity-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        MockStravaURLProtocol.handler = nil
        MockStravaURLProtocol.asyncHandler = nil
        try super.tearDownWithError()
    }

    private func makeIsolatedDefaults() -> UserDefaults {
        let suite = "com.ride.tests.activity.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock {
            defaults.removePersistentDomain(forName: suite)
        }
        return defaults
    }

    // MARK: - Normalized Power & Summary Metrics

    func testNormalizedPowerAndTSSCalculation() {
        let start = Date(timeIntervalSince1970: 1_765_400_000)

        let shortSamples: [RecordedSample] = (0..<15).map { (i: Int) -> RecordedSample in
            RecordedSample(
                timestamp: start.addingTimeInterval(Double(i)),
                elapsedSeconds: Double(i + 1),
                watts: 250,
                cadenceRPM: 90,
                heartRateBPM: 145,
                speedMS: 9.0,
                distanceMeters: Double(i + 1) * 9.0,
                altitudeMeters: 100,
                grade: 0.02
            )
        }
        let shortSummary = RecordedActivity.summarize(
            samples: shortSamples,
            startTime: start,
            endTime: start.addingTimeInterval(15),
            timerSeconds: 15,
            ftp: 250
        )
        XCTAssertNil(shortSummary.normalizedPower)
        XCTAssertNil(shortSummary.tss)
        XCTAssertEqual(shortSummary.avgWatts ?? 0, 250, accuracy: 0.01)

        let steadySamples: [RecordedSample] = (0..<60).map { (i: Int) -> RecordedSample in
            RecordedSample(
                timestamp: start.addingTimeInterval(Double(i)),
                elapsedSeconds: Double(i + 1),
                watts: 250,
                cadenceRPM: 90,
                heartRateBPM: 150,
                speedMS: 10.0,
                distanceMeters: Double(i + 1) * 10.0,
                altitudeMeters: 100 + Double(i) * 0.2,
                grade: 0.02
            )
        }
        let steadySummary = RecordedActivity.summarize(
            samples: steadySamples,
            startTime: start,
            endTime: start.addingTimeInterval(60),
            timerSeconds: 60,
            ftp: 250
        )
        XCTAssertEqual(steadySummary.normalizedPower ?? 0, 250.0, accuracy: 0.01)
        XCTAssertEqual(steadySummary.intensityFactor ?? 0, 1.0, accuracy: 0.001)
        XCTAssertEqual(steadySummary.tss ?? 0, 100.0 / 60.0, accuracy: 0.05)
        XCTAssertEqual(steadySummary.ascentMeters, 59 * 0.2, accuracy: 0.01)

        let variableSamples: [RecordedSample] = (0..<60).map { (i: Int) -> RecordedSample in
            let w: Double = i < 30 ? 150.0 : 350.0
            return RecordedSample(
                timestamp: start.addingTimeInterval(Double(i)),
                elapsedSeconds: Double(i + 1),
                watts: w,
                cadenceRPM: 88.0,
                heartRateBPM: 155,
                speedMS: 10.0,
                distanceMeters: Double(i + 1) * 10.0,
                altitudeMeters: 100.0,
                grade: 0.0
            )
        }
        let np = RecordedActivity.computeNormalizedPower(from: variableSamples) ?? 0
        XCTAssertGreaterThan(np, 250.0, "4th-power Normalized Power must exceed average power on variable intervals")
    }

    // MARK: - FIT Binary Spec Validation (Header, CRCs, Exact Profile Field IDs & Values)

    private func makeTwoLapActivity() -> RecordedActivity {
        let start = Date(timeIntervalSince1970: 1_765_400_000)
        var samples: [RecordedSample] = []
        for i in 0..<90 {
            let pauseGap: TimeInterval = i >= 45 ? 10.0 : 0.0
            samples.append(RecordedSample(
                timestamp: start.addingTimeInterval(Double(i) + pauseGap),
                elapsedSeconds: Double(i + 1),
                watts: i < 45 ? 180.0 : 280.0,
                cadenceRPM: i < 45 ? 85.0 : 95.0,
                heartRateBPM: i < 45 ? 132 : 164,
                speedMS: i < 45 ? 9.5 : 8.2,
                distanceMeters: Double(i + 1) * 9.0,
                altitudeMeters: 200.0 + Double(i) * 0.5,
                grade: i < 45 ? 0.01 : 0.055
            ))
        }

        let end = start.addingTimeInterval(100)
        let lap1 = RecordedLap(
            name: "Warmup",
            startTime: start,
            endTime: start.addingTimeInterval(45),
            timerSeconds: 45,
            distanceMeters: 405,
            ascentMeters: 22.5,
            avgWatts: 180,
            maxWatts: 180,
            avgCadenceRPM: 85,
            maxCadenceRPM: 85,
            avgHeartRateBPM: 132,
            maxHeartRateBPM: 132,
            avgSpeedMS: 9.5,
            maxSpeedMS: 9.5
        )
        let lap2 = RecordedLap(
            name: "Sweet Spot",
            startTime: start.addingTimeInterval(55),
            endTime: end,
            timerSeconds: 45,
            distanceMeters: 405,
            ascentMeters: 22.5,
            avgWatts: 280,
            maxWatts: 280,
            avgCadenceRPM: 95,
            maxCadenceRPM: 95,
            avgHeartRateBPM: 164,
            maxHeartRateBPM: 164,
            avgSpeedMS: 8.2,
            maxSpeedMS: 8.2
        )
        let events = [
            RecordedTimerEvent(timestamp: start, kind: .start),
            RecordedTimerEvent(timestamp: start.addingTimeInterval(45), kind: .stop),
            RecordedTimerEvent(timestamp: start.addingTimeInterval(55), kind: .start),
            RecordedTimerEvent(timestamp: end, kind: .stop)
        ]
        let summary = RecordedActivity.summarize(
            samples: samples,
            startTime: start,
            endTime: end,
            timerSeconds: 90,
            ftp: 260,
            totalDistanceOverride: 810
        )
        return RecordedActivity(
            workoutName: "Test 2-Lap Ride",
            ftp: 260,
            isSimulated: false,
            startTime: start,
            endTime: end,
            samples: samples,
            laps: [lap1, lap2],
            timerEvents: events,
            summary: summary
        )
    }

    func testFITBinaryHeaderCRCsAndMessageDecoding() throws {
        try checkTwoLapFIT(FITActivityEncoder.encode(activity: makeTwoLapActivity(), timeZone: pacific))
    }

    private var pacific: TimeZone { TimeZone(secondsFromGMT: -8 * 3600)! }

    func testOptionalFITSessionRPE() throws {
        let activity = makeTwoLapActivity()
        for rating in 1...10 {
            let data = FITActivityEncoder.encode(activity: activity, perceivedExertion: rating, timeZone: pacific)
            try checkTwoLapFIT(data, expectedRPE: UInt8(rating * 10))
        }
        let unrated = FITActivityEncoder.encode(activity: activity)
        for invalid in [Int.min, 0, 11, Int.max] {
            XCTAssertEqual(FITActivityEncoder.encode(activity: activity, perceivedExertion: invalid), unrated)
        }
    }

    private func checkTwoLapFIT(_ fitData: Data, expectedRPE: UInt8? = nil) throws {
        // 1. Validate 14-byte FIT header
        XCTAssertGreaterThan(fitData.count, 16)
        XCTAssertEqual(fitData[0], 14)
        XCTAssertEqual(fitData[1], 0x20)
        let dataSize = readUInt32LE(fitData, offset: 4)
        XCTAssertEqual(Int(dataSize), fitData.count - 14 - 2)
        XCTAssertEqual(String(data: fitData.subdata(in: 8..<12), encoding: .ascii), ".FIT")

        // 2. Validate Header CRC-16 and trailing File CRC-16
        let expectedHeaderCRC = FITActivityEncoder.crc16(fitData.subdata(in: 0..<12))
        let storedHeaderCRC = readUInt16LE(fitData, offset: 12)
        XCTAssertEqual(storedHeaderCRC, expectedHeaderCRC)
        XCTAssertEqual(FITActivityEncoder.crc16(fitData.subdata(in: 0..<14)), 0)

        let body = fitData.subdata(in: 14..<(fitData.count - 2))
        let storedFileCRC = readUInt16LE(fitData, offset: fitData.count - 2)
        XCTAssertEqual(storedFileCRC, FITActivityEncoder.crc16(body))
        XCTAssertEqual(storedFileCRC, FITActivityEncoder.crc16(fitData.subdata(in: 0..<(fitData.count - 2))))

        // 3. Walk every definition and data message in body and assert exact FIT profile field IDs & values
        var localDefs: [UInt8: (global: UInt16, recordSize: Int, fields: [(num: UInt8, offset: Int, size: Int, baseType: UInt8)])] = [:]
        var globalCounts: [UInt16: Int] = [:]
        var sessionSport: UInt8?
        var sessionSubSport: UInt8?
        var sessionNumLaps: UInt16?
        var sessionThresholdPower: UInt16?
        var sessionRPE: UInt8?
        var lapTriggers: [UInt8] = []
        var recordTimestamps: [UInt32] = []
        var recordHasGPSField = false
        var activityLocalTS: UInt32?
        var activityEndTS: UInt32?

        var cursor = 0
        while cursor < body.count {
            let header = body[cursor]
            cursor += 1
            let isDefinition = (header & 0x40) != 0
            let localType = header & 0x0F

            if isDefinition {
                cursor += 1 // reserved
                XCTAssertEqual(body[cursor], 0)
                cursor += 1
                let globalNum = readUInt16LE(body, offset: cursor)
                cursor += 2
                let fieldCount = Int(body[cursor])
                cursor += 1

                var totalSize = 0
                var fields: [(num: UInt8, offset: Int, size: Int, baseType: UInt8)] = []
                for _ in 0..<fieldCount {
                    let fNum = body[cursor]
                    let fSize = Int(body[cursor + 1])
                    let fType = body[cursor + 2]
                    cursor += 3
                    fields.append((fNum, totalSize, fSize, fType))
                    totalSize += fSize
                }
                localDefs[localType] = (globalNum, totalSize, fields)
            } else {
                guard let def = localDefs[localType] else {
                    return XCTFail("Data message referenced undefined local type \(localType)")
                }
                let payload = body.subdata(in: cursor..<(cursor + def.recordSize))
                cursor += def.recordSize
                globalCounts[def.global, default: 0] += 1

                switch def.global {
                case 20: // record
                    for f in def.fields {
                        if f.num == 253 {
                            recordTimestamps.append(readUInt32LE(payload, offset: f.offset))
                        } else if f.num == 0 || f.num == 1 {
                            recordHasGPSField = true
                        }
                    }
                case 19: // lap
                    for f in def.fields {
                        if f.num == 24 { lapTriggers.append(payload[f.offset]) }
                    }
                case 18: // session
                    for f in def.fields {
                        if f.num == 5 { sessionSport = payload[f.offset] }
                        if f.num == 6 { sessionSubSport = payload[f.offset] }
                        if f.num == 26 { sessionNumLaps = readUInt16LE(payload, offset: f.offset) }
                        if f.num == 45 {
                            XCTAssertEqual(f.baseType, 0x84, "threshold_power must be uint16")
                            sessionThresholdPower = readUInt16LE(payload, offset: f.offset)
                        }
                        if f.num == 193 {
                            XCTAssertNil(sessionRPE, "Only one workout_rpe per session")
                            XCTAssertEqual(f.size, 1)
                            XCTAssertEqual(f.baseType, 0x02, "workout_rpe must be uint8")
                            sessionRPE = payload[f.offset]
                        }
                    }
                case 34: // activity
                    for f in def.fields {
                        if f.num == 253 { activityEndTS = readUInt32LE(payload, offset: f.offset) }
                        if f.num == 5 { activityLocalTS = readUInt32LE(payload, offset: f.offset) }
                    }
                default:
                    break
                }
            }
        }

        XCTAssertEqual(cursor, body.count)
        XCTAssertEqual(globalCounts[0], 1)
        XCTAssertEqual(globalCounts[49], 1)
        XCTAssertEqual(globalCounts[23], 1)
        XCTAssertEqual(globalCounts[21], 4)
        XCTAssertEqual(globalCounts[20], 90)
        XCTAssertEqual(globalCounts[19], 2)
        XCTAssertEqual(globalCounts[18], 1)
        XCTAssertEqual(globalCounts[34], 1)

        XCTAssertEqual(sessionSport, 2)
        XCTAssertEqual(sessionSubSport, 6, "Indoor cycling FIT must set sub_sport = 6 (indoor_cycling)")
        XCTAssertFalse(recordHasGPSField, "Indoor cycling FIT must not emit synthetic GPS coordinates")
        XCTAssertEqual(sessionNumLaps, 2)
        XCTAssertEqual(sessionThresholdPower, 260, "FTP must be written to FIT session field 45 (threshold_power)")
        XCTAssertEqual(sessionRPE, expectedRPE)
        XCTAssertEqual(lapTriggers, [1, 7], "Non-final lap trigger must be 1 (time) and final lap trigger 7 (session_end)")

        for i in 1..<recordTimestamps.count {
            XCTAssertGreaterThan(recordTimestamps[i], recordTimestamps[i - 1], "FIT record timestamps must strictly increase")
        }

        if let endTS = activityEndTS, let localTS = activityLocalTS {
            XCTAssertEqual(Int64(localTS) - Int64(endTS), -8 * 3600)
        } else {
            XCTFail("Expected activity timestamps")
        }
    }

    // MARK: - ActivityRecorder Lifecycle, Laps, Distance Continuity, Jitter & Persistence

    @MainActor
    func testActivityRecorderLapsDistanceContinuityAndPersistence() throws {
        let localDir = tempRoot.appendingPathComponent("LocalActivities", isDirectory: true)
        let cloudRoot = tempRoot.appendingPathComponent("FakeCloudDocs", isDirectory: true)
        let cloudActivitiesDir = cloudRoot.appendingPathComponent("RideActivities", isDirectory: true)
        try FileManager.default.createDirectory(at: cloudRoot, withIntermediateDirectories: true)

        let recorder = ActivityRecorder(
            activitiesDirectory: localDir,
            iCloudMirrorDirectory: cloudActivitiesDir
        )
        XCTAssertFalse(recorder.canFinishRide)

        let start = Date(timeIntervalSince1970: 1_765_410_000)
        // 20 Hz ticks for 6 seconds in Interval 0 (with slight timestamp jitter)
        for tick in 0..<120 {
            let jitter = (tick % 3 == 0) ? -0.01 : 0.005
            let t = start.addingTimeInterval(Double(tick) * 0.05 + jitter)
            recorder.ingestTick(
                now: t,
                dt: 0.05,
                isActive: true,
                isSimulated: false,
                workoutName: "Threshold Test",
                intervalIndex: 0,
                intervalName: "Warmup",
                watts: 175,
                cadenceRPM: 88,
                heartRateBPM: 130,
                speedMS: 9.0,
                altitudeMeters: 50 + Double(tick) * 0.025,
                grade: 0.02
            )
        }
        XCTAssertTrue(recorder.canFinishRide)

        // Pause
        recorder.ingestTick(
            now: start.addingTimeInterval(6.05),
            dt: 0.05,
            isActive: false,
            isSimulated: false,
            workoutName: "Threshold Test",
            intervalIndex: 0,
            intervalName: "Warmup",
            watts: 0,
            cadenceRPM: 0,
            heartRateBPM: nil,
            speedMS: 0,
            altitudeMeters: 53,
            grade: 0.02
        )
        XCTAssertTrue(recorder.isTimerPaused)

        // Resume into Interval 1 for 5 seconds at 20 Hz
        for tick in 0..<100 {
            let t = start.addingTimeInterval(9.0 + Double(tick) * 0.05)
            recorder.ingestTick(
                now: t,
                dt: 0.05,
                isActive: true,
                isSimulated: false,
                workoutName: "Threshold Test",
                intervalIndex: 1,
                intervalName: "Threshold",
                watts: 270,
                cadenceRPM: 92,
                heartRateBPM: 162,
                speedMS: 8.5,
                altitudeMeters: 53 + Double(tick) * 0.04,
                grade: 0.06
            )
        }

        // Snapshot without discarding ("Keep Riding") must not mutate live recording
        let midSnap = try XCTUnwrap(recorder.makeSnapshot(workoutName: "Threshold Test", ftp: 260, now: start.addingTimeInterval(14.5)))
        XCTAssertEqual(midSnap.laps.count, 2)
        XCTAssertTrue(recorder.isRecording)

        // Sum of lap distances must equal session distance (no lost boundary distance)
        let lapDistSum = midSnap.laps.reduce(0.0) { $0 + $1.distanceMeters }
        XCTAssertEqual(lapDistSum, midSnap.summary.distanceMeters, accuracy: 0.01)

        // Rounded FIT timestamps across all samples must strictly increase
        let fitTimestamps = midSnap.samples.map { FITActivityEncoder.fitTimestamp(from: $0.timestamp) }
        for i in 1..<fitTimestamps.count {
            XCTAssertGreaterThan(fitTimestamps[i], fitTimestamps[i - 1])
        }

        let saved = try recorder.saveActivity(midSnap, title: "Morning Threshold", perceivedExertion: 7)
        let expected = FITActivityEncoder.encode(activity: midSnap, perceivedExertion: 7)
        XCTAssertEqual(try Data(contentsOf: recorder.fitFileURL(for: saved)), expected)
        XCTAssertEqual(try Data(contentsOf: cloudActivitiesDir.appendingPathComponent(saved.fitFileName)), expected)

        recorder.markUploadedToStrava(activityID: saved.id, stravaActivityID: 123456789)
        let reloaded = ActivityRecorder(activitiesDirectory: localDir, iCloudMirrorDirectory: cloudActivitiesDir)
        XCTAssertEqual(reloaded.savedActivities.count, 1)
        XCTAssertEqual(reloaded.savedActivities[0].stravaActivityID, 123456789)
    }

    func testFITFileNameSanitization() {
        let d = Date(timeIntervalSince1970: 1_765_410_000)
        let unicode = ActivityRecorder.makeFITFileName(date: d, title: "Étape d'Alpe: 3×10 / VO2!")
        XCTAssertTrue(unicode.hasSuffix(".fit"))
        XCTAssertFalse(unicode.contains("/"))
        XCTAssertFalse(unicode.contains(":"))
        XCTAssertTrue(unicode.contains("Etape-d-Alpe-3-10-VO2"))

        let empty = ActivityRecorder.makeFITFileName(date: d, title: "   !!!   ")
        XCTAssertTrue(empty.hasSuffix("_Ride.fit"))

        let longTitle = String(repeating: "A", count: 120)
        let longName = ActivityRecorder.makeFITFileName(date: d, title: longTitle)
        XCTAssertLessThanOrEqual(longName.count, 20 + 48 + 4)
    }

    // MARK: - Engine Integration: Auto-Save Real Rides, Bluetooth Nil HR, Freeze Events

    @MainActor
    func testBluetoothModeClearsSimulatedHRAndAutoSavesRealRideOnWorkoutSwitch() throws {
        let dir = tempRoot.appendingPathComponent("AutoSave", isDirectory: true)
        let recorder = ActivityRecorder(activitiesDirectory: dir, iCloudMirrorDirectory: nil)
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )

        // Simulator records 6s, then switching to Bluetooth discards fake simulator data & clears fake 122 bpm HR
        for _ in 0..<6 { engine.advanceClock(dt: 1.0) }
        XCTAssertTrue(recorder.isRecording)
        engine.trainerMode = .bluetooth
        XCTAssertFalse(recorder.isRecording)
        XCTAssertTrue(recorder.savedActivities.isEmpty, "Simulator ride should not be auto-saved on mode switch")
        XCTAssertNil(engine.heartRateBPM, "Entering Bluetooth mode must clear simulated 122 bpm HR")

        // Real KICKR ride with NO HR strap (heartRateBPM == nil)
        for _ in 0..<8 {
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 220, cadenceRPM: 90, heartRateBPM: nil))
            engine.advanceClock(dt: 1.0)
        }
        XCTAssertNil(engine.heartRateBPM)
        XCTAssertTrue(recorder.canFinishRide)
        let bleSnap = try XCTUnwrap(recorder.makeSnapshot(workoutName: engine.currentWorkout.name, ftp: engine.ftp))
        XCTAssertNil(bleSnap.summary.avgHeartRateBPM, "KICKR ride without HR strap must not record fake HR")

        // Selecting another workout must auto-save the real BLE ride instead of silently discarding it
        engine.selectWorkout(Workout.sampleLibrary.last ?? .arcadeShowcase, startPlaying: true)
        XCTAssertEqual(recorder.savedActivities.count, 1, "Real BLE ride must be auto-saved before workout switch")
        XCTAssertFalse(recorder.savedActivities[0].isSimulated)
    }

    @MainActor
    func testLoadingNewWorkoutStartsPausedPedalToStartAndResumesOnPedaling() {
        let recorder = ActivityRecorder(
            activitiesDirectory: tempRoot.appendingPathComponent("PedalToStart", isDirectory: true),
            iCloudMirrorDirectory: nil
        )
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            startPlaying: false,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        XCTAssertFalse(engine.isPlaying)
        XCTAssertTrue(engine.isWaitingToStart)
        XCTAssertTrue(engine.isEffectivelyPaused)
        XCTAssertEqual(engine.elapsed, 0, accuracy: 1e-6)

        // Advancing clock while waiting does not move workout timer or start recording
        engine.advanceClock(dt: 1.0)
        XCTAssertEqual(engine.elapsed, 0, accuracy: 1e-6)
        XCTAssertFalse(recorder.isRecording)

        // Switching to Bluetooth and loading a new workout via addAndSelectWorkout stays paused waiting to start
        engine.trainerMode = .bluetooth
        let nextWorkout = Workout.sampleLibrary.last ?? .arcadeShowcase
        engine.addAndSelectWorkout(nextWorkout, persist: false)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertTrue(engine.isWaitingToStart)
        XCTAssertEqual(engine.currentWatts, 0)
        XCTAssertEqual(engine.cadenceRPM, 0)

        // Zero-cadence BLE packet keeps it paused in "pedal to start"
        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 0, cadenceRPM: 0, heartRateBPM: 110))
        engine.advanceClock(dt: 1.0)
        XCTAssertTrue(engine.isWaitingToStart)
        XCTAssertFalse(engine.isPlaying)
        XCTAssertEqual(engine.elapsed, 0, accuracy: 1e-6)

        // First real pedal stroke starts the workout & recording immediately
        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 165, cadenceRPM: 82, heartRateBPM: 128))
        XCTAssertFalse(engine.isWaitingToStart)
        XCTAssertTrue(engine.isPlaying)
        engine.advanceClock(dt: 1.0)
        XCTAssertGreaterThan(engine.elapsed, 0.2)
        XCTAssertTrue(recorder.isRecording)
    }

    @MainActor
    func testPauseDuringBluetoothAutoPauseStopsPlaybackWithoutResuming() {
        let recorder = ActivityRecorder(
            activitiesDirectory: tempRoot.appendingPathComponent("AutoPauseFinish", isDirectory: true),
            iCloudMirrorDirectory: nil
        )
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        engine.trainerMode = .bluetooth

        // Pedal actively for 6 seconds so a real ride is recorded
        for _ in 0..<6 {
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 210, cadenceRPM: 88, heartRateBPM: 148))
            engine.advanceClock(dt: 1.0)
        }
        XCTAssertTrue(recorder.canFinishRide)
        XCTAssertTrue(engine.isPlaying)
        XCTAssertFalse(engine.isAutoPaused)

        // Stop pedaling for > 2.2s so Bluetooth auto-pause activates (isPlaying stays true, isAutoPaused becomes true)
        engine.injectTelemetryForTesting(TrainerTelemetry(watts: 0, cadenceRPM: 0, heartRateBPM: 140))
        for _ in 0..<3 {
            engine.advanceClock(dt: 1.0)
        }
        XCTAssertTrue(engine.isPlaying)
        XCTAssertTrue(engine.isAutoPaused)

        // Simulating RideFinishSheetView.onAppear calling engine.pause() must pause cleanly, NOT resume!
        engine.pause()
        XCTAssertFalse(engine.isPlaying, "pause() during auto-pause must stop playback instead of resuming")
        XCTAssertFalse(engine.isAutoPaused)
        XCTAssertTrue(recorder.isTimerPaused)
    }

    @MainActor
    func testFreezeEmitsTimerStopEvent() throws {
        let recorder = ActivityRecorder(
            activitiesDirectory: tempRoot.appendingPathComponent("FreezeEvents", isDirectory: true),
            iCloudMirrorDirectory: nil
        )
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        for _ in 0..<6 { engine.advanceClock(dt: 1.0) }
        XCTAssertFalse(recorder.isTimerPaused)

        engine.freeze()
        XCTAssertTrue(recorder.isTimerPaused, "Freezing simulator must emit a timer stop event")
    }

    // MARK: - Strava Multipart, Scope, Duplicate, Refresh, 401 Retry, Error & Loopback Tests

    func testStravaMultipartScopeDuplicateAndCallbackParser() {
        let fitBytes = Data([0x0E, 0x20, 0x54, 0x08, 0x2E, 0x46, 0x49, 0x54])
        // Default trainer must be true ("1") so Strava records clean indoor rides with no synthetic GPS map
        let defaultBody = StravaMultipartBuilder.buildFITUploadBody(
            boundary: "TESTBOUNDARY",
            fitData: fitBytes,
            fileName: "morning.fit",
            name: "Sweet Spot 3x10",
            description: "Recorded with Ride",
            externalID: "abc-123"
        )
        let defaultText = String(decoding: defaultBody, as: UTF8.self)
        XCTAssertTrue(defaultText.contains("name=\"trainer\"\r\n\r\n1\r\n"))

        let body = StravaMultipartBuilder.buildFITUploadBody(
            boundary: "TESTBOUNDARY",
            fitData: fitBytes,
            fileName: "morning.fit",
            name: "Sweet Spot 3x10",
            description: "Recorded with Ride",
            externalID: "abc-123",
            trainer: true
        )
        let bodyText = String(decoding: body, as: UTF8.self)
        XCTAssertTrue(bodyText.contains("name=\"data_type\"\r\n\r\nfit\r\n"))
        XCTAssertTrue(bodyText.contains("name=\"trainer\"\r\n\r\n1\r\n"))
        XCTAssertTrue(bodyText.contains("name=\"name\"\r\n\r\nSweet Spot 3x10\r\n"))
        XCTAssertTrue(bodyText.contains("filename=\"morning.fit\""))
        XCTAssertNotNil(body.range(of: fitBytes))

        let req = "GET /callback?code=authcode99&state=nonce42&scope=read,activity:write HTTP/1.1\r\nHost: localhost\r\n\r\n"
        let parsed = StravaMultipartBuilder.parseCallbackQuery(fromHTTPRequest: req)
        XCTAssertEqual(parsed?.path, "/callback")
        XCTAssertEqual(parsed?.query["code"], "authcode99")
        XCTAssertEqual(parsed?.query["state"], "nonce42")
        XCTAssertNil(StravaMultipartBuilder.parseCallbackQuery(fromHTTPRequest: "POST /callback HTTP/1.1\r\n\r\n"))

        XCTAssertTrue(StravaMultipartBuilder.hasActivityWriteScope("read,activity:write"))
        XCTAssertFalse(StravaMultipartBuilder.hasActivityWriteScope("read"))
        XCTAssertFalse(StravaMultipartBuilder.hasActivityWriteScope(nil))
        XCTAssertFalse(StravaMultipartBuilder.hasActivityWriteScope(""))
        XCTAssertFalse(StravaMultipartBuilder.hasActivityWriteScope("   "))
        XCTAssertEqual(
            StravaMultipartBuilder.extractDuplicateActivityID(from: "ride.fit duplicate of activity 987654321"),
            987654321
        )
        XCTAssertEqual(
            StravaMultipartBuilder.extractDuplicateActivityID(from: "duplicate of <a href='/activities/112233'>ride</a>"),
            112233
        )
        XCTAssertNil(StravaMultipartBuilder.extractDuplicateActivityID(from: "file is empty"))
    }

    @MainActor
    func testStravaTokenRefresh401RetryDuplicateAndFailurePaths() async throws {
        let credsURL = tempRoot.appendingPathComponent("strava_credentials.json")
        let expiredCreds = StravaCredentials(
            clientID: "12345",
            clientSecret: "secret-xyz",
            accessToken: "old-expired-token",
            refreshToken: "refresh-token-1",
            expiresAt: Date().timeIntervalSince1970 - 60,
            athleteName: "Test Cyclist",
            athleteID: 42
        )
        try JSONEncoder().encode(expiredCreds).write(to: credsURL)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockStravaURLProtocol.self]
        let mockSession = URLSession(configuration: config)

        let suiteName = "com.ride.tests.strava.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 1. Expired token -> refresh -> upload -> 2 polls -> success + 0o600 permissions
        var pollCount = 0
        var refreshedTokenUsed = false
        MockStravaURLProtocol.handler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://www.strava.com/oauth/token" {
                let json = """
                {"access_token":"fresh-access-token","refresh_token":"refresh-token-2","expires_at":\(Int(Date().timeIntervalSince1970 + 21600))}
                """
                return (200, Data(json.utf8))
            }
            if urlStr == "https://www.strava.com/api/v3/uploads" {
                refreshedTokenUsed = (request.value(forHTTPHeaderField: "Authorization") == "Bearer fresh-access-token")
                return (201, Data(#"{"id":777,"status":"processing","activity_id":null,"error":null}"#.utf8))
            }
            if urlStr == "https://www.strava.com/api/v3/uploads/777" {
                pollCount += 1
                if pollCount == 1 {
                    return (200, Data(#"{"id":777,"status":"processing","activity_id":null,"error":null}"#.utf8))
                }
                return (200, Data(#"{"id":777,"status":"ready","activity_id":987654321,"error":null}"#.utf8))
            }
            return (404, Data())
        }

        let uploader = StravaUploader(
            credentialsURL: credsURL,
            urlSession: mockSession,
            userDefaults: defaults,
            brokerConfiguration: nil
        )
        let activityID = try await uploader.uploadFITData(
            Data([0x0E, 0x20, 0x00, 0x00]),
            fileName: "test.fit",
            title: "Test Spin",
            description: "Test",
            externalID: "ride-1",
            pollIntervalNanoseconds: 2_000_000
        )
        XCTAssertTrue(refreshedTokenUsed)
        XCTAssertEqual(pollCount, 2)
        XCTAssertEqual(activityID, 987654321)

        let attrs = try FileManager.default.attributesOfItem(atPath: credsURL.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // 2. HTTP 401 on upload triggers forced refresh + retry, and duplicate response reconciles activity ID
        var uploadAttempts = 0
        MockStravaURLProtocol.handler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://www.strava.com/api/v3/uploads" {
                uploadAttempts += 1
                if uploadAttempts == 1 {
                    return (401, Data(#"{"message":"Authorization Error"}"#.utf8))
                }
                return (201, Data(#"{"id":888,"error":"duplicate of activity 555666","activity_id":null}"#.utf8))
            }
            if urlStr == "https://www.strava.com/oauth/token" {
                let json = """
                {"access_token":"retry-token","refresh_token":"refresh-token-3","expires_at":\(Int(Date().timeIntervalSince1970 + 21600))}
                """
                return (200, Data(json.utf8))
            }
            return (404, Data())
        }
        let dupID = try await uploader.uploadFITData(
            Data([0x0E, 0x20]),
            fileName: "dup.fit",
            title: "Dup",
            description: "",
            externalID: "ride-1",
            pollIntervalNanoseconds: 2_000_000
        )
        XCTAssertEqual(uploadAttempts, 2)
        XCTAssertEqual(dupID, 555666)

        // 3. Poll timeout returns .uploadTimedOut
        MockStravaURLProtocol.handler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://www.strava.com/api/v3/uploads" {
                return (201, Data(#"{"id":999,"status":"processing","activity_id":null,"error":null}"#.utf8))
            }
            return (200, Data(#"{"id":999,"status":"processing","activity_id":null,"error":null}"#.utf8))
        }
        do {
            _ = try await uploader.uploadFITData(
                Data([0x0E, 0x20]),
                fileName: "slow.fit",
                title: "Slow",
                description: "",
                externalID: "ride-2",
                pollIntervalNanoseconds: 2_000_000,
                maxPollAttempts: 2
            )
            XCTFail("Expected uploadTimedOut")
        } catch let err as StravaError {
            XCTAssertEqual(err, .uploadTimedOut(uploadID: 999))
        }

        // 4. Revoked refresh token transitions authState to .failed
        MockStravaURLProtocol.handler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://www.strava.com/api/v3/uploads" {
                return (401, Data(#"{"message":"Unauthorized"}"#.utf8))
            }
            if urlStr == "https://www.strava.com/oauth/token" {
                return (400, Data(#"{"message":"Bad Request","errors":[{"code":"invalid"}]}"#.utf8))
            }
            return (404, Data())
        }
        do {
            _ = try await uploader.uploadFITData(
                Data([0x0E, 0x20]),
                fileName: "revoked.fit",
                title: "Revoked",
                description: "",
                externalID: "ride-3",
                pollIntervalNanoseconds: 2_000_000
            )
            XCTFail("Expected httpError on revoked refresh")
        } catch {
            guard case .failed = uploader.authState else {
                return XCTFail("Expected authState == .failed after revoked refresh, got \(uploader.authState)")
            }
        }
    }

    func testLoopbackServerStartAndCancelCleanly() async throws {
        let server = StravaOAuthLoopbackServer(expectedState: "state-123")
        let port = try await server.start()
        XCTAssertGreaterThan(port, 0)

        let waitTask = Task {
            try await server.waitForCallback(timeoutSeconds: 10)
        }
        try await Task.sleep(nanoseconds: 50_000_000)
        server.stop()

        do {
            _ = try await waitTask.value
            XCTFail("Expected cancellation when server stops")
        } catch is CancellationError {
            // expected
        }
    }

    func testStravaBrokerConfigurationValidationAndLoading() throws {
        let valid = try XCTUnwrap(
            StravaBrokerConfiguration(
                clientID: " 12345 ",
                baseURLString: "https://ride-strava-auth.example.workers.dev///"
            )
        )
        XCTAssertEqual(valid.clientID, "12345")
        XCTAssertEqual(valid.baseURL.absoluteString, "https://ride-strava-auth.example.workers.dev")
        XCTAssertEqual(valid.callbackURL.absoluteString, "https://ride-strava-auth.example.workers.dev/strava/callback")
        XCTAssertEqual(valid.exchangeURL.absoluteString, "https://ride-strava-auth.example.workers.dev/strava/exchange")
        XCTAssertEqual(valid.refreshURL.absoluteString, "https://ride-strava-auth.example.workers.dev/strava/refresh")

        let prefixed = try XCTUnwrap(
            StravaBrokerConfiguration(clientID: "99", baseURLString: "https://auth.example.com/ride/")
        )
        XCTAssertEqual(prefixed.callbackURL.absoluteString, "https://auth.example.com/ride/strava/callback")

        let localDev = try XCTUnwrap(
            StravaBrokerConfiguration(clientID: "99", baseURLString: "http://localhost:8787/")
        )
        XCTAssertEqual(localDev.exchangeURL.absoluteString, "http://localhost:8787/strava/exchange")
        XCTAssertNotNil(StravaBrokerConfiguration(clientID: "99", baseURLString: "http://127.0.0.1:8787"))

        // Reject insecure remote HTTP, empty/malformed IDs, query/fragment/userinfo, or missing host
        XCTAssertNil(StravaBrokerConfiguration(clientID: "99", baseURLString: "http://evil.example.com"))
        XCTAssertNil(StravaBrokerConfiguration(clientID: "", baseURLString: "https://broker.example.workers.dev"))
        XCTAssertNil(StravaBrokerConfiguration(clientID: "bad id", baseURLString: "https://broker.example.workers.dev"))
        XCTAssertNil(StravaBrokerConfiguration(clientID: "99", baseURLString: "https://broker.example.workers.dev?foo=bar"))
        XCTAssertNil(StravaBrokerConfiguration(clientID: "99", baseURLString: "https://broker.example.workers.dev#frag"))
        XCTAssertNil(StravaBrokerConfiguration(clientID: "99", baseURLString: "https://user:pass@broker.example.workers.dev"))
        XCTAssertNil(StravaBrokerConfiguration(clientID: "99", baseURLString: "https:///"))

        // Environment loading
        let fromEnv = StravaBrokerConfiguration.loadDefault(
            bundle: Bundle(for: Self.self),
            environment: [
                StravaBrokerConfiguration.envClientIDKey: "54321",
                StravaBrokerConfiguration.envBrokerURLKey: "https://env-broker.example.workers.dev/"
            ]
        )
        XCTAssertEqual(fromEnv?.clientID, "54321")
        XCTAssertEqual(fromEnv?.baseURL.absoluteString, "https://env-broker.example.workers.dev")

        XCTAssertNil(
            StravaBrokerConfiguration.loadDefault(
                bundle: Bundle(for: Self.self),
                environment: [StravaBrokerConfiguration.envClientIDKey: "54321"]
            )
        )
    }

    func testStravaCallbackURLParsingAndValidation() throws {
        let validURL = URL(string: "ride://strava-callback?code=auth-42&state=nonce-9&scope=read,activity:write")!
        let parsed = try XCTUnwrap(StravaMultipartBuilder.parseCallbackURL(validURL))
        XCTAssertEqual(parsed["code"], "auth-42")
        XCTAssertEqual(parsed["state"], "nonce-9")
        XCTAssertEqual(parsed["scope"], "read,activity:write")

        let code = try StravaMultipartBuilder.validateCallbackQuery(parsed, expectedState: "nonce-9")
        XCTAssertEqual(code, "auth-42")

        // Reject unexpected scheme, host, or extra path segments
        XCTAssertNil(StravaMultipartBuilder.parseCallbackURL(URL(string: "https://strava-callback?code=a")!))
        XCTAssertNil(StravaMultipartBuilder.parseCallbackURL(URL(string: "ride://import?code=a")!))
        XCTAssertNil(StravaMultipartBuilder.parseCallbackURL(URL(string: "ride://strava-callback/unexpected?code=a")!))

        // Error, state mismatch, missing scope, and missing code validation
        XCTAssertThrowsError(
            try StravaMultipartBuilder.validateCallbackQuery(["error": "access_denied", "state": "nonce-9"], expectedState: "nonce-9")
        ) { error in
            XCTAssertEqual(error as? StravaError, .oauthDenied(reason: "access_denied"))
        }

        XCTAssertThrowsError(
            try StravaMultipartBuilder.validateCallbackQuery(["code": "c1", "state": "wrong", "scope": "activity:write"], expectedState: "nonce-9")
        ) { error in
            XCTAssertEqual(error as? StravaError, .oauthStateMismatch)
        }

        XCTAssertThrowsError(
            try StravaMultipartBuilder.validateCallbackQuery(["code": "c1", "state": "nonce-9", "scope": "read"], expectedState: "nonce-9")
        ) { error in
            guard case .oauthDenied = error as? StravaError else {
                return XCTFail("Expected oauthDenied for missing activity:write scope, got \(error)")
            }
        }

        XCTAssertThrowsError(
            try StravaMultipartBuilder.validateCallbackQuery(["state": "nonce-9", "scope": "read,activity:write"], expectedState: "nonce-9")
        ) { error in
            guard case .invalidResponse = error as? StravaError else {
                return XCTFail("Expected invalidResponse for missing code, got \(error)")
            }
        }

        let authURL = try XCTUnwrap(
            StravaMultipartBuilder.buildAuthorizeURL(
                clientID: "777",
                redirectURI: "https://broker.example.workers.dev/strava/callback",
                state: "st-1"
            )
        )
        let authComps = try XCTUnwrap(URLComponents(url: authURL, resolvingAgainstBaseURL: false))
        let authQuery = Dictionary(uniqueKeysWithValues: (authComps.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(authQuery["client_id"], "777")
        XCTAssertEqual(authQuery["redirect_uri"], "https://broker.example.workers.dev/strava/callback")
        XCTAssertEqual(authQuery["state"], "st-1")
        XCTAssertEqual(authQuery["scope"], "activity:write,read")
    }

    @MainActor
    func testStravaCredentialsModeHandlingAndLegacyBYOMigration() throws {
        // Legacy BYO JSON without `authMode` or `brokerBaseURL` must decode cleanly as `.personalApp`
        let legacyJSON = """
        {
          "clientID": "12345",
          "clientSecret": "legacy-secret",
          "accessToken": "at-legacy",
          "refreshToken": "rt-legacy",
          "expiresAt": 1800000000,
          "athleteName": "Legacy Rider",
          "athleteID": 7
        }
        """.data(using: .utf8)!
        let decodedLegacy = try JSONDecoder().decode(StravaCredentials.self, from: legacyJSON)
        XCTAssertEqual(decodedLegacy.authMode, .personalApp)
        XCTAssertNil(decodedLegacy.brokerBaseURL)
        XCTAssertTrue(decodedLegacy.hasPersonalAppConfig)
        XCTAssertTrue(decodedLegacy.hasAppConfig)
        XCTAssertTrue(decodedLegacy.isAuthorized)

        let legacyURL = tempRoot.appendingPathComponent("legacy_strava.json")
        try legacyJSON.write(to: legacyURL)
        let legacyUploader = StravaUploader(
            credentialsURL: legacyURL,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: nil
        )
        XCTAssertTrue(legacyUploader.isConnected)
        XCTAssertEqual(legacyUploader.connectedAuthMode, .personalApp)
        XCTAssertEqual(legacyUploader.clientID, "12345")
        XCTAssertEqual(legacyUploader.clientSecret, "legacy-secret")

        // Broker credentials do NOT require clientSecret and do NOT leak broker clientID into personal-app text fields
        let brokerCreds = StravaCredentials(
            authMode: .broker,
            brokerBaseURL: "https://broker.example.workers.dev",
            clientID: "99887",
            clientSecret: "",
            accessToken: "at-broker",
            refreshToken: "rt-broker",
            expiresAt: 1800000000,
            athleteName: "Broker Rider",
            athleteID: 99
        )
        XCTAssertFalse(brokerCreds.hasPersonalAppConfig)
        XCTAssertTrue(brokerCreds.hasAppConfig)
        XCTAssertTrue(brokerCreds.isAuthorized)

        let brokerURL = tempRoot.appendingPathComponent("broker_strava.json")
        try JSONEncoder().encode(brokerCreds).write(to: brokerURL)
        let brokerUploader = StravaUploader(
            credentialsURL: brokerURL,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: StravaBrokerConfiguration(
                clientID: "99887",
                baseURLString: "https://broker.example.workers.dev"
            )
        )
        XCTAssertTrue(brokerUploader.isConnected)
        XCTAssertEqual(brokerUploader.connectedAuthMode, .broker)
        XCTAssertEqual(brokerUploader.connectedAthleteName, "Broker Rider")
        XCTAssertEqual(brokerUploader.clientID, "", "Broker clientID must not populate personal API app field")
        XCTAssertEqual(brokerUploader.clientSecret, "")

        // Personal-app credentials missing clientSecret must NOT be authorized
        let brokenPersonal = StravaCredentials(
            authMode: .personalApp,
            clientID: "12345",
            clientSecret: "",
            accessToken: "at",
            refreshToken: "rt"
        )
        XCTAssertFalse(brokenPersonal.isAuthorized)

        // RideEngine.handleIncomingURL must silently ignore `ride://strava-callback` without raising importError
        let recorder = ActivityRecorder(
            activitiesDirectory: tempRoot.appendingPathComponent("CallbackIgnore", isDirectory: true),
            iCloudMirrorDirectory: nil
        )
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        engine.handleIncomingURL(URL(string: "ride://strava-callback?code=abc&state=123")!)
        XCTAssertNil(engine.importError)
    }

    @MainActor
    func testStravaBrokerOneClickAuthExchangeRefreshAndDirectUpload() async throws {
        let credsURL = tempRoot.appendingPathComponent("broker_flow_creds.json")
        let brokerConfig = try XCTUnwrap(
            StravaBrokerConfiguration(
                clientID: "99887",
                baseURLString: "https://ride-strava.example.workers.dev"
            )
        )

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockStravaURLProtocol.self]
        let mockSession = URLSession(configuration: config)

        let mockAuthController = MockStravaWebAuthSessionController { authURL, callbackScheme, completion in
            XCTAssertEqual(callbackScheme, "ride")
            let comps = URLComponents(url: authURL, resolvingAgainstBaseURL: false)
            let q = Dictionary(uniqueKeysWithValues: (comps?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
            XCTAssertEqual(q["client_id"], "99887")
            XCTAssertEqual(q["redirect_uri"], "https://ride-strava.example.workers.dev/strava/callback")
            XCTAssertEqual(q["scope"], "activity:write,read")
            let state = q["state"] ?? ""
            XCTAssertFalse(state.isEmpty)

            let callback = URL(string: "ride://strava-callback?code=broker-auth-code&state=\(state)&scope=read,activity:write")!
            completion(.success(callback))
            return true
        }

        var exchangeBody: [String: String]?
        var hitDirectStravaOAuth = false
        MockStravaURLProtocol.handler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://www.strava.com/oauth/token" {
                hitDirectStravaOAuth = true
                return (500, Data())
            }
            if urlStr == "https://ride-strava.example.workers.dev/strava/exchange" {
                exchangeBody = Self.decodeJSONStringMap(from: request)
                let json = """
                {
                  "access_token": "broker-at-1",
                  "refresh_token": "broker-rt-1",
                  "expires_at": \(Int(Date().timeIntervalSince1970 - 60)),
                  "athlete": {"id": 314, "firstname": "Grace", "lastname": "Hopper"}
                }
                """
                return (200, Data(json.utf8))
            }
            return (404, Data())
        }

        let uploader = StravaUploader(
            credentialsURL: credsURL,
            urlSession: mockSession,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: brokerConfig,
            webAuthSessionFactory: { mockAuthController }
        )
        XCTAssertTrue(uploader.isBrokerConfigured)
        uploader.startBrokerAuthorization()
        await uploader.waitForActiveAuthorizationForTesting()

        XCTAssertFalse(hitDirectStravaOAuth)
        XCTAssertEqual(exchangeBody, ["code": "broker-auth-code"])
        XCTAssertTrue(uploader.isConnected)
        XCTAssertEqual(uploader.connectedAuthMode, .broker)
        XCTAssertEqual(uploader.connectedAthleteName, "Grace Hopper")
        XCTAssertEqual(uploader.authState, .connected(athleteName: "Grace Hopper"))
        XCTAssertEqual(uploader.clientID, "")
        XCTAssertEqual(uploader.clientSecret, "")

        // Verify persisted credentials use broker mode without clientSecret and 0o600 permissions
        let persistedData = try Data(contentsOf: credsURL)
        let persisted = try JSONDecoder().decode(StravaCredentials.self, from: persistedData)
        XCTAssertEqual(persisted.authMode, .broker)
        XCTAssertEqual(persisted.brokerBaseURL, "https://ride-strava.example.workers.dev")
        XCTAssertEqual(persisted.clientID, "99887")
        XCTAssertEqual(persisted.clientSecret, "")
        let attrs = try FileManager.default.attributesOfItem(atPath: credsURL.path)
        XCTAssertEqual((attrs[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        // Expired token triggers POST /strava/refresh through the broker, while .fit upload & polling go directly to Strava
        var refreshBody: [String: String]?
        var uploadedAuthHeader: String?
        var polledAuthHeader: String?
        MockStravaURLProtocol.handler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://www.strava.com/oauth/token" {
                hitDirectStravaOAuth = true
                return (500, Data())
            }
            if urlStr == "https://ride-strava.example.workers.dev/strava/refresh" {
                refreshBody = Self.decodeJSONStringMap(from: request)
                let json = """
                {
                  "access_token": "broker-at-2",
                  "refresh_token": "broker-rt-2",
                  "expires_at": \(Int(Date().timeIntervalSince1970 + 21600))
                }
                """
                return (200, Data(json.utf8))
            }
            if urlStr == "https://www.strava.com/api/v3/uploads" {
                uploadedAuthHeader = request.value(forHTTPHeaderField: "Authorization")
                return (201, Data(#"{"id":4040,"status":"processing","activity_id":null,"error":null}"#.utf8))
            }
            if urlStr == "https://www.strava.com/api/v3/uploads/4040" {
                polledAuthHeader = request.value(forHTTPHeaderField: "Authorization")
                return (200, Data(#"{"id":4040,"status":"ready","activity_id":246810,"error":null}"#.utf8))
            }
            return (404, Data())
        }

        let activityID = try await uploader.uploadFITData(
            Data([0x0E, 0x20, 0x00, 0x00]),
            fileName: "broker_ride.fit",
            title: "Broker Ride",
            description: "Direct upload test",
            externalID: "broker-ride-1",
            pollIntervalNanoseconds: 2_000_000
        )
        XCTAssertFalse(hitDirectStravaOAuth)
        XCTAssertEqual(refreshBody, ["refresh_token": "broker-rt-1"])
        XCTAssertEqual(uploadedAuthHeader, "Bearer broker-at-2")
        XCTAssertEqual(polledAuthHeader, "Bearer broker-at-2")
        XCTAssertEqual(activityID, 246810)

        // Revoked refresh via broker transitions authState to .failed
        MockStravaURLProtocol.handler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://www.strava.com/api/v3/uploads" {
                return (401, Data(#"{"message":"Authorization Error"}"#.utf8))
            }
            if urlStr == "https://ride-strava.example.workers.dev/strava/refresh" {
                return (401, Data(#"{"error":"strava_oauth_error","message":"Authorization Error"}"#.utf8))
            }
            return (404, Data())
        }
        do {
            _ = try await uploader.uploadFITData(
                Data([0x0E, 0x20]),
                fileName: "revoked_broker.fit",
                title: "Revoked",
                description: "",
                externalID: "broker-ride-2",
                pollIntervalNanoseconds: 2_000_000
            )
            XCTFail("Expected httpError on revoked broker refresh")
        } catch {
            guard case .failed = uploader.authState else {
                return XCTFail("Expected authState == .failed after revoked broker refresh, got \(uploader.authState)")
            }
        }

        // Disconnect clears broker state cleanly
        uploader.disconnect()
        XCTAssertFalse(uploader.isConnected)
        XCTAssertNil(uploader.connectedAuthMode)
        XCTAssertEqual(uploader.authState, .disconnected)
        let cleared = try JSONDecoder().decode(StravaCredentials.self, from: Data(contentsOf: credsURL))
        XCTAssertNil(cleared.brokerBaseURL)
        XCTAssertEqual(cleared.clientID, "")
        XCTAssertNil(cleared.accessToken)
        XCTAssertNil(cleared.refreshToken)
    }

    @MainActor
    func testStravaBrokerAuthCancellationErrorsAndMissingConfig() async throws {
        let brokerConfig = try XCTUnwrap(
            StravaBrokerConfiguration(clientID: "99887", baseURLString: "https://ride-strava.example.workers.dev")
        )
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockStravaURLProtocol.self]
        let mockSession = URLSession(configuration: config)

        // 1. Missing broker configuration fails cleanly with .brokerNotConfigured
        let unconfigured = StravaUploader(
            credentialsURL: tempRoot.appendingPathComponent("unconfigured.json"),
            urlSession: mockSession,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: nil
        )
        XCTAssertFalse(unconfigured.isBrokerConfigured)
        unconfigured.startBrokerAuthorization()
        XCTAssertEqual(unconfigured.authState, .failed(message: StravaError.brokerNotConfigured.localizedDescription))

        // 2. User dismissing ASWebAuthenticationSession restores .disconnected (no error banner)
        let canceledController = MockStravaWebAuthSessionController { _, _, completion in
            let err = NSError(
                domain: ASWebAuthenticationSessionErrorDomain,
                code: ASWebAuthenticationSessionError.canceledLogin.rawValue
            )
            completion(.failure(err))
            return true
        }
        let canceledUploader = StravaUploader(
            credentialsURL: tempRoot.appendingPathComponent("canceled.json"),
            urlSession: mockSession,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: brokerConfig,
            webAuthSessionFactory: { canceledController }
        )
        canceledUploader.startBrokerAuthorization()
        await canceledUploader.waitForActiveAuthorizationForTesting()
        XCTAssertEqual(canceledUploader.authState, .disconnected)

        // 3. Explicit cancelAuthorization() cancels the active web auth session, finishes the captured task,
        //    and ignores any late callback arriving after cancellation.
        var lateCallback: (@MainActor (Result<URL, Error>) -> Void)?
        let sessionStartedExp = expectation(description: "web auth session started")
        let pendingController = MockStravaWebAuthSessionController { _, _, completion in
            lateCallback = completion
            sessionStartedExp.fulfill()
            return true
        }
        let cancelableUploader = StravaUploader(
            credentialsURL: tempRoot.appendingPathComponent("explicit_cancel.json"),
            urlSession: mockSession,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: brokerConfig,
            webAuthSessionFactory: { pendingController }
        )
        cancelableUploader.startBrokerAuthorization()
        let capturedAuthTask = try XCTUnwrap(cancelableUploader.activeAuthTaskForTesting)
        await fulfillment(of: [sessionStartedExp], timeout: 2.0)
        XCTAssertEqual(cancelableUploader.authState, .waitingForBrowser)

        let taskFinishedExp = expectation(description: "canceled auth task finished")
        let taskWatcher = Task {
            await capturedAuthTask.value
            taskFinishedExp.fulfill()
        }
        cancelableUploader.cancelAuthorization()
        await fulfillment(of: [taskFinishedExp], timeout: 2.0)
        taskWatcher.cancel()
        XCTAssertGreaterThanOrEqual(pendingController.cancelCount, 1)
        XCTAssertEqual(cancelableUploader.authState, .disconnected)

        // Late callback firing after cancellation must not crash or alter authState
        lateCallback?(.success(URL(string: "ride://strava-callback?code=late&state=stale&scope=read,activity:write")!))
        try await Task.sleep(nanoseconds: 20_000_000)
        XCTAssertEqual(cancelableUploader.authState, .disconnected)

        // 4. CSRF state mismatch rejects without calling /strava/exchange
        var exchangeCalled = false
        MockStravaURLProtocol.handler = { _ in
            exchangeCalled = true
            return (200, Data())
        }
        let badStateController = MockStravaWebAuthSessionController { _, _, completion in
            completion(.success(URL(string: "ride://strava-callback?code=c1&state=wrong-nonce&scope=read,activity:write")!))
            return true
        }
        let badStateUploader = StravaUploader(
            credentialsURL: tempRoot.appendingPathComponent("bad_state.json"),
            urlSession: mockSession,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: brokerConfig,
            webAuthSessionFactory: { badStateController }
        )
        badStateUploader.startBrokerAuthorization()
        await badStateUploader.waitForActiveAuthorizationForTesting()
        XCTAssertFalse(exchangeCalled)
        XCTAssertEqual(badStateUploader.authState, .failed(message: StravaError.oauthStateMismatch.localizedDescription))

        // 5. Missing, blank, whitespace-only, or read-only scope all reject without calling /strava/exchange
        let invalidScopeQueries = [
            "scope=read",
            "scope=",
            "scope=%20%20",
            nil
        ]
        for (idx, scopePart) in invalidScopeQueries.enumerated() {
            let scopeController = MockStravaWebAuthSessionController { authURL, _, completion in
                let comps = URLComponents(url: authURL, resolvingAgainstBaseURL: false)
                let state = comps?.queryItems?.first(where: { $0.name == "state" })?.value ?? ""
                let suffix = scopePart.map { "&\($0)" } ?? ""
                completion(.success(URL(string: "ride://strava-callback?code=c1&state=\(state)\(suffix)")!))
                return true
            }
            let scopeUploader = StravaUploader(
                credentialsURL: tempRoot.appendingPathComponent("missing_scope_\(idx).json"),
                urlSession: mockSession,
                userDefaults: makeIsolatedDefaults(),
                brokerConfiguration: brokerConfig,
                webAuthSessionFactory: { scopeController }
            )
            scopeUploader.startBrokerAuthorization()
            await scopeUploader.waitForActiveAuthorizationForTesting()
            XCTAssertFalse(exchangeCalled, "Broker exchange must not be called for invalid scope case \(idx)")
            guard case .failed(let scopeMsg) = scopeUploader.authState else {
                return XCTFail("Expected .failed for invalid scope case \(idx), got \(scopeUploader.authState)")
            }
            XCTAssertTrue(scopeMsg.contains("Upload your activities"))
        }

        // 6. Session start() returning false reports failure cleanly
        let failedStartController = MockStravaWebAuthSessionController { _, _, _ in false }
        let failedStartUploader = StravaUploader(
            credentialsURL: tempRoot.appendingPathComponent("failed_start.json"),
            urlSession: mockSession,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: brokerConfig,
            webAuthSessionFactory: { failedStartController }
        )
        failedStartUploader.startBrokerAuthorization()
        await failedStartUploader.waitForActiveAuthorizationForTesting()
        guard case .failed = failedStartUploader.authState else {
            return XCTFail("Expected .failed when ASWebAuthenticationSession.start() returns false")
        }
    }

    @MainActor
    func testStravaBrokerSavedURLFallbackWhenBuildConfigMissing() async throws {
        let credsURL = tempRoot.appendingPathComponent("saved_broker_fallback.json")
        let expiredBrokerCreds = StravaCredentials(
            authMode: .broker,
            brokerBaseURL: "https://saved-broker.example.workers.dev",
            clientID: "99887",
            clientSecret: "",
            accessToken: "expired-at",
            refreshToken: "saved-rt-1",
            expiresAt: Date().timeIntervalSince1970 - 120,
            athleteName: "Saved Broker Rider",
            athleteID: 88
        )
        try JSONEncoder().encode(expiredBrokerCreds).write(to: credsURL)

        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockStravaURLProtocol.self]
        let mockSession = URLSession(configuration: config)

        var hitSavedBrokerRefresh = false
        var hitDirectStravaOAuth = false
        var uploadAuthHeader: String?
        MockStravaURLProtocol.handler = { request in
            let urlStr = request.url?.absoluteString ?? ""
            if urlStr == "https://www.strava.com/oauth/token" {
                hitDirectStravaOAuth = true
                return (500, Data())
            }
            if urlStr == "https://saved-broker.example.workers.dev/strava/refresh" {
                hitSavedBrokerRefresh = true
                let body = Self.decodeJSONStringMap(from: request)
                XCTAssertEqual(body, ["refresh_token": "saved-rt-1"])
                let json = """
                {"access_token":"refreshed-via-saved-broker","refresh_token":"saved-rt-2","expires_at":\(Int(Date().timeIntervalSince1970 + 21600))}
                """
                return (200, Data(json.utf8))
            }
            if urlStr == "https://www.strava.com/api/v3/uploads" {
                uploadAuthHeader = request.value(forHTTPHeaderField: "Authorization")
                return (201, Data(#"{"id":5151,"status":"ready","activity_id":777111,"error":null}"#.utf8))
            }
            return (404, Data())
        }

        let uploader = StravaUploader(
            credentialsURL: credsURL,
            urlSession: mockSession,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: nil
        )
        XCTAssertTrue(uploader.isConnected)
        XCTAssertEqual(uploader.connectedAuthMode, .broker)

        let activityID = try await uploader.uploadFITData(
            Data([0x0E, 0x20, 0x00, 0x00]),
            fileName: "fallback.fit",
            title: "Fallback Ride",
            description: "",
            externalID: "fallback-1",
            pollIntervalNanoseconds: 2_000_000
        )
        XCTAssertTrue(hitSavedBrokerRefresh)
        XCTAssertFalse(hitDirectStravaOAuth)
        XCTAssertEqual(uploadAuthHeader, "Bearer refreshed-via-saved-broker")
        XCTAssertEqual(activityID, 777111)
    }

    @MainActor
    func testInFlightUploadDoesNotRetryAgainstNewlyAuthorizedAccountOnDelayed401() async throws {
        let credsURL = tempRoot.appendingPathComponent("account_switch_race.json")
        let accountACreds = StravaCredentials(
            authMode: .personalApp,
            clientID: "11111",
            clientSecret: "secret-a",
            accessToken: "token-account-a",
            refreshToken: "refresh-account-a",
            expiresAt: Date().timeIntervalSince1970 + 3600,
            athleteName: "Account A",
            athleteID: 101
        )
        try JSONEncoder().encode(accountACreds).write(to: credsURL)

        let brokerConfig = try XCTUnwrap(
            StravaBrokerConfiguration(clientID: "99887", baseURLString: "https://ride-strava.example.workers.dev")
        )
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [MockStravaURLProtocol.self]
        let mockSession = URLSession(configuration: config)

        let accountAUploadStartedExp = expectation(description: "Account A upload started")
        var heldAccountARespond: (@Sendable (Int, Data) -> Void)?
        var uploadAuthHeaders: [String] = []
        var brokerRefreshCalled = false

        MockStravaURLProtocol.asyncHandler = { request, respond in
            let urlStr = request.url?.absoluteString ?? ""
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            Task { @MainActor in
                if urlStr == "https://www.strava.com/api/v3/uploads" {
                    uploadAuthHeaders.append(auth)
                    if auth == "Bearer token-account-a" {
                        heldAccountARespond = respond
                        accountAUploadStartedExp.fulfill()
                        return
                    }
                    respond(201, Data(#"{"id":909,"status":"ready","activity_id":999999,"error":null}"#.utf8))
                    return
                }
                if urlStr == "https://ride-strava.example.workers.dev/strava/exchange" {
                    let json = """
                    {
                      "access_token": "token-account-b",
                      "refresh_token": "refresh-account-b",
                      "expires_at": \(Int(Date().timeIntervalSince1970 + 21600)),
                      "athlete": {"id": 202, "firstname": "Account", "lastname": "B"}
                    }
                    """
                    respond(200, Data(json.utf8))
                    return
                }
                if urlStr == "https://ride-strava.example.workers.dev/strava/refresh" {
                    brokerRefreshCalled = true
                    let json = """
                    {"access_token":"token-account-b-refreshed","refresh_token":"refresh-account-b-2","expires_at":\(Int(Date().timeIntervalSince1970 + 21600))}
                    """
                    respond(200, Data(json.utf8))
                    return
                }
                respond(404, Data())
            }
        }

        let accountBAuthController = MockStravaWebAuthSessionController { authURL, _, completion in
            let comps = URLComponents(url: authURL, resolvingAgainstBaseURL: false)
            let state = comps?.queryItems?.first(where: { $0.name == "state" })?.value ?? ""
            completion(.success(URL(string: "ride://strava-callback?code=code-b&state=\(state)&scope=read,activity:write")!))
            return true
        }

        let uploader = StravaUploader(
            credentialsURL: credsURL,
            urlSession: mockSession,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: brokerConfig,
            webAuthSessionFactory: { accountBAuthController }
        )

        let accountAUploadTask = Task { @MainActor in
            try await uploader.uploadFITData(
                Data([0x0E, 0x20, 0x00, 0x00]),
                fileName: "account_a.fit",
                title: "Account A Ride",
                description: "",
                externalID: "race-1",
                pollIntervalNanoseconds: 2_000_000
            )
        }

        // Wait until Account A's upload request is actively in-flight on URLSession
        await fulfillment(of: [accountAUploadStartedExp], timeout: 2.0)
        XCTAssertNotNil(heldAccountARespond)

        // Disconnect Account A and authorize Account B while Account A's HTTP 401 is still held
        uploader.disconnect()
        uploader.startBrokerAuthorization()
        await uploader.waitForActiveAuthorizationForTesting()
        XCTAssertEqual(uploader.connectedAthleteName, "Account B")
        XCTAssertEqual(uploader.connectedAuthMode, .broker)

        // Now deliver Account A's delayed HTTP 401 response
        heldAccountARespond?(401, Data(#"{"message":"Authorization Error"}"#.utf8))
        heldAccountARespond = nil

        do {
            _ = try await accountAUploadTask.value
            XCTFail("Account A's in-flight upload must abort instead of retrying under Account B")
        } catch let err as StravaError {
            XCTAssertEqual(err, .notConnected)
        }

        XCTAssertEqual(uploadAuthHeaders, ["Bearer token-account-a"], "Account A's FIT file must never be retried with Account B's token")
        XCTAssertFalse(brokerRefreshCalled, "Account A's delayed 401 must not trigger a refresh on Account B")
        XCTAssertEqual(uploader.authState, .connected(athleteName: "Account B"))
        XCTAssertEqual(uploader.uploadState, .idle, "Stale upload abort must not overwrite Account B's clean upload state")

        // Also verify direct account replacement (without calling disconnect() first) resets uploadState
        // so the replacement account is never stuck in .uploading.
        let directCredsURL = tempRoot.appendingPathComponent("direct_replace_race.json")
        try JSONEncoder().encode(accountACreds).write(to: directCredsURL)
        let directStartedExp = expectation(description: "direct replace Account A upload started")
        var directHeldRespond: (@Sendable (Int, Data) -> Void)?
        var directUploadHeaders: [String] = []

        MockStravaURLProtocol.asyncHandler = { request, respond in
            let urlStr = request.url?.absoluteString ?? ""
            let auth = request.value(forHTTPHeaderField: "Authorization") ?? ""
            Task { @MainActor in
                if urlStr == "https://www.strava.com/api/v3/uploads" {
                    directUploadHeaders.append(auth)
                    if auth == "Bearer token-account-a" {
                        directHeldRespond = respond
                        directStartedExp.fulfill()
                        return
                    }
                    respond(201, Data(#"{"id":910,"status":"ready","activity_id":888777,"error":null}"#.utf8))
                    return
                }
                if urlStr == "https://ride-strava.example.workers.dev/strava/exchange" {
                    let json = """
                    {
                      "access_token": "token-account-c",
                      "refresh_token": "refresh-account-c",
                      "expires_at": \(Int(Date().timeIntervalSince1970 + 21600)),
                      "athlete": {"id": 303, "firstname": "Account", "lastname": "C"}
                    }
                    """
                    respond(200, Data(json.utf8))
                    return
                }
                respond(404, Data())
            }
        }

        let directUploader = StravaUploader(
            credentialsURL: directCredsURL,
            urlSession: mockSession,
            userDefaults: makeIsolatedDefaults(),
            brokerConfiguration: brokerConfig,
            webAuthSessionFactory: { accountBAuthController }
        )

        let staleTask = Task { @MainActor in
            try await directUploader.uploadFITData(
                Data([0x0E, 0x20, 0x00, 0x00]),
                fileName: "stale.fit",
                title: "Stale Ride",
                description: "",
                externalID: "race-direct-1",
                pollIntervalNanoseconds: 2_000_000
            )
        }
        await fulfillment(of: [directStartedExp], timeout: 2.0)

        // Replace Account A directly with Account C without calling disconnect()
        directUploader.startBrokerAuthorization()
        await directUploader.waitForActiveAuthorizationForTesting()
        XCTAssertEqual(directUploader.connectedAthleteName, "Account C")
        XCTAssertEqual(directUploader.uploadState, .idle)

        directHeldRespond?(401, Data(#"{"message":"Authorization Error"}"#.utf8))
        directHeldRespond = nil
        do {
            _ = try await staleTask.value
            XCTFail("Stale upload must abort after direct account replacement")
        } catch let err as StravaError {
            XCTAssertEqual(err, .notConnected)
        }

        // Subsequent upload on Account C must succeed (not fail with uploadAlreadyInProgress)
        let newActivityID = try await directUploader.uploadFITData(
            Data([0x0E, 0x20, 0x00, 0x00]),
            fileName: "account_c.fit",
            title: "Account C Ride",
            description: "",
            externalID: "race-direct-2",
            pollIntervalNanoseconds: 2_000_000
        )
        XCTAssertEqual(newActivityID, 888777)
        XCTAssertEqual(directUploadHeaders, ["Bearer token-account-a", "Bearer token-account-c"])
    }

    func testOfficialStravaConnectButtonAssetLoadsWithExpectedRetinaDimensions() throws {
        let image = try XCTUnwrap(
            StravaSetupView.loadConnectWithStravaButtonImage(),
            "Official Connect with Strava button asset must load from bundled resources"
        )
        let cgImage = try XCTUnwrap(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual(cgImage.width, 474)
        XCTAssertEqual(cgImage.height, 96)
    }

    private static func decodeJSONStringMap(from request: URLRequest) -> [String: String]? {
        let data: Data
        if let body = request.httpBody {
            data = body
        } else if let stream = request.httpBodyStream {
            stream.open()
            defer { stream.close() }
            var collected = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                collected.append(buffer, count: count)
            }
            data = collected
        } else {
            return nil
        }
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: String]
    }

    // MARK: - BLE Sensor Status, Unified Settings Tabs & Live Power Trace Overlay Tests

    @MainActor
    func testBluetoothSensorStatusRowStatesAndDisconnectCallbacks() {
        let trainerID = UUID()
        let hrID = UUID()
        let otherID = UUID()

        var status = BluetoothSensorStatus.empty
        XCTAssertEqual(status.rowState(for: trainerID), .disconnected)

        status.connectingTrainerID = trainerID
        status.connectingHeartRateID = hrID
        XCTAssertEqual(status.rowState(for: trainerID), .connecting)
        XCTAssertEqual(status.rowState(for: hrID), .connecting)
        XCTAssertEqual(status.rowState(for: otherID), .disconnected)

        status.connectingTrainerID = nil
        status.connectedTrainerID = trainerID
        status.connectingHeartRateID = nil
        status.connectedHeartRateID = hrID
        XCTAssertEqual(status.rowState(for: trainerID), .connected)
        XCTAssertEqual(status.rowState(for: hrID), .connected)

        let trainer = BluetoothFTMSTrainer(persistRememberedDevices: false)
        var statusUpdates: [BluetoothSensorStatus] = []
        trainer.onSensorStatusChange = { statusUpdates.append($0) }

        trainer.simulateTrainerDisconnectForTesting(trainerName: "KICKR", shouldAutoReconnect: true)
        XCTAssertEqual(statusUpdates.last?.connectingTrainerName, "KICKR")
        XCTAssertNil(statusUpdates.last?.connectedTrainerID)

        trainer.disconnectTrainer()
        XCTAssertNil(statusUpdates.last?.connectingTrainerID)
        XCTAssertNil(statusUpdates.last?.connectedTrainerID)
        XCTAssertEqual(trainer.connectionState, .disconnected)

        trainer.disconnectHeartRate()
        XCTAssertNil(statusUpdates.last?.connectedHeartRateID)
        XCTAssertNil(statusUpdates.last?.connectingHeartRateID)

        // Verify unified 4-tab Settings layout
        XCTAssertEqual(SetupTab.allCases, [.workouts, .trainer, .world, .strava])
    }

    @MainActor
    func testManualDisconnectSuppressesRememberedAutoReconnectOnRescan() {
        let suiteName = "ride.test.ble.disconnect.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let savedTrainerID = UUID()
        let savedHRID = UUID()
        defaults.set(savedTrainerID.uuidString, forKey: "ride.ble.lastTrainerID")
        defaults.set("KICKR CORE", forKey: "ride.ble.lastTrainerName")
        defaults.set(savedHRID.uuidString, forKey: "ride.ble.lastHRID")
        defaults.set("Polar H10", forKey: "ride.ble.lastHRName")

        let ble = BluetoothFTMSTrainer(userDefaults: defaults, persistRememberedDevices: true)
        XCTAssertEqual(ble.rememberedTrainerID, savedTrainerID)
        XCTAssertEqual(ble.rememberedHRID, savedHRID)

        // Initial scan allows auto-reconnecting remembered devices.
        ble.startScanning(autoReconnectRemembered: true)
        XCTAssertTrue(ble.canAutoReconnectRememberedTrainer())
        XCTAssertTrue(ble.canAutoReconnectRememberedTrainer(discoveredID: savedTrainerID))
        XCTAssertFalse(ble.canAutoReconnectRememberedTrainer(discoveredID: UUID()))
        XCTAssertTrue(ble.canAutoReconnectRememberedHeartRate(discoveredID: savedHRID))

        // Manual trainer disconnect must stick across subsequent "Scan BLE" presses,
        // without suppressing the HR strap.
        ble.disconnectTrainer()
        ble.startScanning(autoReconnectRemembered: true)
        XCTAssertNil(ble.connectingTrainerID)
        XCTAssertFalse(ble.canAutoReconnectRememberedTrainer())
        XCTAssertFalse(ble.canAutoReconnectRememberedTrainer(discoveredID: savedTrainerID))
        XCTAssertTrue(ble.canAutoReconnectRememberedHeartRate())
        XCTAssertTrue(ble.canAutoReconnectRememberedHeartRate(discoveredID: savedHRID))

        // Manual HR disconnect must likewise stick across rescans.
        ble.disconnectHeartRate()
        ble.startScanning(autoReconnectRemembered: true)
        XCTAssertNil(ble.connectingHeartRateID)
        XCTAssertFalse(ble.canAutoReconnectRememberedHeartRate())
        XCTAssertFalse(ble.canAutoReconnectRememberedHeartRate(discoveredID: savedHRID))

        // Stopping BLE mode and re-entering it starts a fresh session so saved devices reconnect again.
        ble.stop()
        ble.startScanning(autoReconnectRemembered: true)
        XCTAssertTrue(ble.canAutoReconnectRememberedTrainer(discoveredID: savedTrainerID))
        XCTAssertTrue(ble.canAutoReconnectRememberedHeartRate(discoveredID: savedHRID))
    }

    @MainActor
    func testLivePowerTraceTracksTimelineAndRestoresAcrossRecovery() throws {
        let dir = tempRoot.appendingPathComponent("PowerTrace", isDirectory: true)
        let recorder = ActivityRecorder(activitiesDirectory: dir, iCloudMirrorDirectory: nil)
        let ble = BluetoothFTMSTrainer(persistRememberedDevices: false)
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            bluetoothTrainer: ble,
            startPlaying: false,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        engine.trainerMode = .bluetooth

        let t0 = Date(timeIntervalSince1970: 1_765_700_000)
        for sec in 0..<8 {
            let ts = t0.addingTimeInterval(Double(sec))
            engine.injectTelemetryForTesting(TrainerTelemetry(watts: 180 + Double(sec) * 5, cadenceRPM: 90, heartRateBPM: 140, timestamp: ts))
            engine.advanceClock(dt: 1.0, now: ts)
        }

        XCTAssertGreaterThanOrEqual(recorder.livePowerTrace.count, 7)
        XCTAssertEqual(recorder.livePowerTrace.last?.watts ?? 0, 215, accuracy: 0.1)
        for i in 1..<recorder.livePowerTrace.count {
            XCTAssertGreaterThanOrEqual(recorder.livePowerTrace[i].workoutTime, recorder.livePowerTrace[i - 1].workoutTime)
        }

        // Checkpoint & reload into a fresh recorder -> livePowerTrace must restore cleanly
        engine.flushRecoveryCheckpoint(now: t0.addingTimeInterval(8), sync: true)
        let reloaded = ActivityRecorder(activitiesDirectory: dir, iCloudMirrorDirectory: nil)
        let cp = try XCTUnwrap(reloaded.pendingRecoveryCheckpoint)
        reloaded.restoreFromCheckpoint(cp)
        XCTAssertEqual(reloaded.livePowerTrace, recorder.livePowerTrace)

        // Legacy checkpoint JSON without a `powerTrace` key must still decode and rebuild livePowerTrace from `samples`.
        let cpEncoder = JSONEncoder()
        cpEncoder.dateEncodingStrategy = .iso8601
        let cpData = try cpEncoder.encode(cp)
        var cpJSON = try XCTUnwrap(JSONSerialization.jsonObject(with: cpData) as? [String: Any])
        cpJSON.removeValue(forKey: "powerTrace")
        let legacyCPData = try JSONSerialization.data(withJSONObject: cpJSON)
        let cpDecoder = JSONDecoder()
        cpDecoder.dateDecodingStrategy = .iso8601
        let legacyCP = try cpDecoder.decode(ActivityRecoveryCheckpoint.self, from: legacyCPData)
        XCTAssertNil(legacyCP.powerTrace)

        let legacyRecorder = ActivityRecorder(activitiesDirectory: tempRoot.appendingPathComponent("LegacyCP", isDirectory: true), iCloudMirrorDirectory: nil)
        legacyRecorder.restoreFromCheckpoint(legacyCP)
        XCTAssertEqual(legacyRecorder.livePowerTrace.count, legacyCP.samples.count)
        XCTAssertEqual(legacyRecorder.livePowerTrace.last?.watts ?? 0, 215, accuracy: 0.1)

        // Legacy activities_index.json entries containing removed `photoFileName` and `hasVirtualGPS` keys must decode cleanly.
        let legacyRecordJSON = """
        [
          {
            "id": "\(UUID().uuidString)",
            "title": "Gulf Ride",
            "workoutName": "Endurance",
            "startedAt": "2026-12-10T12:00:00Z",
            "endedAt": "2026-12-10T13:00:00Z",
            "timerSeconds": 3600,
            "distanceMeters": 30000,
            "ascentMeters": 420,
            "avgWatts": 210,
            "normalizedPower": 215,
            "tss": 62,
            "avgHeartRateBPM": 145,
            "isSimulated": false,
            "fitFileName": "gulf.fit",
            "photoFileName": "gulf.jpg",
            "hasVirtualGPS": true
          }
        ]
        """.data(using: .utf8)!
        let decodedRecords = try cpDecoder.decode([SavedActivityRecord].self, from: legacyRecordJSON)
        XCTAssertEqual(decodedRecords.count, 1)
        XCTAssertEqual(decodedRecords[0].title, "Gulf Ride")
        XCTAssertEqual(decodedRecords[0].fitFileName, "gulf.fit")

        reloaded.discardCurrentRecording()
        XCTAssertTrue(reloaded.livePowerTrace.isEmpty)
    }

    func testActualPowerTraceSegmentsRemainContinuousOnLongRidesAndBreakOnSeek() {
        // 8-hour workout (28,800 1 Hz points) + 2 hours of extended past-finish riding (stride > 16)
        var longTrace: [PowerTracePoint] = []
        longTrace.reserveCapacity(36_000)
        for sec in 0..<36_000 {
            longTrace.append(PowerTracePoint(workoutTime: Double(sec), watts: 200))
        }
        let segments = WorkoutProfileView.buildActualPowerSegments(
            trace: longTrace,
            totalDuration: 28_800,
            ftp: 250,
            maxPowerFraction: 1.5,
            padX: 8,
            drawWidth: 900,
            yBottom: 60,
            drawHeight: 50
        )
        // Must remain a single continuous segment (not shattered into isolated 1-point dots when stride > 15)
        XCTAssertEqual(segments.count, 1)
        XCTAssertGreaterThan(segments[0].count, 500)
        // Last plotted point must reach the end of the workout (x ≈ padX + drawWidth = 908)
        XCTAssertEqual(segments[0].last?.x ?? 0, 908, accuracy: 1.0)

        // Backwards seek must split into two clean segments rather than drawing a horizontal line backwards.
        let seekTrace: [PowerTracePoint] = [
            PowerTracePoint(workoutTime: 10, watts: 180),
            PowerTracePoint(workoutTime: 11, watts: 185),
            PowerTracePoint(workoutTime: 12, watts: 190),
            PowerTracePoint(workoutTime: 5, watts: 160),
            PowerTracePoint(workoutTime: 6, watts: 165)
        ]
        let seekSegments = WorkoutProfileView.buildActualPowerSegments(
            trace: seekTrace,
            totalDuration: 600,
            ftp: 250,
            maxPowerFraction: 1.5,
            padX: 8,
            drawWidth: 600,
            yBottom: 60,
            drawHeight: 50
        )
        XCTAssertEqual(seekSegments.count, 2)
        XCTAssertEqual(seekSegments[0].count, 3)
        XCTAssertEqual(seekSegments[1].count, 2)
    }

    @MainActor
    func testDisplaySleepWakeLockTracksActiveRidingPauseAndFreeze() {
        let recorder = ActivityRecorder(
            activitiesDirectory: tempRoot.appendingPathComponent("WakeLock", isDirectory: true),
            iCloudMirrorDirectory: nil
        )
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            startPlaying: false,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        XCTAssertFalse(engine.isPreventingDisplaySleep, "Paused waiting-to-start ride must not hold display wake lock")

        engine.togglePlayPause()
        XCTAssertTrue(engine.isPreventingDisplaySleep, "Active ride must hold display sleep wake lock")

        engine.pause()
        XCTAssertFalse(engine.isPreventingDisplaySleep, "Paused ride must release display sleep wake lock")

        engine.togglePlayPause()
        XCTAssertTrue(engine.isPreventingDisplaySleep)

        engine.freeze()
        XCTAssertFalse(engine.isPreventingDisplaySleep, "Frozen desk simulator must release display sleep wake lock")

        engine.unfreeze()
        XCTAssertTrue(engine.isPreventingDisplaySleep, "Unfreezing an active ride must re-acquire display sleep wake lock")
    }

    // MARK: - BLE Control Recovery, Stale Telemetry Watchdog, Crash Recovery & 2D Safe Mode

    @MainActor
    func testFTMSControlPointPayloadEncodingResponseHandlingAndDisconnectZeroing() {
        // Verify FTMS 0x05 (Target Power) and 0x11 (Simulation Grade) little-endian encodings
        XCTAssertEqual(
            [UInt8](DesiredFTMSCommand.targetPower(250).encodedPayload),
            [0x05, 0xFA, 0x00]
        )
        XCTAssertEqual(
            [UInt8](DesiredFTMSCommand.simulationGrade(350).encodedPayload),
            [0x11, 0x00, 0x00, 0x5E, 0x01, 40, 51]
        )
        // Negative grade (-2.50% = -250 = 0xFF06)
        XCTAssertEqual(
            [UInt8](DesiredFTMSCommand.simulationGrade(-250).encodedPayload),
            [0x11, 0x00, 0x00, 0x06, 0xFF, 40, 51]
        )

        // Verify FTMS control-point response state machine
        XCTAssertEqual(
            BluetoothFTMSTrainer.evaluateControlPointResponse([0x80, 0x00, 0x01]),
            .controlGrantedSendStart
        )
        XCTAssertEqual(
            BluetoothFTMSTrainer.evaluateControlPointResponse([0x80, 0x07, 0x01]),
            .startConfirmedReplayDesired
        )
        XCTAssertEqual(
            BluetoothFTMSTrainer.evaluateControlPointResponse([0x80, 0x05, 0x05]),
            .controlLostReRequest
        )
        XCTAssertEqual(
            BluetoothFTMSTrainer.evaluateControlPointResponse([0x80, 0x11, 0x05]),
            .controlLostReRequest
        )

        let trainer = BluetoothFTMSTrainer(persistRememberedDevices: false)
        trainer.setSimulationGrade(gradePercent: 4.25)
        XCTAssertEqual(trainer.desiredCommand, .simulationGrade(425))

        let t0 = Date(timeIntervalSince1970: 1_765_450_000)
        XCTAssertEqual(
            trainer.applyControlPointResponseForTesting([0x80, 0x00, 0x01], now: t0, simulateRecentControlRequestAt: t0),
            .controlGrantedSendStart
        )
        XCTAssertTrue(trainer.hasControl)
        XCTAssertFalse(trainer.isControlRetryTimerActive)

        // Control Not Permitted (0x05) arriving < 1.5s after Request Control is debounced,
        // and MUST still arm the retry timer so FTMS control is never stranded for the rest of the ride.
        XCTAssertEqual(
            trainer.applyControlPointResponseForTesting([0x80, 0x11, 0x05], now: t0.addingTimeInterval(0.3)),
            .controlLostReRequest
        )
        XCTAssertFalse(trainer.hasControl, "Control Not Permitted (0x05) must revoke hasControl and trigger re-request")
        XCTAssertTrue(trainer.isControlRetryTimerActive, "Debounced 0x05 must arm the control retry timer")

        var lastTelemetry: TrainerTelemetry?
        trainer.onTelemetry = { lastTelemetry = $0 }
        trainer.simulateTrainerDisconnectForTesting(trainerName: "KICKR CORE", shouldAutoReconnect: true)

        XCTAssertEqual(trainer.connectionState, .reconnecting("KICKR CORE"))
        XCTAssertFalse(trainer.hasControl)
        XCTAssertFalse(trainer.isControlRetryTimerActive, "Disconnect must cancel any pending control retry timer")
        XCTAssertEqual(lastTelemetry?.watts, 0)
        XCTAssertEqual(lastTelemetry?.cadenceRPM, 0)
        XCTAssertEqual(lastTelemetry?.isSyntheticReset, true)
    }

    @MainActor
    func testStaleBluetoothTelemetryWatchdogIgnoresHROnlyPacketsAndAutoPauses() {
        let recorder = ActivityRecorder(activitiesDirectory: tempRoot, iCloudMirrorDirectory: nil)
        let ble = BluetoothFTMSTrainer(persistRememberedDevices: false)
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            bluetoothTrainer: ble,
            startPlaying: false,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        engine.trainerMode = .bluetooth

        let t0 = Date(timeIntervalSince1970: 1_765_500_000)
        // Pedal to start on real trainer telemetry
        engine.injectTelemetryForTesting(TrainerTelemetry(
            watts: 225,
            cadenceRPM: 90,
            heartRateBPM: 142,
            timestamp: t0,
            isSyntheticReset: false,
            isTrainerPowerUpdate: true
        ))
        engine.advanceClock(dt: 0.5, now: t0.addingTimeInterval(0.5))
        XCTAssertTrue(engine.isPlaying)
        XCTAssertFalse(engine.isAutoPaused)
        XCTAssertFalse(engine.isBluetoothTelemetryStale)
        XCTAssertTrue(engine.isPreventingDisplaySleep)

        // Advance past stale threshold (4.5s) while an HR strap keeps sending packets.
        // HR updates must NOT mask a dead trainer power/cadence stream!
        let tStale = t0.addingTimeInterval(RideEngine.bluetoothTelemetryStaleSeconds + 0.5)
        engine.injectTelemetryForTesting(TrainerTelemetry(
            watts: 225,
            cadenceRPM: 90,
            heartRateBPM: 149,
            timestamp: tStale,
            isSyntheticReset: false,
            isTrainerPowerUpdate: false
        ))
        engine.advanceClock(dt: 0.25, now: tStale)
        XCTAssertTrue(engine.isBluetoothTelemetryStale, "Stale trainer stream must be flagged even while HR strap ticks")
        XCTAssertEqual(engine.currentWatts, 0, "Stale trainer must zero live watts")
        XCTAssertEqual(engine.cadenceRPM, 0, "Stale trainer must zero live cadence")
        XCTAssertEqual(engine.heartRateBPM, 149, "HR-only packets should still update live heart rate")

        // Advance past autoPauseDelaySeconds -> must auto-pause and release display wake lock
        for step in 1...12 {
            engine.advanceClock(dt: 0.25, now: tStale.addingTimeInterval(Double(step) * 0.25))
        }
        XCTAssertTrue(engine.isAutoPaused, "Zeroed stale telemetry must engage auto-pause")
        XCTAssertFalse(engine.isPreventingDisplaySleep, "Auto-paused ride must release wake lock")

        // When trainer signal returns, staleness clears and ride resumes cleanly
        let tResume = tStale.addingTimeInterval(4.0)
        engine.injectTelemetryForTesting(TrainerTelemetry(
            watts: 215,
            cadenceRPM: 88,
            heartRateBPM: 146,
            timestamp: tResume,
            isSyntheticReset: false,
            isTrainerPowerUpdate: true
        ))
        engine.advanceClock(dt: 0.25, now: tResume.addingTimeInterval(0.25))
        XCTAssertFalse(engine.isBluetoothTelemetryStale)
        XCTAssertFalse(engine.isAutoPaused)
        XCTAssertTrue(engine.isPreventingDisplaySleep)
    }

    @MainActor
    func testCrashRecoveryCheckpointPersistResumeAndContinuousFITSave() throws {
        let customWorkout = Workout(
            name: "Crash Recovery Climb",
            subtitle: "Test interval workout",
            category: "Custom",
            intervals: [
                WorkoutInterval(name: "Warmup", duration: 60, startPowerFraction: 0.65),
                WorkoutInterval(name: "Climb", duration: 120, startPowerFraction: 0.95)
            ]
        )

        // Session 1: record 12 seconds of a real BLE ride in Soft-ERG mode, then simulate crash after checkpoint
        let recorder1 = ActivityRecorder(activitiesDirectory: tempRoot, iCloudMirrorDirectory: nil)
        let ble1 = BluetoothFTMSTrainer(persistRememberedDevices: false)
        let engine1 = RideEngine(
            workout: customWorkout,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder1,
            bluetoothTrainer: ble1,
            startPlaying: false,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        engine1.trainerMode = .bluetooth
        engine1.ftp = 285
        engine1.intensityBias = 1.05
        engine1.ergControlMode = .softERG

        let t0 = Date(timeIntervalSince1970: 1_765_600_000)
        for sec in 0..<12 {
            let ts = t0.addingTimeInterval(Double(sec))
            engine1.injectTelemetryForTesting(TrainerTelemetry(watts: 230, cadenceRPM: 90, heartRateBPM: 145, timestamp: ts))
            engine1.advanceClock(dt: 1.0, now: ts)
        }
        let preCrashSamples = recorder1.recordedSampleCount
        let preCrashElapsed = engine1.elapsed
        let preCrashDist = engine1.rideDistanceMeters
        XCTAssertGreaterThanOrEqual(preCrashSamples, 10)

        engine1.flushRecoveryCheckpoint(now: t0.addingTimeInterval(12), sync: true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: recorder1.recoveryCheckpointURL.path))

        // Session 2: fresh launch after simulated crash — RideEngine.init must NOT wipe the pending recovery file!
        let recorder2 = ActivityRecorder(activitiesDirectory: tempRoot, iCloudMirrorDirectory: nil)
        let ble2 = BluetoothFTMSTrainer(persistRememberedDevices: false)
        let engine2 = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder2,
            bluetoothTrainer: ble2,
            startPlaying: false,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )

        XCTAssertNotNil(recorder2.pendingRecoveryCheckpoint, "Recovery checkpoint must survive app relaunch")
        XCTAssertEqual(recorder2.pendingRecoveryCheckpoint?.workout.name, "Crash Recovery Climb")
        XCTAssertTrue(FileManager.default.fileExists(atPath: recorder2.recoveryCheckpointURL.path))

        // Resume recovered ride & continue pedaling into ONE continuous FIT activity
        XCTAssertTrue(engine2.resumeRecoveredRide())
        XCTAssertNil(recorder2.pendingRecoveryCheckpoint)
        XCTAssertEqual(engine2.currentWorkout.name, "Crash Recovery Climb")
        XCTAssertEqual(engine2.ftp, 285, accuracy: 0.01)
        XCTAssertEqual(engine2.intensityBias, 1.05, accuracy: 0.001)
        XCTAssertEqual(engine2.ergControlMode, .softERG)
        XCTAssertEqual(engine2.elapsed, preCrashElapsed, accuracy: 0.01)
        XCTAssertEqual(engine2.rideDistanceMeters, preCrashDist, accuracy: 0.01)
        XCTAssertTrue(engine2.isWaitingToStart, "Resumed ride should wait for pedaling before advancing")
        XCTAssertEqual(recorder2.recordedSampleCount, preCrashSamples)

        // Pedal 6 more seconds after a 30s crash gap
        let tResume = t0.addingTimeInterval(42)
        for sec in 0..<6 {
            let ts = tResume.addingTimeInterval(Double(sec))
            engine2.injectTelemetryForTesting(TrainerTelemetry(watts: 250, cadenceRPM: 92, heartRateBPM: 152, timestamp: ts))
            engine2.advanceClock(dt: 1.0, now: ts)
        }
        XCTAssertGreaterThan(recorder2.recordedSampleCount, preCrashSamples + 4)

        let snapshot = try XCTUnwrap(recorder2.makeSnapshot(workoutName: engine2.currentWorkout.name, ftp: engine2.ftp, now: tResume.addingTimeInterval(6)))
        // Verify crash gap produced a clean stop -> start pair in timerEvents
        let stopEvents = snapshot.timerEvents.filter { $0.kind == .stop }
        let startEvents = snapshot.timerEvents.filter { $0.kind == .start }
        XCTAssertGreaterThanOrEqual(stopEvents.count, 2, "Recovered session should record crash pause + final stop")
        XCTAssertGreaterThanOrEqual(startEvents.count, 2, "Recovered session should record initial start + resume start")

        _ = try recorder2.saveActivity(snapshot, title: engine2.currentWorkout.name)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: recorder2.recoveryCheckpointURL.path),
            "Saving the recovered ride must remove in_progress_recovery.json"
        )

        // Also test: if a prior crash checkpoint is unacknowledged and a brand-new ride checkpoints,
        // the prior crash checkpoint is auto-saved as a .fit file rather than overwritten.
        let recorder3 = ActivityRecorder(activitiesDirectory: tempRoot, iCloudMirrorDirectory: nil)
        let oldCP = ActivityRecoveryCheckpoint(
            version: 1,
            savedAt: t0.addingTimeInterval(30),
            recordingID: UUID(),
            workout: customWorkout,
            ftp: 260,
            intensityBias: 1.0,
            ergControlModeRaw: ErgControlMode.strictERG.rawValue,
            workoutElapsedSeconds: 20,
            rideDistanceMeters: 200,
            elevationGainedMeters: 5,
            isSimulated: false,
            startTime: t0,
            lastSampleTimestamp: t0.addingTimeInterval(20),
            lastAltitudeMeters: 25,
            liveTimerSeconds: 20,
            liveDistanceMeters: 200,
            liveAscentMeters: 5,
            samples: (0..<20).map { i in
                RecordedSample(
                    timestamp: t0.addingTimeInterval(Double(i)),
                    elapsedSeconds: Double(i + 1),
                    watts: 200,
                    cadenceRPM: 88,
                    heartRateBPM: 140,
                    speedMS: 10,
                    distanceMeters: Double(i + 1) * 10,
                    altitudeMeters: 25,
                    grade: 0.02
                )
            },
            completedLaps: [],
            timerEvents: [RecordedTimerEvent(timestamp: t0, kind: .start)],
            currentLapIndex: 0,
            currentLapName: "Warmup",
            currentLapStartTime: t0,
            currentLapStartSampleIndex: 0,
            currentLapStartDistanceMeters: 0,
            currentLapStartAscentMeters: 0,
            currentLapTimerSeconds: 20
        )
        recorder3.writeRecoveryCheckpoint(oldCP, sync: true)

        let recorder4 = ActivityRecorder(activitiesDirectory: tempRoot, iCloudMirrorDirectory: nil)
        XCTAssertEqual(recorder4.pendingRecoveryCheckpoint?.recordingID, oldCP.recordingID)
        let savedCountBefore = recorder4.savedActivities.count
        let newCP = ActivityRecoveryCheckpoint(
            version: 1,
            savedAt: t0.addingTimeInterval(100),
            recordingID: UUID(),
            workout: .sweetSpotClimb,
            ftp: 260,
            intensityBias: 1.0,
            ergControlModeRaw: ErgControlMode.strictERG.rawValue,
            workoutElapsedSeconds: 10,
            rideDistanceMeters: 100,
            elevationGainedMeters: 2,
            isSimulated: false,
            startTime: t0.addingTimeInterval(90),
            lastSampleTimestamp: t0.addingTimeInterval(100),
            lastAltitudeMeters: 20,
            liveTimerSeconds: 10,
            liveDistanceMeters: 100,
            liveAscentMeters: 2,
            samples: oldCP.samples,
            completedLaps: [],
            timerEvents: [RecordedTimerEvent(timestamp: t0.addingTimeInterval(90), kind: .start)],
            currentLapIndex: 0,
            currentLapName: "Warmup",
            currentLapStartTime: t0.addingTimeInterval(90),
            currentLapStartSampleIndex: 0,
            currentLapStartDistanceMeters: 0,
            currentLapStartAscentMeters: 0,
            currentLapTimerSeconds: 10
        )
        recorder4.writeRecoveryCheckpoint(newCP, sync: true)
        XCTAssertEqual(recorder4.savedActivities.count, savedCountBefore + 1, "Unacknowledged crash checkpoint must be auto-saved before new ride overwrites recovery file")
        XCTAssertNil(recorder4.pendingRecoveryCheckpoint)

        // Verify resumeRecoveredRide auto-saves an already-started live real ride rather than silently dropping it,
        // and that togglePlayPause manual pause + async write-then-clear work cleanly.
        let recorder5 = ActivityRecorder(activitiesDirectory: tempRoot, iCloudMirrorDirectory: nil)
        let engine5 = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder5,
            bluetoothTrainer: BluetoothFTMSTrainer(persistRememberedDevices: false),
            startPlaying: false,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        engine5.trainerMode = .bluetooth
        XCTAssertNotNil(recorder5.pendingRecoveryCheckpoint)
        let savedBeforeResume = recorder5.savedActivities.count
        let tNew = t0.addingTimeInterval(200)
        for sec in 0..<8 {
            let ts = tNew.addingTimeInterval(Double(sec))
            engine5.injectTelemetryForTesting(TrainerTelemetry(watts: 195, cadenceRPM: 86, heartRateBPM: 138, timestamp: ts))
            engine5.advanceClock(dt: 1.0, now: ts)
        }
        XCTAssertTrue(recorder5.canFinishRide)
        XCTAssertTrue(engine5.resumeRecoveredRide())
        XCTAssertEqual(recorder5.savedActivities.count, savedBeforeResume + 1, "Resuming a checkpoint while a live real ride is active must auto-save the live ride first")

        // Verify manual pause via togglePlayPause triggers checkpoint write, and discardCurrentRecording clears it cleanly
        let tPause = tNew.addingTimeInterval(50)
        for sec in 0..<22 {
            let ts = tPause.addingTimeInterval(Double(sec))
            engine5.injectTelemetryForTesting(TrainerTelemetry(watts: 210, cadenceRPM: 90, heartRateBPM: 144, timestamp: ts))
            engine5.advanceClock(dt: 1.0, now: ts)
        }
        engine5.togglePlayPause() // manual pause -> async checkpoint flush
        XCTAssertFalse(engine5.isPlaying)
        // Explicit discard synchronously cancels/removes any queued async checkpoint write
        recorder5.discardCurrentRecording()
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: recorder5.recoveryCheckpointURL.path),
            "Synchronous discard after async checkpoint flush must leave no recovery file behind"
        )
    }

    @MainActor
    func testSafeMode2DPausesMetalViewWithoutStoppingRideEngineOrWakeLock() {
        let recorder = ActivityRecorder(activitiesDirectory: tempRoot, iCloudMirrorDirectory: nil)
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            bluetoothTrainer: BluetoothFTMSTrainer(persistRememberedDevices: false),
            startPlaying: true,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        let mtkView = MTKView()
        let coordinator = MetalRideView.Coordinator(engine: engine)
        coordinator.syncRenderPausedState(on: mtkView, isPaused: engine.isFrozen || engine.isSafeMode2D, force: true)
        XCTAssertFalse(mtkView.isPaused)
        XCTAssertTrue(engine.isPreventingDisplaySleep)

        engine.toggleSafeMode2D()
        XCTAssertTrue(engine.isSafeMode2D)
        coordinator.syncRenderPausedState(on: mtkView, isPaused: engine.isFrozen || engine.isSafeMode2D)
        XCTAssertTrue(mtkView.isPaused, "2D Safe Mode must pause MTKView rendering")
        XCTAssertTrue(engine.isPlaying, "2D Safe Mode must keep workout clock running")
        XCTAssertTrue(engine.isPreventingDisplaySleep, "2D Safe Mode must keep display wake lock held while riding")

        let elapsedBefore = engine.elapsed
        engine.advanceClock(dt: 1.0)
        XCTAssertGreaterThan(engine.elapsed, elapsedBefore)
        XCTAssertGreaterThanOrEqual(recorder.recordedSampleCount, 1)

        engine.toggleSafeMode2D()
        coordinator.syncRenderPausedState(on: mtkView, isPaused: engine.isFrozen || engine.isSafeMode2D)
        XCTAssertFalse(mtkView.isPaused, "Exiting 2D Safe Mode must resume MTKView rendering")
        coordinator.teardown()
    }

    @MainActor
    func testFullScreenPacingDivisorsTransitionPauseAndDisplayLinkStallWatchdog() {
        // 1. Frame-pacing divisor resolution across common displays (60Hz HDMI TV, 120Hz ProMotion, 160Hz/144Hz gaming)
        let quietOn60 = MetalRideRenderer.resolveFramePacing(targetFPS: 40, screenMaxFPS: 60)
        XCTAssertEqual(quietOn60.mtkViewFPS, 60, "40 FPS on a 60 Hz panel must keep MTKView on native 60 Hz vsync")
        XCTAssertEqual(quietOn60.softwareInterval, 1.0 / 40.0, accuracy: 0.0001)

        let fps30On60 = MetalRideRenderer.resolveFramePacing(targetFPS: 30, screenMaxFPS: 60)
        XCTAssertEqual(fps30On60.mtkViewFPS, 30)
        XCTAssertEqual(fps30On60.softwareInterval, 0.0)

        let quietOn120 = MetalRideRenderer.resolveFramePacing(targetFPS: 40, screenMaxFPS: 120)
        XCTAssertEqual(quietOn120.mtkViewFPS, 40, "40 FPS divides 120 Hz cleanly so hardware pacing needs no software gate")
        XCTAssertEqual(quietOn120.softwareInterval, 0.0)

        let highOn160 = MetalRideRenderer.resolveFramePacing(targetFPS: 60, screenMaxFPS: 160)
        XCTAssertEqual(highOn160.mtkViewFPS, 80)
        XCTAssertEqual(highOn160.softwareInterval, 1.0 / 60.0, accuracy: 0.0001)

        // 1b. Verify SoftwareFramePacer achieves the true target FPS across non-divisor displays (within 2%)
        let pacerCases: [(screenHz: Int, targetFPS: Int)] = [
            (60, 40),   // Quiet on 60 Hz HDMI TV -> must deliver 40 FPS, not 30 FPS!
            (160, 60),  // High on 160 Hz gaming panel -> 60 FPS
            (144, 60),  // High on 144 Hz panel -> 60 FPS
            (144, 40),  // Quiet on 144 Hz panel -> 40 FPS
            (144, 30),  // 30 FPS on 144 Hz panel -> 30 FPS
            (75, 60),   // High on 75 Hz panel -> 60 FPS
            (120, 40)   // Quiet on 120 Hz ProMotion -> 40 FPS (no software gate)
        ]
        for testCase in pacerCases {
            let pacing = MetalRideRenderer.resolveFramePacing(targetFPS: testCase.targetFPS, screenMaxFPS: testCase.screenHz)
            var pacer = MetalRideRenderer.SoftwareFramePacer(
                targetInterval: pacing.softwareInterval,
                displayTickInterval: 1.0 / Double(pacing.mtkViewFPS)
            )
            let durationSec = 5.0
            let totalTicks = Int(durationSec * Double(pacing.mtkViewFPS))
            var rendered = 0
            for tick in 0..<totalTicks {
                let now = 100.0 + Double(tick) / Double(pacing.mtkViewFPS)
                if pacer.shouldRender(at: now) {
                    rendered += 1
                }
            }
            let achievedFPS = Double(rendered) / durationSec
            XCTAssertEqual(
                achievedFPS,
                Double(testCase.targetFPS),
                accuracy: Double(testCase.targetFPS) * 0.02,
                "Expected ~\(testCase.targetFPS) FPS on \(testCase.screenHz) Hz (mtk=\(pacing.mtkViewFPS)), got \(achievedFPS)"
            )
        }

        // 2. Coordinator full-screen pause/resume & software pacing sync
        let recorder = ActivityRecorder(activitiesDirectory: tempRoot, iCloudMirrorDirectory: nil)
        let engine = RideEngine(
            workout: .arcadeShowcase,
            loadPersistedCustomJersey: false,
            activityRecorder: recorder,
            bluetoothTrainer: BluetoothFTMSTrainer(persistRememberedDevices: false),
            startPlaying: true,
            userDefaults: makeIsolatedDefaults(),
            appSupportDirectory: tempRoot.appendingPathComponent("AppSupport", isDirectory: true)
        )
        let mtkView = MTKView()
        let coordinator = MetalRideView(engine: engine).makeCoordinator()
        defer { coordinator.teardown() }

        coordinator.renderer?.configure(view: mtkView)
        coordinator.attach(to: mtkView)
        coordinator.syncPerformanceSettings(on: mtkView, settings: .quiet, force: true, screenMaxFPSOverride: 60)
        XCTAssertEqual(mtkView.preferredFramesPerSecond, 60)
        XCTAssertEqual(coordinator.renderer?.softwareTargetFrameInterval ?? 0, 1.0 / 40.0, accuracy: 0.0001)

        coordinator.syncRenderPausedState(on: mtkView, isPaused: false, force: true)
        XCTAssertFalse(mtkView.isPaused)

        // Entering full-screen pauses MTKView during the transition animation, then resumes and restarts CVDisplayLink
        coordinator.handleFullScreenTransitionStarted()
        XCTAssertTrue(mtkView.isPaused, "MTKView must pause during full-screen transition animation")
        XCTAssertFalse(
            coordinator.checkDisplayLinkHealth(now: CACurrentMediaTime() + 10.0, assumeVisibleForTesting: true),
            "Watchdog must not fire during transition"
        )

        coordinator.handleFullScreenTransitionFinished()
        XCTAssertFalse(mtkView.isPaused, "MTKView must resume after full-screen transition completes")
        XCTAssertEqual(coordinator.displayLinkRestartCount, 1)

        // 3. Watchdog ignores detached (windowless) views, and restarts visible stalled views cleanly
        let baseNow = CACurrentMediaTime()
        coordinator.renderer?.setLastDrawCallbackMediaTimeForTesting(baseNow)
        XCTAssertFalse(
            coordinator.checkDisplayLinkHealth(now: baseNow + 2.5, assumeVisibleForTesting: false),
            "Detached MTKView with no window must never trigger spurious watchdog restarts"
        )
        XCTAssertFalse(
            coordinator.checkDisplayLinkHealth(now: baseNow + 0.8, assumeVisibleForTesting: true),
            "Healthy render loop must not trigger restart"
        )

        XCTAssertTrue(
            coordinator.checkDisplayLinkHealth(now: baseNow + 2.0, assumeVisibleForTesting: true),
            "Stalled visible render loop must trigger restart"
        )
        XCTAssertEqual(coordinator.displayLinkRestartCount, 2)
        XCTAssertFalse(mtkView.isPaused)
        XCTAssertFalse(
            coordinator.checkDisplayLinkHealth(now: CACurrentMediaTime() + 0.1, assumeVisibleForTesting: true),
            "Freshly restarted loop must not re-trigger immediately"
        )

        // If engine paused rendering (Safe Mode / Freeze), completing a full-screen transition keeps MTKView paused
        coordinator.syncRenderPausedState(on: mtkView, isPaused: true)
        coordinator.handleFullScreenTransitionStarted()
        coordinator.handleFullScreenTransitionFinished()
        XCTAssertTrue(mtkView.isPaused, "Safe Mode / Freeze pause must stay respected across full-screen transitions")
    }

    // MARK: - Binary Little-Endian Readers & Haversine Helper

    private func haversineMeters(lat1: Double, lon1: Double, lat2: Double, lon2: Double) -> Double {
        let r = 6_371_000.0
        let dLat = (lat2 - lat1) * .pi / 180.0
        let dLon = (lon2 - lon1) * .pi / 180.0
        let a = sin(dLat * 0.5) * sin(dLat * 0.5)
            + cos(lat1 * .pi / 180.0) * cos(lat2 * .pi / 180.0) * sin(dLon * 0.5) * sin(dLon * 0.5)
        return 2.0 * r * atan2(sqrt(a), sqrt(max(0.0, 1.0 - a)))
    }

    private func readUInt16LE(_ data: Data, offset: Int) -> UInt16 {
        UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private func readSInt32LE(_ data: Data, offset: Int) -> Int32 {
        Int32(bitPattern: readUInt32LE(data, offset: offset))
    }

    private func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }
}

// MARK: - Mock URLProtocol for Deterministic Strava HTTP Tests

private final class MockStravaURLProtocol: URLProtocol, @unchecked Sendable {
    static var handler: ((URLRequest) -> (Int, Data))?
    static var asyncHandler: ((URLRequest, @escaping @Sendable (Int, Data) -> Void) -> Void)?

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let deliver: @Sendable (Int, Data) -> Void = { [weak self] statusCode, data in
            guard let self else { return }
            let response = HTTPURLResponse(
                url: url,
                statusCode: statusCode,
                httpVersion: "HTTP/1.1",
                headerFields: ["Content-Type": "application/json"]
            )!
            self.client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            self.client?.urlProtocol(self, didLoad: data)
            self.client?.urlProtocolDidFinishLoading(self)
        }
        if let asyncHandler = Self.asyncHandler {
            asyncHandler(request, deliver)
            return
        }
        guard let handler = Self.handler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let (statusCode, data) = handler(request)
        deliver(statusCode, data)
    }

    override func stopLoading() {}
}

@MainActor
private final class MockStravaWebAuthSessionController: StravaWebAuthSessionControlling {
    typealias StartHandler = @MainActor (URL, String, @escaping @MainActor (Result<URL, Error>) -> Void) -> Bool

    private let onStart: StartHandler
    private(set) var cancelCount = 0

    init(onStart: @escaping StartHandler) {
        self.onStart = onStart
    }

    func start(
        authURL: URL,
        callbackURLScheme: String,
        completion: @escaping @MainActor (Result<URL, Error>) -> Void
    ) -> Bool {
        onStart(authURL, callbackURLScheme, completion)
    }

    func cancel() {
        cancelCount += 1
    }
}
