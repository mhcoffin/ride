import Foundation

// MARK: - Recorded Activity Models

public struct RecordedSample: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let elapsedSeconds: TimeInterval
    public let watts: Double
    public let cadenceRPM: Double
    public let heartRateBPM: Int?
    public let speedMS: Double
    public let distanceMeters: Double
    public let altitudeMeters: Double
    public let grade: Double

    public init(
        timestamp: Date,
        elapsedSeconds: TimeInterval,
        watts: Double,
        cadenceRPM: Double,
        heartRateBPM: Int?,
        speedMS: Double,
        distanceMeters: Double,
        altitudeMeters: Double,
        grade: Double
    ) {
        self.timestamp = timestamp
        self.elapsedSeconds = elapsedSeconds
        self.watts = watts
        self.cadenceRPM = cadenceRPM
        self.heartRateBPM = heartRateBPM
        self.speedMS = speedMS
        self.distanceMeters = distanceMeters
        self.altitudeMeters = altitudeMeters
        self.grade = grade
    }
}

public struct RecordedLap: Codable, Equatable, Sendable {
    public let name: String
    public let startTime: Date
    public let endTime: Date
    public let timerSeconds: TimeInterval
    public let distanceMeters: Double
    public let ascentMeters: Double
    public let avgWatts: Double?
    public let maxWatts: Double?
    public let avgCadenceRPM: Double?
    public let maxCadenceRPM: Double?
    public let avgHeartRateBPM: Double?
    public let maxHeartRateBPM: Int?
    public let avgSpeedMS: Double?
    public let maxSpeedMS: Double?

    public init(
        name: String,
        startTime: Date,
        endTime: Date,
        timerSeconds: TimeInterval,
        distanceMeters: Double,
        ascentMeters: Double,
        avgWatts: Double?,
        maxWatts: Double?,
        avgCadenceRPM: Double?,
        maxCadenceRPM: Double?,
        avgHeartRateBPM: Double?,
        maxHeartRateBPM: Int?,
        avgSpeedMS: Double?,
        maxSpeedMS: Double?
    ) {
        self.name = name
        self.startTime = startTime
        self.endTime = endTime
        self.timerSeconds = timerSeconds
        self.distanceMeters = distanceMeters
        self.ascentMeters = ascentMeters
        self.avgWatts = avgWatts
        self.maxWatts = maxWatts
        self.avgCadenceRPM = avgCadenceRPM
        self.maxCadenceRPM = maxCadenceRPM
        self.avgHeartRateBPM = avgHeartRateBPM
        self.maxHeartRateBPM = maxHeartRateBPM
        self.avgSpeedMS = avgSpeedMS
        self.maxSpeedMS = maxSpeedMS
    }
}

public enum RecordedTimerEventKind: String, Codable, Equatable, Sendable {
    case start
    case stop
}

public struct RecordedTimerEvent: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let kind: RecordedTimerEventKind

    public init(timestamp: Date, kind: RecordedTimerEventKind) {
        self.timestamp = timestamp
        self.kind = kind
    }
}

public struct RecordedActivitySummary: Codable, Equatable, Sendable {
    public let timerSeconds: TimeInterval
    public let elapsedSeconds: TimeInterval
    public let distanceMeters: Double
    public let ascentMeters: Double
    public let avgWatts: Double?
    public let maxWatts: Double?
    public let normalizedPower: Double?
    public let intensityFactor: Double?
    public let tss: Double?
    public let totalWorkJoules: Double
    public let caloriesKcal: Int
    public let avgCadenceRPM: Double?
    public let maxCadenceRPM: Double?
    public let avgHeartRateBPM: Double?
    public let maxHeartRateBPM: Int?
    public let avgSpeedMS: Double?
    public let maxSpeedMS: Double?
}

public struct RecordedActivity: Codable, Equatable, Sendable {
    public let id: UUID
    public let workoutName: String
    public let ftp: Double
    public let isSimulated: Bool
    public let startTime: Date
    public let endTime: Date
    public let samples: [RecordedSample]
    public let laps: [RecordedLap]
    public let timerEvents: [RecordedTimerEvent]
    public let summary: RecordedActivitySummary

