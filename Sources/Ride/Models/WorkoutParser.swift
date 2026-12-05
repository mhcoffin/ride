import Foundation

public enum WorkoutParserError: LocalizedError {
    case unsupportedFormat(String)
    case emptyWorkout
    case invalidData(String)

    public var errorDescription: String? {
        switch self {
        case .unsupportedFormat(let ext):
            return "Unsupported workout file format: .\(ext). Supported formats: .zwo, .mrc, .erg"
        case .emptyWorkout:
            return "No workout intervals found in file."
        case .invalidData(let reason):
            return "Could not parse workout: \(reason)"
        }
    }
}

public enum WorkoutParser {
    public static func parse(url: URL, fallbackFTP: Double = 250) throws -> Workout {
        let data = try Data(contentsOf: url)
        let ext = url.pathExtension.lowercased()
        let defaultName = url.deletingPathExtension().lastPathComponent
        switch ext {
        case "zwo":
            return try parseZWO(data: data, defaultName: defaultName)
        case "mrc":
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
                throw WorkoutParserError.invalidData("Unreadable text encoding")
            }
            return try parseMRCorERG(text: text, isERG: false, defaultName: defaultName, fallbackFTP: fallbackFTP)
        case "erg":
            guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .ascii) else {
                throw WorkoutParserError.invalidData("Unreadable text encoding")
            }
            return try parseMRCorERG(text: text, isERG: true, defaultName: defaultName, fallbackFTP: fallbackFTP)
        default:
            throw WorkoutParserError.unsupportedFormat(ext)
        }
    }

    /// Parses Zwift Workout XML (.zwo) files.
    public static func parseZWO(data: Data, defaultName: String) throws -> Workout {
        let delegate = ZWODelegate(defaultName: defaultName)
        let parser = XMLParser(data: data)
        parser.delegate = delegate
        guard parser.parse() else {
            throw WorkoutParserError.invalidData(parser.parserError?.localizedDescription ?? "Malformed XML")
        }
        guard !delegate.intervals.isEmpty else {
            throw WorkoutParserError.emptyWorkout
        }
        return Workout(
            name: delegate.name.isEmpty ? defaultName : delegate.name,
            subtitle: delegate.descriptionText,
            category: "Imported (.zwo)",
            intervals: delegate.intervals
        )
    }

    /// Parses .mrc (time in minutes, %FTP) or .erg (time in minutes, watts) files.
    public static func parseMRCorERG(
        text: String,
        isERG: Bool,
        defaultName: String,
        fallbackFTP: Double = 250
    ) throws -> Workout {
        var name = defaultName
        var description = ""
        var fileFTP = fallbackFTP
        var inCourseData = false
        var points: [(minutes: Double, value: Double)] = []

        for rawLine in text.components(separatedBy: .newlines) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty { continue }

            let upper = line.uppercased()
            if upper == "[COURSE DATA]" {
                inCourseData = true
                continue
            } else if upper == "[END COURSE DATA]" {
                inCourseData = false
                continue
            } else if line.hasPrefix("[") {
                inCourseData = false
                continue
            }

            if !inCourseData {
                if let eqIdx = line.firstIndex(of: "=") {
                    let key = line[..<eqIdx].trimmingCharacters(in: .whitespaces).uppercased()
                    let val = line[line.index(after: eqIdx)...].trimmingCharacters(in: .whitespaces)
                    switch key {
                    case "FILE NAME":
                        if !val.isEmpty { name = val }
                    case "DESCRIPTION":
                        description = val
                    case "FTP":
                        if let parsed = Double(val), parsed > 50 { fileFTP = parsed }
                    default:
                        break
                    }
                }
            } else {
                let parts = line.split(whereSeparator: { $0 == "\t" || $0 == " " })
                if parts.count >= 2,
                   let minutes = Double(parts[0]),
                   let value = Double(parts[1]) {
                    points.append((minutes, value))
                }
            }
        }

        guard points.count >= 2 else {
            throw WorkoutParserError.emptyWorkout
        }

        var intervals: [WorkoutInterval] = []
        var stepCounter = 1
        for i in 0..<(points.count - 1) {
            let p0 = points[i]
            let p1 = points[i + 1]
            let dtSeconds = (p1.minutes - p0.minutes) * 60.0
            if dtSeconds < 1.0 { continue }

            let f0 = isERG ? (p0.value / max(1, fileFTP)) : (p0.value / 100.0)
            let f1 = isERG ? (p1.value / max(1, fileFTP)) : (p1.value / 100.0)
            let zone = PowerZone.from(ftpFraction: (f0 + f1) * 0.5)
            let label = abs(f1 - f0) > 0.02
                ? "\(zone.label) Ramp \(stepCounter)"
                : "\(zone.label) \(stepCounter)"
            intervals.append(
                WorkoutInterval(
                    name: label,
                    duration: dtSeconds,
                    startPowerFraction: f0,
                    endPowerFraction: f1
                )
            )
            stepCounter += 1
        }

        guard !intervals.isEmpty else {
            throw WorkoutParserError.emptyWorkout
        }

        return Workout(
            name: name,
            subtitle: description.isEmpty ? "Imported structured workout" : description,
            category: isERG ? "Imported (.erg)" : "Imported (.mrc)",
            intervals: intervals
        )
    }
}

