import Foundation

public enum ShorthandParserError: LocalizedError {
    case emptyInput
    case invalidLine(Int, String)
    case invalidTrainerRoadPayload(String)

    public var errorDescription: String? {
        switch self {
        case .emptyInput:
            return "Enter at least one interval (for example: 10m 50-75% or 3x (10m 90%, 3m 45%))."
        case .invalidLine(let line, let text):
            return "Could not parse line \(line): \"\(text)\""
        case .invalidTrainerRoadPayload(let msg):
            return "Could not read TrainerRoad workout data: \(msg)"
        }
    }
}

public enum WorkoutShorthandParser {
    // MARK: - 1. Quick-Text Interval Shorthand

    /// Parses forgiving interval shorthand such as:
    ///   Warmup: 10m 50-75%
    ///   3x (10m 90%, 3m 45%)
    ///   6x (2m 118% @96rpm, 2:30 42%)
    ///   5m 220w
    ///   Cooldown: 5m 55-40%
    public static func parseShorthand(
        _ input: String,
        name: String = "Quick Workout",
        ftp: Double = 260
    ) throws -> Workout {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ShorthandParserError.emptyInput }

        // If the user pasted raw JSON (e.g. from TrainerRoad), parse it directly!
        if trimmed.hasPrefix("{") {
            return try parseTrainerRoadJSON(Data(trimmed.utf8))
        }

        var intervals: [WorkoutInterval] = []
        let lines = trimmed.components(separatedBy: .newlines)

        for (lineIdx, rawLine) in lines.enumerated() {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            if line.isEmpty || line.hasPrefix("#") || line.hasPrefix("//") { continue }
            // Strip inline comments
            if let hashRange = line.range(of: "//") {
                line = String(line[..<hashRange.lowerBound]).trimmingCharacters(in: .whitespaces)
            }
            if line.isEmpty { continue }

            // Check repeat block: e.g., "3x (10m 90%, 3m 45%)" or "4 x [2m 115%, 2m 45%]"
            if let repeatMatch = matchRepeatBlock(line) {
                let count = max(1, min(50, repeatMatch.count))
                let parts = repeatMatch.body
                    .split(whereSeparator: { $0 == "," || $0 == ";" })
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                guard !parts.isEmpty else {
                    throw ShorthandParserError.invalidLine(lineIdx + 1, rawLine)
                }
                for rep in 1...count {
                    for part in parts {
                        guard var step = parseSingleStep(part, ftp: ftp) else {
                            throw ShorthandParserError.invalidLine(lineIdx + 1, rawLine)
                        }
                        if count > 1 {
                            step.name = "\(step.name) \(rep)/\(count)"
                        }
                        intervals.append(step)
                    }
                }
            } else {
                // Allow comma-separated steps on one line too
                let parts = line
                    .split(whereSeparator: { $0 == "," || $0 == ";" })
                    .map { String($0).trimmingCharacters(in: .whitespaces) }
                    .filter { !$0.isEmpty }
                for part in parts {
                    guard let step = parseSingleStep(part, ftp: ftp) else {
                        throw ShorthandParserError.invalidLine(lineIdx + 1, rawLine)
                    }
                    intervals.append(step)
                }
            }
        }