    public init(
        id: UUID = UUID(),
        workoutName: String,
        ftp: Double,
        isSimulated: Bool,
        startTime: Date,
        endTime: Date,
        samples: [RecordedSample],
        laps: [RecordedLap],
        timerEvents: [RecordedTimerEvent],
        summary: RecordedActivitySummary
    ) {
        self.id = id
        self.workoutName = workoutName
        self.ftp = ftp
        self.isSimulated = isSimulated
        self.startTime = startTime
        self.endTime = endTime
        self.samples = samples
        self.laps = laps
        self.timerEvents = timerEvents
        self.summary = summary
    }

    /// Computes Coggan 30-second rolling 4th-power Normalized Power (NP) from 1 Hz samples.
    public static func computeNormalizedPower(from samples: [RecordedSample]) -> Double? {
        guard samples.count >= 30 else { return nil }
        var windowSum = 0.0
        var fourthPowerSum = 0.0
        var windowCount = 0

        for i in 0..<samples.count {
            windowSum += max(0.0, samples[i].watts)
            if i >= 30 {
                windowSum -= max(0.0, samples[i - 30].watts)
            }
            if i >= 29 {
                let rollingAvg = windowSum / 30.0
                let p2 = rollingAvg * rollingAvg
                fourthPowerSum += p2 * p2
                windowCount += 1
            }
        }
        guard windowCount > 0 else { return nil }
        return pow(fourthPowerSum / Double(windowCount), 0.25)
    }

    public static func summarize(
        samples: [RecordedSample],
        startTime: Date,
        endTime: Date,
        timerSeconds: TimeInterval,
        ftp: Double,
        totalDistanceOverride: Double? = nil,
        totalAscentOverride: Double? = nil
    ) -> RecordedActivitySummary {
        let elapsed = max(timerSeconds, endTime.timeIntervalSince(startTime))
        let distance: Double
        if let totalDistanceOverride {
            distance = max(0.0, totalDistanceOverride)
        } else {
            distance = max(0.0, samples.last?.distanceMeters ?? 0.0)
        }

        let ascent: Double
        if let totalAscentOverride {
            ascent = max(0.0, totalAscentOverride)
        } else {
            var computedAscent = 0.0
            if samples.count >= 2 {
                for i in 1..<samples.count {
                    let dy = samples[i].altitudeMeters - samples[i - 1].altitudeMeters
                    if dy > 0 && dy < 20.0 {
                        computedAscent += dy
                    }
                }
            }
            ascent = computedAscent
        }

        var wattsSum = 0.0
        var wattsMax = 0.0
        var wattsCount = 0

        var cadSum = 0.0
        var cadMax = 0.0
        var cadCount = 0

        var hrSum = 0.0
        var hrMax = 0
        var hrCount = 0

        var speedSum = 0.0
        var speedMax = 0.0
        var speedCount = 0

        for s in samples {
            let w = max(0.0, s.watts)
            wattsSum += w
            wattsMax = max(wattsMax, w)
            wattsCount += 1

            if s.cadenceRPM > 0 {
                cadSum += s.cadenceRPM
                cadMax = max(cadMax, s.cadenceRPM)
                cadCount += 1
            }
            if let hr = s.heartRateBPM, hr > 0 {
                hrSum += Double(hr)
                hrMax = max(hrMax, hr)
                hrCount += 1
            }
            let spd = max(0.0, s.speedMS)
            speedSum += spd
            speedMax = max(speedMax, spd)
            speedCount += 1
        }

        let avgWatts = wattsCount > 0 ? wattsSum / Double(wattsCount) : nil
        let maxWatts = wattsCount > 0 ? wattsMax : nil
        let np = computeNormalizedPower(from: samples)
        let effectiveFTP = max(50.0, ftp)
        let intensityFactor = np.map { $0 / effectiveFTP }
        let tss: Double?
        if let np, let intensityFactor, timerSeconds > 0 {
            tss = (timerSeconds * np * intensityFactor) / (effectiveFTP * 3600.0) * 100.0
        } else {
            tss = nil
        }

        let totalWorkJoules = (avgWatts ?? 0.0) * max(0.0, timerSeconds)
        // Human cycling gross efficiency (~24%) gives ~1 kcal burned per 1 kJ of mechanical work.
        let calories = Int((totalWorkJoules / 1000.0).rounded())

        return RecordedActivitySummary(
            timerSeconds: max(0.0, timerSeconds),
            elapsedSeconds: max(0.0, elapsed),
            distanceMeters: distance,
            ascentMeters: ascent,
            avgWatts: avgWatts,
            maxWatts: maxWatts,
            normalizedPower: np,
            intensityFactor: intensityFactor,
            tss: tss,
            totalWorkJoules: totalWorkJoules,
            caloriesKcal: calories,
            avgCadenceRPM: cadCount > 0 ? cadSum / Double(cadCount) : nil,
            maxCadenceRPM: cadCount > 0 ? cadMax : nil,
            avgHeartRateBPM: hrCount > 0 ? hrSum / Double(hrCount) : nil,
            maxHeartRateBPM: hrCount > 0 ? hrMax : nil,
            avgSpeedMS: speedCount > 0 ? speedSum / Double(speedCount) : nil,
            maxSpeedMS: speedCount > 0 ? speedMax : nil
        )
    }
}