private final class ZWODelegate: NSObject, XMLParserDelegate {
    var name: String
    var descriptionText: String = ""
    var intervals: [WorkoutInterval] = []

    private var currentElement: String = ""
    private var textBuffer: String = ""
    private var stepIndex = 1

    init(defaultName: String) {
        self.name = defaultName
    }

    func parser(
        _ parser: XMLParser,
        didStartElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?,
        attributes attributeDict: [String: String] = [:]
    ) {
        currentElement = elementName
        textBuffer = ""

        func dbl(_ key: String) -> Double? { attributeDict[key].flatMap(Double.init) }
        func intVal(_ key: String) -> Int? { attributeDict[key].flatMap(Int.init) }

        switch elementName {
        case "Warmup":
            let dur = dbl("Duration") ?? 300
            let low = dbl("PowerLow") ?? 0.45
            let high = dbl("PowerHigh") ?? 0.75
            intervals.append(WorkoutInterval(name: "Warmup", duration: dur, startPowerFraction: low, endPowerFraction: high, targetCadence: intVal("Cadence")))

        case "Cooldown":
            let dur = dbl("Duration") ?? 300
            let low = dbl("PowerLow") ?? 0.60
            let high = dbl("PowerHigh") ?? 0.40
            intervals.append(WorkoutInterval(name: "Cooldown", duration: dur, startPowerFraction: low, endPowerFraction: high, targetCadence: intVal("Cadence")))

        case "SteadyState":
            let dur = dbl("Duration") ?? 60
            let power = dbl("Power") ?? 0.70
            let zone = PowerZone.from(ftpFraction: power)
            intervals.append(WorkoutInterval(name: "\(zone.label) \(stepIndex)", duration: dur, startPowerFraction: power, targetCadence: intVal("Cadence")))
            stepIndex += 1

        case "Ramp":
            let dur = dbl("Duration") ?? 60
            let low = dbl("PowerLow") ?? 0.60
            let high = dbl("PowerHigh") ?? 0.90
            intervals.append(WorkoutInterval(name: "Ramp \(stepIndex)", duration: dur, startPowerFraction: low, endPowerFraction: high, targetCadence: intVal("Cadence")))
            stepIndex += 1

        case "FreeRide":
            let dur = dbl("Duration") ?? 60
            intervals.append(WorkoutInterval(name: "Free Ride \(stepIndex)", duration: dur, startPowerFraction: 0.65))
            stepIndex += 1

        case "IntervalsT":
            let repeatCount = intVal("Repeat") ?? 1
            let onDur = dbl("OnDuration") ?? 60
            let offDur = dbl("OffDuration") ?? 60
            let onPower = dbl("OnPower") ?? 1.05
            let offPower = dbl("OffPower") ?? 0.50
            let onCad = intVal("Cadence")
            let offCad = intVal("CadenceResting")
            let onZone = PowerZone.from(ftpFraction: onPower)
            for rep in 1...max(1, repeatCount) {
                intervals.append(WorkoutInterval(name: "\(onZone.label) \(rep)/\(repeatCount)", duration: onDur, startPowerFraction: onPower, targetCadence: onCad))
                intervals.append(WorkoutInterval(name: "Recovery \(rep)/\(repeatCount)", duration: offDur, startPowerFraction: offPower, targetCadence: offCad))
            }

        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        textBuffer += string
    }

    func parser(
        _ parser: XMLParser,
        didEndElement elementName: String,
        namespaceURI: String?,
        qualifiedName qName: String?
    ) {
        let trimmed = textBuffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if elementName == "name", !trimmed.isEmpty {
            name = trimmed
        } else if elementName == "description", !trimmed.isEmpty {
            descriptionText = trimmed
        }
        textBuffer = ""
    }
}