        guard !intervals.isEmpty else { throw ShorthandParserError.emptyInput }

        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return Workout(
            name: cleanName.isEmpty ? "Quick Workout" : cleanName,
            subtitle: "Created from Quick-Text Shorthand",
            category: "Quick Entry",
            intervals: intervals
        )
    }

    private static func matchRepeatBlock(_ line: String) -> (count: Int, body: String)? {
        // Matches: 3x (...) or 3 x [...] or 3*(...)
        let pattern = #"^(\d+)\s*[xX\*]\s*[\(\[](.+)[\)\]]$"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: line, range: NSRange(line.startIndex..., in: line)),
              match.numberOfRanges == 3,
              let r1 = Range(match.range(at: 1), in: line),
              let r2 = Range(match.range(at: 2), in: line),
              let count = Int(line[r1]) else {
            return nil
        }
        return (count, String(line[r2]))
    }

    private static func parseSingleStep(_ raw: String, ftp: Double) -> WorkoutInterval? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var customName: String?

        // Optional leading label: "Warmup: 10m 50-75%"
        // Make sure colon isn't part of mm:ss duration (e.g. "2:30 105%")
        if let colonIdx = text.firstIndex(of: ":") {
            let prefix = String(text[..<colonIdx]).trimmingCharacters(in: .whitespaces)
            if !prefix.isEmpty && Int(prefix) == nil {
                customName = prefix
                text = String(text[text.index(after: colonIdx)...]).trimmingCharacters(in: .whitespaces)
            }
        }

        // Optional cadence token: @95 or @95rpm
        var cadence: Int?
        if let cadRegex = try? NSRegularExpression(pattern: #"@(\d{2,3})(?:rpm)?"#, options: [.caseInsensitive]),
           let m = cadRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
           let rVal = Range(m.range(at: 1), in: text),
           let fullR = Range(m.range, in: text) {
            cadence = Int(text[rVal])
            text.removeSubrange(fullR)
            text = text.trimmingCharacters(in: .whitespaces)
        }

        let tokens = text.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard tokens.count >= 2 else { return nil }

        // Parse duration (token 0) and power (token 1) — or vice versa if user wrote "90% 10m"
        let duration: TimeInterval
        let powerRange: (Double, Double)

        if let d = parseDuration(tokens[0]), let p = parsePower(tokens[1], ftp: ftp) {
            duration = d
            powerRange = p
        } else if let p = parsePower(tokens[0], ftp: ftp), let d = parseDuration(tokens[1]) {
            duration = d
            powerRange = p
        } else {
            return nil
        }

        // Optional trailing label words
        if customName == nil && tokens.count > 2 {
            customName = tokens[2...].joined(separator: " ")
        }

        let avgP = (powerRange.0 + powerRange.1) * 0.5
        let zone = PowerZone.from(ftpFraction: avgP)
        let defaultLabel: String
        if abs(powerRange.1 - powerRange.0) > 0.03 {
            defaultLabel = powerRange.1 > powerRange.0 ? "Warmup Ramp" : "Cooldown Ramp"
        } else {
            defaultLabel = zone.label
        }

        return WorkoutInterval(
            name: customName ?? defaultLabel,
            duration: duration,
            startPowerFraction: powerRange.0,
            endPowerFraction: powerRange.1,
            targetCadence: cadence
        )
    }

    private static func parseDuration(_ token: String) -> TimeInterval? {
        let lower = token.lowercased()

        // mm:ss format (e.g., 2:30)
        if lower.contains(":") {
            let parts = lower.split(separator: ":")
            if parts.count == 2, let m = Double(parts[0]), let s = Double(parts[1]) {
                return max(1, m * 60.0 + s)
            }
            return nil
        }

        // Combined 1m30s format
        if let regex = try? NSRegularExpression(pattern: #"^(\d+(?:\.\d+)?)m(\d+(?:\.\d+)?)s$"#),
           let m = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
           let r1 = Range(m.range(at: 1), in: lower),
           let r2 = Range(m.range(at: 2), in: lower),
           let mins = Double(lower[r1]),
           let secs = Double(lower[r2]) {
            return max(1, mins * 60.0 + secs)
        }

        if lower.hasSuffix("min") {
            return Double(lower.dropLast(3)).map { max(1, $0 * 60.0) }
        }
        if lower.hasSuffix("m") {
            return Double(lower.dropLast(1)).map { max(1, $0 * 60.0) }
        }
        if lower.hasSuffix("sec") {
            return Double(lower.dropLast(3)).map { max(1, $0) }
        }
        if lower.hasSuffix("s") {
            return Double(lower.dropLast(1)).map { max(1, $0) }
        }
        if lower.hasSuffix("h") {
            return Double(lower.dropLast(1)).map { max(1, $0 * 3600.0) }
        }
        return nil
    }

    private static func parsePower(_ token: String, ftp: Double) -> (Double, Double)? {
        let lower = token.lowercased().replacingOccurrences(of: "ftp", with: "")
        let isWatts = lower.hasSuffix("w")
        let isPercent = lower.hasSuffix("%")
        let cleaned = lower.trimmingCharacters(in: CharacterSet(charactersIn: "%w"))

        let parts = cleaned.split(separator: "-").map(String.init)
        guard parts.count == 1 || parts.count == 2 else { return nil }

        func toFraction(_ str: String) -> Double? {
            guard let v = Double(str), v > 0 else { return nil }
            if isWatts {
                return v / max(50, ftp)
            }
            if isPercent || v > 3.0 {
                return v / 100.0
            }
            return v
        }

        if parts.count == 1, let p = toFraction(parts[0]) {
            return (p, p)
        }
        if parts.count == 2, let p0 = toFraction(parts[0]), let p1 = toFraction(parts[1]) {
            return (p0, p1)
        }
        return nil
    }

    // MARK: - 2. TrainerRoad JSON & Bookmarklet Payload Parser

    public struct TrainerRoadCaptureResult: Sendable {
        public let workout: Workout
        public let memberFTP: Double?

        public init(workout: Workout, memberFTP: Double?) {
            self.workout = workout
            self.memberFTP = memberFTP
        }
    }

    /// Parses TrainerRoad's `/api/workoutdetails/{id}` JSON response
    /// OR Ride's compact bookmarklet JSON format, returning just the Workout.
    public static func parseTrainerRoadJSON(_ data: Data) throws -> Workout {
        try parseTrainerRoadCapture(data).workout
    }

    /// Parses TrainerRoad's `/api/workoutdetails/{id}` JSON response
    /// OR Ride's compact bookmarklet JSON format, returning both the Workout and optional MemberFtp.
    public static func parseTrainerRoadCapture(_ data: Data) throws -> TrainerRoadCaptureResult {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ShorthandParserError.invalidTrainerRoadPayload("Not valid JSON.")
        }

        // Case A: Compact Ride bookmarklet format { "name": "...", "subtitle": "...", "ftp": 129, "intervals": [...] }
        if let compactIntervals = root["intervals"] as? [[String: Any]] {
            let name = (root["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "TrainerRoad Workout"
            let subtitle = (root["subtitle"] as? String) ?? "Captured from TrainerRoad"
            let rawFTP = numberValue(root["ftp"]) ?? numberValue(root["memberFtp"]) ?? numberValue(root["MemberFtp"])
            let memberFTP = rawFTP.flatMap { ($0 >= 50 && $0 <= 600) ? $0.rounded() : nil }
            var list: [WorkoutInterval] = []
            for item in compactIntervals {
                let dur = numberValue(item["duration"]) ?? 0
                guard dur >= 1 else { continue }
                let sp = normalizePowerPercent(numberValue(item["startPower"]) ?? numberValue(item["power"]) ?? 65)
                let ep = normalizePowerPercent(numberValue(item["endPower"]) ?? (sp * 100.0))
                let stepName = (item["name"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                    ?? PowerZone.from(ftpFraction: (sp + ep) * 0.5).label
                list.append(WorkoutInterval(name: stepName, duration: dur, startPowerFraction: sp, endPowerFraction: ep))
            }
            guard !list.isEmpty else {
                throw ShorthandParserError.invalidTrainerRoadPayload("No intervals found.")
            }
            let workout = Workout(name: name, subtitle: subtitle, category: "TrainerRoad", intervals: list)
            return TrainerRoadCaptureResult(workout: workout, memberFTP: memberFTP)
        }

        // Case B: Native TrainerRoad API response { "Workout": { "Details": ..., "IntervalData": [...], "WorkoutData": [...] } }
        let workoutObj = (root["Workout"] as? [String: Any])
            ?? (root["workout"] as? [String: Any])
            ?? root

        let details = (workoutObj["Details"] as? [String: Any])
            ?? (workoutObj["details"] as? [String: Any])
            ?? (root["Details"] as? [String: Any])
            ?? (root["details"] as? [String: Any])
            ?? [:]

        let workoutName = firstNonEmptyString([
            details["WorkoutName"],
            details["workoutName"],
            details["Name"],
            details["name"],
            workoutObj["WorkoutName"],
            workoutObj["workoutName"],
            workoutObj["Name"],
            workoutObj["name"],
            root["WorkoutName"],
            root["name"],
            root["__ridePageTitle"]
        ]) ?? "TrainerRoad Workout"

        let rawDesc = firstNonEmptyString([
            details["WorkoutDescription"],
            details["workoutDescription"],
            details["GoalDescription"],
            workoutObj["Description"]
        ]) ?? ""
        let cleanDesc = stripHTML(rawDesc)

        let intervalArray = (workoutObj["IntervalData"] as? [[String: Any]])
            ?? (workoutObj["intervalData"] as? [[String: Any]])
            ?? (root["IntervalData"] as? [[String: Any]])
            ?? (root["intervalData"] as? [[String: Any]])
            ?? []

        let workoutDataArray = (workoutObj["WorkoutData"] as? [[String: Any]])
            ?? (workoutObj["workoutData"] as? [[String: Any]])
            ?? (root["WorkoutData"] as? [[String: Any]])
            ?? (root["workoutData"] as? [[String: Any]])
            ?? []

        // Extract named time ranges from IntervalData (used both for naming WorkoutData steps and as fallback)
        var namedRanges: [(start: Double, end: Double, name: String)] = []
        var intervalDataSteps: [WorkoutInterval] = []
        var intervalDataHadExplicitPower = false

        for item in intervalArray {
            let rawName = (item["Name"] as? String) ?? (item["name"] as? String) ?? ""
            if rawName.caseInsensitiveCompare("Workout") == .orderedSame {
                continue
            }
            let start = numberValue(item["Start"]) ?? numberValue(item["start"]) ?? 0
            let end = numberValue(item["End"]) ?? numberValue(item["end"]) ?? 0
            let dur = end - start
            guard dur >= 1 else { continue }

            let cleanStepName = (rawName.isEmpty || rawName.caseInsensitiveCompare("Fake") == .orderedSame) ? "" : rawName
            if !cleanStepName.isEmpty {
                namedRanges.append((start, end, cleanStepName))
            }

            let explicitStart = numberValue(item["StartTargetPowerPercent"])
                ?? numberValue(item["startTargetPowerPercent"])
                ?? numberValue(item["TargetPowerPercent"])
                ?? numberValue(item["targetPowerPercent"])
                ?? numberValue(item["FtpPercent"])
                ?? numberValue(item["ftpPercent"])
                ?? firstNumberFromArray(item["StartTarget"])
                ?? firstNumberFromArray(item["startTarget"])

            if let sVal = explicitStart {
                intervalDataHadExplicitPower = true
                let eVal = numberValue(item["EndTargetPowerPercent"])
                    ?? numberValue(item["endTargetPowerPercent"])
                    ?? lastNumberFromArray(item["EndTarget"])
                    ?? sVal
                let sp = normalizePowerPercent(sVal)
                let ep = normalizePowerPercent(eVal)
                let zone = PowerZone.from(ftpFraction: (sp + ep) * 0.5)
                intervalDataSteps.append(
                    WorkoutInterval(
                        name: cleanStepName.isEmpty ? zone.label : cleanStepName,
                        duration: dur,
                        startPowerFraction: sp,
                        endPowerFraction: ep
                    )
                )
            }
        }

        // Preferred source when available: WorkoutData (exact per-second FtpPercent curve, including ramps!)
        var parsedIntervals: [WorkoutInterval] = []
        if workoutDataArray.count >= 2 {
            parsedIntervals = coalesceWorkoutDataSeries(workoutDataArray, namedRanges: namedRanges)
        }

        // Otherwise use IntervalData if it contained explicit power targets
        if parsedIntervals.isEmpty && intervalDataHadExplicitPower {
            parsedIntervals = intervalDataSteps
        }

        guard !parsedIntervals.isEmpty else {
            throw ShorthandParserError.invalidTrainerRoadPayload("No power target data found in WorkoutData or IntervalData.")
        }

        let rawFTP = numberValue(details["MemberFtp"])
            ?? numberValue(details["memberFtp"])
            ?? numberValue(workoutObj["MemberFtp"])
            ?? numberValue(workoutObj["memberFtp"])
            ?? numberValue(root["MemberFtp"])
            ?? numberValue(root["memberFtp"])
        let memberFTP = rawFTP.flatMap { ($0 >= 50 && $0 <= 600) ? $0.rounded() : nil }

        let workout = Workout(
            name: workoutName,
            subtitle: cleanDesc.isEmpty ? "Captured from TrainerRoad" : cleanDesc,
            category: "TrainerRoad",
            intervals: parsedIntervals
        )
        return TrainerRoadCaptureResult(workout: workout, memberFTP: memberFTP)
    }

    /// Decodes a `ride://import?data=<base64url-json>` URL opened from a browser bookmarklet.
    public static func parseRideImportURL(_ url: URL) throws -> Workout {
        try parseRideImportCapture(url).workout
    }

    /// Decodes a `ride://import?data=<base64url-json>` URL returning both the workout and optional FTP.
    public static func parseRideImportCapture(_ url: URL) throws -> TrainerRoadCaptureResult {
        guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let dataParam = components.queryItems?.first(where: { $0.name == "data" })?.value else {
            throw ShorthandParserError.invalidTrainerRoadPayload("Missing data parameter in ride:// URL.")
        }
        var b64 = dataParam
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let rem = b64.count % 4
        if rem > 0 { b64 += String(repeating: "=", count: 4 - rem) }
        guard let decoded = Data(base64Encoded: b64) else {
            throw ShorthandParserError.invalidTrainerRoadPayload("Invalid base64 payload.")
        }
        return try parseTrainerRoadCapture(decoded)
    }

    /// Converts TrainerRoad's `WorkoutData` time-series (`Tick` in s or `Seconds` in ms/s, `FtpPercent`)
    /// into exact steady-state and ramp intervals using slope-change detection.
    private static func coalesceWorkoutDataSeries(
        _ series: [[String: Any]],
        namedRanges: [(start: Double, end: Double, name: String)] = []
    ) -> [WorkoutInterval] {
        var rawPts: [(t: Double, p: Double)] = []
        rawPts.reserveCapacity(series.count)
        for item in series {
            guard let rawT = numberValue(item["Tick"])
                    ?? numberValue(item["tick"])
                    ?? numberValue(item["Seconds"])
                    ?? numberValue(item["seconds"])
                    ?? numberValue(item["Time"])
                    ?? numberValue(item["time"]),
                  let rawP = numberValue(item["FtpPercent"])
                    ?? numberValue(item["ftpPercent"])
                    ?? numberValue(item["PowerPercent"])
                    ?? numberValue(item["powerPercent"]) else {
                continue
            }
            rawPts.append((rawT, normalizePowerPercent(rawP)))
        }
        guard rawPts.count >= 2 else { return [] }

        // Auto-detect milliseconds vs seconds cleanly (`Tick` is seconds; legacy `Seconds` was ms).
        let isMilliseconds: Bool = {
            let firstDt = rawPts[1].t - rawPts[0].t
            if firstDt >= 500 { return true }
            if let last = rawPts.last?.t, last > 86_400 { return true }
            return false
        }()
        let timeScale: Double = isMilliseconds ? 0.001 : 1.0

        let pts: [(t: Double, p: Double)] = rawPts.map { ($0.t * timeScale, $0.p) }

        // Compute forward slope (%FTP / sec) between consecutive points
        var slopes = [Double](repeating: 0, count: pts.count)
        for i in 0..<(pts.count - 1) {
            let dt = max(1e-6, pts[i + 1].t - pts[i].t)
            slopes[i] = (pts[i + 1].p - pts[i].p) / dt
        }
        slopes[pts.count - 1] = slopes[pts.count - 2]

        func slopeChanged(at i: Int) -> Bool {
            guard i > 0 && i < slopes.count else { return false }
            return abs(slopes[i] - slopes[i - 1]) >= 1e-4
        }

        func intervalName(start: Double, end: Double, zone: PowerZone) -> String {
            let mid = (start + end) * 0.5
            if let match = namedRanges.first(where: { mid >= $0.start && mid <= $0.end }) {
                return match.name
            }
            return zone.label
        }

        var result: [WorkoutInterval] = []
        var startIdx = 0

        for i in 1..<pts.count {
            let isLast = (i == pts.count - 1)
            let boundary = isLast || (slopeChanged(at: i) && !slopeChanged(at: i + 1))

            if boundary {
                let t0 = pts[startIdx].t
                let t1 = pts[i].t
                let dur = t1 - t0
                if dur >= 1.0 {
                    let startP = pts[startIdx].p
                    // Infer ending power from the interval's true slope before any step discontinuity
                    let inferredEndP = startP + dur * slopes[startIdx]
                    // Round to nearest 0.5% FTP to avoid floating noise
                    let cleanStartP = (startP * 200.0).rounded() / 200.0
                    let cleanEndP = (max(0.25, inferredEndP) * 200.0).rounded() / 200.0
                    let zone = PowerZone.from(ftpFraction: (cleanStartP + cleanEndP) * 0.5)
                    let name = intervalName(start: t0, end: t1, zone: zone)
                    result.append(WorkoutInterval(
                        name: name,
                        duration: dur.rounded(),
                        startPowerFraction: cleanStartP,
                        endPowerFraction: cleanEndP
                    ))
                }
                startIdx = i
            }
        }

        return result
    }

    private static func firstNonEmptyString(_ candidates: [Any?]) -> String? {
        for c in candidates {
            if let s = c as? String {
                let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { return t }
            }
        }
        return nil
    }

    private static func normalizePowerPercent(_ val: Double) -> Double {
        return val > 3.0 ? val / 100.0 : val
    }

    private static func numberValue(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let i = any as? Int { return Double(i) }
        if let n = any as? NSNumber { return n.doubleValue }
        if let s = any as? String { return Double(s) }
        return nil
    }

    private static func firstNumberFromArray(_ any: Any?) -> Double? {
        guard let arr = any as? [Any], let first = arr.first else { return nil }
        return numberValue(first)
    }

    private static func lastNumberFromArray(_ any: Any?) -> Double? {
        guard let arr = any as? [Any], let last = arr.last else { return nil }
        return numberValue(last)
    }

    private static func stripHTML(_ html: String) -> String {
        html
            .replacingOccurrences(of: "<[^>]+>", with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