// MARK: - Zero-Dependency Garmin FIT Binary Encoder (Protocol 2.0)

/// Encodes a `RecordedActivity` into a spec-compliant Garmin `.fit` binary file
/// accepted by Strava, TrainerRoad, Garmin Connect, Intervals.icu, and GoldenCheetah.
public enum FITActivityEncoder {
    /// Seconds between Unix epoch (1970-01-01) and Garmin FIT epoch (1989-12-31T00:00:00Z).
    public static let fitEpochUnixOffset: TimeInterval = 631_065_600

    private static let protocolVersion: UInt8 = 0x20 // FIT Protocol 2.0
    private static let profileVersion: UInt16 = 2132 // 21.32

    // FIT Base Type IDs
    private enum BaseType: UInt8 {
        case enumType = 0x00
        case uint8 = 0x02
        case sint16 = 0x83
        case uint16 = 0x84
        case uint32 = 0x86
        case uint32z = 0x8C
    }

    // FIT Global Message Numbers
    private enum GlobalMessage: UInt16 {
        case fileId = 0
        case session = 18
        case lap = 19
        case record = 20
        case event = 21
        case deviceInfo = 23
        case activity = 34
        case fileCreator = 49
    }

    // Local Message Types (0..15)
    private enum LocalMessage: UInt8 {
        case fileId = 0
        case fileCreator = 1
        case deviceInfo = 2
        case event = 3
        case record = 4
        case lap = 5
        case session = 6
        case activity = 7
    }

    private struct FieldDef {
        let number: UInt8
        let size: UInt8
        let baseType: BaseType
    }

    public static func fitTimestamp(from date: Date) -> UInt32 {
        let delta = date.timeIntervalSince1970 - fitEpochUnixOffset
        if delta <= 0 { return 0 }
        return UInt32(min(Double(UInt32.max - 1), delta.rounded()))
    }

    /// Standard Garmin FIT CRC-16 (nibble lookup table from the FIT SDK specification).
    public static func crc16(_ data: Data) -> UInt16 {
        let crcTable: [UInt16] = [
            0x0000, 0xCC01, 0xD801, 0x1400, 0xF001, 0x3C00, 0x2800, 0xE401,
            0xA001, 0x6C00, 0x7800, 0xB401, 0x5000, 0x9C01, 0x8801, 0x4400
        ]
        var crc: UInt16 = 0
        for byte in data {
            var tmp = crcTable[Int(crc & 0x0F)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ crcTable[Int(byte & 0x0F)]

            tmp = crcTable[Int(crc & 0x0F)]
            crc = (crc >> 4) & 0x0FFF
            crc = crc ^ tmp ^ crcTable[Int((byte >> 4) & 0x0F)]
        }
        return crc
    }

    public static func encode(
        activity: RecordedActivity,
        perceivedExertion: Int? = nil,
        softwareVersionMajorMinor: UInt16 = 10,
        timeZone: TimeZone = .current
    ) -> Data {
        var body = Data()
        body.reserveCapacity(1024 + activity.samples.count * 36)

        let startTS = fitTimestamp(from: activity.startTime)
        let endTS = max(startTS, fitTimestamp(from: activity.endTime))

        // 1. file_id (mesg 0)
        writeDefinition(
            to: &body,
            local: .fileId,
            global: .fileId,
            fields: [
                FieldDef(number: 0, size: 1, baseType: .enumType), // type = 4 (activity)
                FieldDef(number: 1, size: 2, baseType: .uint16),   // manufacturer = 255 (development)
                FieldDef(number: 2, size: 2, baseType: .uint16),   // product = 1
                FieldDef(number: 3, size: 4, baseType: .uint32z),  // serial_number
                FieldDef(number: 4, size: 4, baseType: .uint32)    // time_created
            ]
        )
        body.append(LocalMessage.fileId.rawValue)
        appendUInt8(&body, 4)     // file type: activity
        appendUInt16(&body, 255)  // manufacturer: development
        appendUInt16(&body, 1)    // product
        appendUInt32(&body, 1)    // serial_number (non-zero for uint32z)
        appendUInt32(&body, startTS)

        // 2. file_creator (mesg 49)
        writeDefinition(
            to: &body,
            local: .fileCreator,
            global: .fileCreator,
            fields: [
                FieldDef(number: 0, size: 2, baseType: .uint16) // software_version
            ]
        )
        body.append(LocalMessage.fileCreator.rawValue)
        appendUInt16(&body, softwareVersionMajorMinor)

        // 3. device_info (mesg 23)
        writeDefinition(
            to: &body,
            local: .deviceInfo,
            global: .deviceInfo,
            fields: [
                FieldDef(number: 253, size: 4, baseType: .uint32), // timestamp
                FieldDef(number: 0, size: 1, baseType: .uint8),    // device_index = 0 (creator)
                FieldDef(number: 2, size: 2, baseType: .uint16),   // manufacturer = 255
                FieldDef(number: 4, size: 2, baseType: .uint16),   // product = 1
                FieldDef(number: 5, size: 2, baseType: .uint16)    // software_version
            ]
        )
        body.append(LocalMessage.deviceInfo.rawValue)
        appendUInt32(&body, startTS)
        appendUInt8(&body, 0)
        appendUInt16(&body, 255)
        appendUInt16(&body, 1)
        appendUInt16(&body, softwareVersionMajorMinor)

        // 4. event (mesg 21) definition + interleave timer events with 1 Hz records in timestamp order
        writeDefinition(
            to: &body,
            local: .event,
            global: .event,
            fields: [
                FieldDef(number: 253, size: 4, baseType: .uint32),   // timestamp
                FieldDef(number: 0, size: 1, baseType: .enumType),   // event (0 = timer)
                FieldDef(number: 1, size: 1, baseType: .enumType),   // event_type (0 = start, 4 = stop_all)
                FieldDef(number: 4, size: 1, baseType: .uint8)       // event_group = 0
            ]
        )

        // 5. record (mesg 20) definition
        writeDefinition(
            to: &body,
            local: .record,
            global: .record,
            fields: [
                FieldDef(number: 253, size: 4, baseType: .uint32), // timestamp
                FieldDef(number: 2, size: 2, baseType: .uint16),   // altitude (legacy)
                FieldDef(number: 3, size: 1, baseType: .uint8),    // heart_rate (bpm)
                FieldDef(number: 4, size: 1, baseType: .uint8),    // cadence (rpm)
                FieldDef(number: 5, size: 4, baseType: .uint32),   // distance (scale 100)
                FieldDef(number: 6, size: 2, baseType: .uint16),   // speed (legacy, scale 1000)
                FieldDef(number: 7, size: 2, baseType: .uint16),   // power (watts)
                FieldDef(number: 9, size: 2, baseType: .sint16),   // grade (scale 100, %)
                FieldDef(number: 73, size: 4, baseType: .uint32),  // enhanced_speed (scale 1000)
                FieldDef(number: 78, size: 4, baseType: .uint32)   // enhanced_altitude (scale 5, offset 500)
            ]
        )

        let events: [RecordedTimerEvent]
        if activity.timerEvents.isEmpty {
            events = [
                RecordedTimerEvent(timestamp: activity.startTime, kind: .start),
                RecordedTimerEvent(timestamp: activity.endTime, kind: .stop)
            ]
        } else {
            events = activity.timerEvents.sorted { $0.timestamp < $1.timestamp }
        }

        let sortedSamples = activity.samples.sorted { $0.timestamp < $1.timestamp }

        var eventIdx = 0
        for sample in sortedSamples {
            while eventIdx < events.count && events[eventIdx].timestamp <= sample.timestamp {
                writeTimerEvent(events[eventIdx], to: &body)
                eventIdx += 1
            }
            writeRecord(sample, to: &body)
        }
        while eventIdx < events.count {
            writeTimerEvent(events[eventIdx], to: &body)
            eventIdx += 1
        }

        // 6. lap (mesg 19)
        let lapsToWrite: [RecordedLap]
        if activity.laps.isEmpty {
            lapsToWrite = [
                RecordedLap(
                    name: activity.workoutName,
                    startTime: activity.startTime,
                    endTime: activity.endTime,
                    timerSeconds: activity.summary.timerSeconds,
                    distanceMeters: activity.summary.distanceMeters,
                    ascentMeters: activity.summary.ascentMeters,
                    avgWatts: activity.summary.avgWatts,
                    maxWatts: activity.summary.maxWatts,
                    avgCadenceRPM: activity.summary.avgCadenceRPM,
                    maxCadenceRPM: activity.summary.maxCadenceRPM,
                    avgHeartRateBPM: activity.summary.avgHeartRateBPM,
                    maxHeartRateBPM: activity.summary.maxHeartRateBPM,
                    avgSpeedMS: activity.summary.avgSpeedMS,
                    maxSpeedMS: activity.summary.maxSpeedMS
                )
            ]
        } else {
            lapsToWrite = activity.laps
        }

        writeDefinition(
            to: &body,
            local: .lap,
            global: .lap,
            fields: [
                FieldDef(number: 254, size: 2, baseType: .uint16),   // message_index
                FieldDef(number: 253, size: 4, baseType: .uint32),   // timestamp
                FieldDef(number: 2, size: 4, baseType: .uint32),     // start_time
                FieldDef(number: 7, size: 4, baseType: .uint32),     // total_elapsed_time (ms)
                FieldDef(number: 8, size: 4, baseType: .uint32),     // total_timer_time (ms)
                FieldDef(number: 9, size: 4, baseType: .uint32),     // total_distance (cm)
                FieldDef(number: 13, size: 2, baseType: .uint16),    // avg_speed (mm/s)
                FieldDef(number: 14, size: 2, baseType: .uint16),    // max_speed (mm/s)
                FieldDef(number: 15, size: 1, baseType: .uint8),     // avg_heart_rate
                FieldDef(number: 16, size: 1, baseType: .uint8),     // max_heart_rate
                FieldDef(number: 17, size: 1, baseType: .uint8),     // avg_cadence
                FieldDef(number: 18, size: 1, baseType: .uint8),     // max_cadence
                FieldDef(number: 19, size: 2, baseType: .uint16),    // avg_power
                FieldDef(number: 20, size: 2, baseType: .uint16),    // max_power
                FieldDef(number: 21, size: 2, baseType: .uint16),    // total_ascent
                FieldDef(number: 24, size: 1, baseType: .enumType),  // lap_trigger
                FieldDef(number: 25, size: 1, baseType: .enumType)   // sport
            ]
        )

        for (idx, lap) in lapsToWrite.enumerated() {
            let lapStartTS = fitTimestamp(from: lap.startTime)
            let lapEndTS = max(lapStartTS, fitTimestamp(from: lap.endTime))
            let lapElapsed = max(lap.timerSeconds, lap.endTime.timeIntervalSince(lap.startTime))
            let isLast = (idx == lapsToWrite.count - 1)

            body.append(LocalMessage.lap.rawValue)
            appendUInt16(&body, UInt16(min(idx, Int(UInt16.max - 1))))
            appendUInt32(&body, lapEndTS)
            appendUInt32(&body, lapStartTS)
            appendUInt32(&body, encodeMilliseconds(lapElapsed))
            appendUInt32(&body, encodeMilliseconds(lap.timerSeconds))
            appendUInt32(&body, encodeCentimeters(lap.distanceMeters))
            appendUInt16(&body, encodeLegacySpeed(lap.avgSpeedMS))
            appendUInt16(&body, encodeLegacySpeed(lap.maxSpeedMS))
            appendUInt8(&body, encodeOptionalUInt8(lap.avgHeartRateBPM))
            appendUInt8(&body, encodeOptionalUInt8(lap.maxHeartRateBPM.map(Double.init)))
            appendUInt8(&body, encodeOptionalUInt8(lap.avgCadenceRPM))
            appendUInt8(&body, encodeOptionalUInt8(lap.maxCadenceRPM))
            appendUInt16(&body, encodeOptionalUInt16(lap.avgWatts))
            appendUInt16(&body, encodeOptionalUInt16(lap.maxWatts))
            appendUInt16(&body, encodeUInt16Meters(lap.ascentMeters))
            appendUInt8(&body, isLast ? 7 : 1) // 7 = session_end, 1 = time
            appendUInt8(&body, 2)              // 2 = cycling
        }

        // 7. session (mesg 18)
        // FIT workout_rpe stores tenths of a CR10 point. Omit the field on unrated rides.
        let workoutRPE = perceivedExertion.flatMap { (1...10).contains($0) ? UInt8($0 * 10) : nil }
        let rpeFields = workoutRPE == nil ? [] : [FieldDef(number: 193, size: 1, baseType: .uint8)]
        writeDefinition(
            to: &body,
            local: .session,
            global: .session,
            fields: [
                FieldDef(number: 253, size: 4, baseType: .uint32),   // timestamp
                FieldDef(number: 2, size: 4, baseType: .uint32),     // start_time
                FieldDef(number: 5, size: 1, baseType: .enumType),   // sport (2 = cycling)
                FieldDef(number: 6, size: 1, baseType: .enumType),   // sub_sport (6 = indoor_cycling)
                FieldDef(number: 7, size: 4, baseType: .uint32),     // total_elapsed_time (ms)
                FieldDef(number: 8, size: 4, baseType: .uint32),     // total_timer_time (ms)
                FieldDef(number: 9, size: 4, baseType: .uint32),     // total_distance (cm)
                FieldDef(number: 11, size: 2, baseType: .uint16),    // total_calories (kcal)
                FieldDef(number: 14, size: 2, baseType: .uint16),    // avg_speed (mm/s)
                FieldDef(number: 15, size: 2, baseType: .uint16),    // max_speed (mm/s)
                FieldDef(number: 16, size: 1, baseType: .uint8),     // avg_heart_rate
                FieldDef(number: 17, size: 1, baseType: .uint8),     // max_heart_rate
                FieldDef(number: 18, size: 1, baseType: .uint8),     // avg_cadence
                FieldDef(number: 19, size: 1, baseType: .uint8),     // max_cadence
                FieldDef(number: 20, size: 2, baseType: .uint16),    // avg_power
                FieldDef(number: 21, size: 2, baseType: .uint16),    // max_power
                FieldDef(number: 22, size: 2, baseType: .uint16),    // total_ascent (m)
                FieldDef(number: 25, size: 2, baseType: .uint16),    // first_lap_index
                FieldDef(number: 26, size: 2, baseType: .uint16),    // num_laps
                FieldDef(number: 34, size: 2, baseType: .uint16),    // normalized_power
                FieldDef(number: 35, size: 2, baseType: .uint16),    // training_stress_score (scale 10)
                FieldDef(number: 36, size: 2, baseType: .uint16),    // intensity_factor (scale 1000)
                FieldDef(number: 45, size: 2, baseType: .uint16),    // threshold_power (FTP, watts)
                FieldDef(number: 48, size: 4, baseType: .uint32),    // total_work (J)
                FieldDef(number: 124, size: 4, baseType: .uint32),   // enhanced_avg_speed
                FieldDef(number: 125, size: 4, baseType: .uint32)    // enhanced_max_speed
            ] + rpeFields
        )

        let summary = activity.summary
        body.append(LocalMessage.session.rawValue)
        appendUInt32(&body, endTS)
        appendUInt32(&body, startTS)
        appendUInt8(&body, 2) // cycling
        appendUInt8(&body, 6) // indoor_cycling
        appendUInt32(&body, encodeMilliseconds(summary.elapsedSeconds))
        appendUInt32(&body, encodeMilliseconds(summary.timerSeconds))
        appendUInt32(&body, encodeCentimeters(summary.distanceMeters))
        appendUInt16(&body, UInt16(max(0, min(Int(UInt16.max - 1), summary.caloriesKcal))))
        appendUInt16(&body, encodeLegacySpeed(summary.avgSpeedMS))
        appendUInt16(&body, encodeLegacySpeed(summary.maxSpeedMS))
        appendUInt8(&body, encodeOptionalUInt8(summary.avgHeartRateBPM))
        appendUInt8(&body, encodeOptionalUInt8(summary.maxHeartRateBPM.map(Double.init)))
        appendUInt8(&body, encodeOptionalUInt8(summary.avgCadenceRPM))
        appendUInt8(&body, encodeOptionalUInt8(summary.maxCadenceRPM))
        appendUInt16(&body, encodeOptionalUInt16(summary.avgWatts))
        appendUInt16(&body, encodeOptionalUInt16(summary.maxWatts))
        appendUInt16(&body, encodeUInt16Meters(summary.ascentMeters))
        appendUInt16(&body, 0) // first_lap_index
        appendUInt16(&body, UInt16(min(lapsToWrite.count, Int(UInt16.max - 1))))
        appendUInt16(&body, encodeOptionalUInt16(summary.normalizedPower))
        appendUInt16(&body, summary.tss.map { UInt16(max(0, min(Double(UInt16.max - 1), ($0 * 10.0).rounded()))) } ?? UInt16.max)
        appendUInt16(&body, summary.intensityFactor.map { UInt16(max(0, min(Double(UInt16.max - 1), ($0 * 1000.0).rounded()))) } ?? UInt16.max)
        appendUInt16(&body, encodeOptionalUInt16(activity.ftp))
        appendUInt32(&body, UInt32(max(0, min(Double(UInt32.max - 1), summary.totalWorkJoules.rounded()))))
        appendUInt32(&body, encodeEnhancedSpeed(summary.avgSpeedMS))
        appendUInt32(&body, encodeEnhancedSpeed(summary.maxSpeedMS))
        if let workoutRPE { appendUInt8(&body, workoutRPE) }

        // 8. activity (mesg 34)
        writeDefinition(
            to: &body,
            local: .activity,
            global: .activity,
            fields: [
                FieldDef(number: 253, size: 4, baseType: .uint32),   // timestamp
                FieldDef(number: 0, size: 4, baseType: .uint32),     // total_timer_time (ms)
                FieldDef(number: 1, size: 2, baseType: .uint16),     // num_sessions
                FieldDef(number: 2, size: 1, baseType: .enumType),   // type (0 = manual)
                FieldDef(number: 3, size: 1, baseType: .enumType),   // event (26 = activity)
                FieldDef(number: 4, size: 1, baseType: .enumType),   // event_type (1 = stop)
                FieldDef(number: 5, size: 4, baseType: .uint32)      // local_timestamp
            ]
        )

        let tzOffset = Int64(timeZone.secondsFromGMT(for: activity.endTime))
        let localTS = UInt32(max(0, min(Int64(UInt32.max - 1), Int64(endTS) + tzOffset)))
        body.append(LocalMessage.activity.rawValue)
        appendUInt32(&body, endTS)
        appendUInt32(&body, encodeMilliseconds(summary.timerSeconds))
        appendUInt16(&body, 1)  // num_sessions
        appendUInt8(&body, 0)   // manual
        appendUInt8(&body, 26)  // activity
        appendUInt8(&body, 1)   // stop
        appendUInt32(&body, localTS)

        // Assemble 14-byte FIT header + body + trailing 2-byte CRC
        var headerPrefix = Data()
        headerPrefix.reserveCapacity(14)
        appendUInt8(&headerPrefix, 14) // header size
        appendUInt8(&headerPrefix, protocolVersion)
        appendUInt16(&headerPrefix, profileVersion)
        appendUInt32(&headerPrefix, UInt32(body.count))
        headerPrefix.append(contentsOf: [0x2E, 0x46, 0x49, 0x54]) // ".FIT"
        let headerCRC = crc16(headerPrefix)
        appendUInt16(&headerPrefix, headerCRC)

        var fileData = Data()
        fileData.reserveCapacity(headerPrefix.count + body.count + 2)
        fileData.append(headerPrefix)
        fileData.append(body)

        // Per FIT SDK, trailing CRC covers header + data (or data only if headerCRC != 0; both validate identically
        // when headerCRC is appended because CRC(headerPrefix || headerCRC) == 0!).
        let fileCRC = crc16(fileData)
        appendUInt16(&fileData, fileCRC)
        return fileData
    }

    // MARK: - Message Writers

    private static func writeDefinition(
        to data: inout Data,
        local: LocalMessage,
        global: GlobalMessage,
        fields: [FieldDef]
    ) {
        data.append(0x40 | (local.rawValue & 0x0F)) // Definition header
        data.append(0x00)                           // Reserved
        data.append(0x00)                           // Architecture: 0 = little-endian
        appendUInt16(&data, global.rawValue)
        data.append(UInt8(fields.count))
        for field in fields {
            data.append(field.number)
            data.append(field.size)
            data.append(field.baseType.rawValue)
        }
    }

    private static func writeTimerEvent(_ event: RecordedTimerEvent, to data: inout Data) {
        data.append(LocalMessage.event.rawValue)
        appendUInt32(&data, fitTimestamp(from: event.timestamp))
        appendUInt8(&data, 0) // timer event
        appendUInt8(&data, event.kind == .start ? 0 : 4) // 0 = start, 4 = stop_all
        appendUInt8(&data, 0) // event_group
    }

    private static func writeRecord(_ sample: RecordedSample, to data: inout Data) {
        let relDist = max(0.0, sample.distanceMeters)
        let gradePercent = sample.grade * 100.0
        let gradeRaw = Int16(max(-32767.0, min(32767.0, (gradePercent * 100.0).rounded())))

        data.append(LocalMessage.record.rawValue)
        appendUInt32(&data, fitTimestamp(from: sample.timestamp))
        appendUInt16(&data, encodeLegacyAltitude(sample.altitudeMeters))
        appendUInt8(&data, encodeOptionalUInt8(sample.heartRateBPM.map(Double.init)))
        appendUInt8(&data, encodeOptionalUInt8(sample.cadenceRPM > 0 ? sample.cadenceRPM : nil))
        appendUInt32(&data, encodeCentimeters(relDist))
        appendUInt16(&data, encodeLegacySpeed(sample.speedMS))
        appendUInt16(&data, encodeOptionalUInt16(sample.watts))
        appendSInt16(&data, gradeRaw)
        appendUInt32(&data, encodeEnhancedSpeed(sample.speedMS))
        appendUInt32(&data, encodeEnhancedAltitude(sample.altitudeMeters))
    }

    // MARK: - Scalar & Value Encoders (Little-Endian)

    private static func encodeMilliseconds(_ seconds: TimeInterval) -> UInt32 {
        UInt32(max(0.0, min(Double(UInt32.max - 1), (seconds * 1000.0).rounded())))
    }

    private static func encodeCentimeters(_ meters: Double) -> UInt32 {
        UInt32(max(0.0, min(Double(UInt32.max - 1), (meters * 100.0).rounded())))
    }

    private static func encodeLegacySpeed(_ speedMS: Double?) -> UInt16 {
        guard let speedMS, speedMS >= 0 else { return UInt16.max }
        return UInt16(max(0.0, min(Double(UInt16.max - 1), (speedMS * 1000.0).rounded())))
    }

    private static func encodeEnhancedSpeed(_ speedMS: Double?) -> UInt32 {
        guard let speedMS, speedMS >= 0 else { return UInt32.max }
        return UInt32(max(0.0, min(Double(UInt32.max - 1), (speedMS * 1000.0).rounded())))
    }

    private static func encodeLegacyAltitude(_ meters: Double) -> UInt16 {
        let scaled = ((meters + 500.0) * 5.0).rounded()
        return UInt16(max(0.0, min(Double(UInt16.max - 1), scaled)))
    }

    private static func encodeEnhancedAltitude(_ meters: Double) -> UInt32 {
        let scaled = ((meters + 500.0) * 5.0).rounded()
        return UInt32(max(0.0, min(Double(UInt32.max - 1), scaled)))
    }

    private static func encodeUInt16Meters(_ meters: Double) -> UInt16 {
        UInt16(max(0.0, min(Double(UInt16.max - 1), meters.rounded())))
    }

    private static func encodeOptionalUInt8(_ value: Double?) -> UInt8 {
        guard let value, value >= 0 else { return UInt8.max }
        return UInt8(max(0.0, min(Double(UInt8.max - 1), value.rounded())))
    }

    private static func encodeOptionalUInt16(_ value: Double?) -> UInt16 {
        guard let value, value >= 0 else { return UInt16.max }
        return UInt16(max(0.0, min(Double(UInt16.max - 1), value.rounded())))
    }

    private static func appendUInt8(_ data: inout Data, _ v: UInt8) {
        data.append(v)
    }

    private static func appendUInt16(_ data: inout Data, _ v: UInt16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendSInt16(_ data: inout Data, _ v: Int16) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }

    private static func appendUInt32(_ data: inout Data, _ v: UInt32) {
        var le = v.littleEndian
        withUnsafeBytes(of: &le) { data.append(contentsOf: $0) }
    }
}
