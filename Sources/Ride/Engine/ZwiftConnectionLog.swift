import Foundation

/// Parses Zwift's current session log for fresh Click connections, Left/Right
/// hardware identity (0x0B / Device ID 11 = Left, 0x0A / Device ID 10 = Right),
/// and the ZwiftProtocol authentication response write. Never combine sessions.
struct ZwiftConnectionLog: Equatable, Sendable {
    let started: Date
    var clicks: Set<String> = []
    var leftClicks: Set<String> = []
    var rightClicks: Set<String> = []
    var authenticatedClicks: Set<String> = []
    var clickConnections: [String: Int] = [:]
    var screen: String?
    var sawUnselectedClick = false

    private static let interestingTokens: [String] = [
        "Comms established",
        "[GameState]",
        "Non-Selected: Zwift Click",
        "BLE CONNECTED",
        "Device serial number:",
        "Device name:",
        "Device ID:",
        "Device UID:",
        "Received auth ",
        "Performing characteristic write",
        "has new connection status: disconnected",
        "EndGameSession"
    ]

    var isPairingOrHome: Bool {
        screen == "ZSF_PAIRING_SCREEN" || screen == "ZSF_DROPIN_SCREEN"
    }

    /// Mac Zwift connects only the Left Click (0x0B / Device ID 11) for ZP User Input.
    /// Fall back to requiring two distinct Clicks only when the log omits Left/Right IDs.
    var hasActivationTarget: Bool {
        if !leftClicks.isEmpty { return true }
        return rightClicks.isEmpty && clicks.count == 2
    }

    var targetClicks: Set<String> {
        if !leftClicks.isEmpty { return leftClicks }
        return (rightClicks.isEmpty && clicks.count == 2) ? clicks : []
    }

    /// Connection generation per target Click so a disconnect+reconnect between polls
    /// resets the unauthenticated settle timer.
    var targetConnections: [String: Int] {
        var result: [String: Int] = [:]
        for id in targetClicks {
            result[id] = clickConnections[id] ?? 1
        }
        return result
    }

    var hasAuthenticatedTarget: Bool {
        if !leftClicks.isEmpty {
            return !leftClicks.isDisjoint(with: authenticatedClicks)
        }
        return rightClicks.isEmpty && clicks.count == 2 && clicks.isSubset(of: authenticatedClicks)
    }

    static func inspect(at url: URL, launched: Date, now: Date, zone: TimeZone = .current) -> ZwiftProgress {
        // Read only the current file, from its header. Replacing/truncating the file
        // invalidates all previous observations. Ignore the last incomplete line.
        let limit = 8 * 1024 * 1024
        let file: FileHandle
        do {
            file = try FileHandle(forReadingFrom: url)
        } catch CocoaError.fileNoSuchFile, CocoaError.fileReadNoSuchFile {
            return .logUnavailable("No Log.txt found in Documents/Zwift/Logs.")
        } catch {
            return .logUnavailable("Can’t open Zwift’s log. Check Ride’s Documents Folder access in Privacy & Security → Files and Folders.")
        }
        defer { try? file.close() }
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              TimeInterval(info.st_mtimespec.tv_sec) >= floor(launched.timeIntervalSince1970),
              let data = try? file.read(upToCount: limit + 1),
              let end = data.lastIndex(of: 10) else { return .waiting(nil) }
        guard data.count <= limit else { return .logUnavailable("Zwift’s log is larger than 8 MB.") }
        let offset = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        let text = String(decoding: data[offset..<end], as: UTF8.self)
        // Some logs have a preamble. Never combine records across log headers.
        let lines = text.split(whereSeparator: \.isNewline)
        guard let index = lines.lastIndex(where: { $0.contains("Log Time:") }),
              let header = lines[index].wholeMatch(of: #/\s*\[\s*(\d{1,2}:\d\d:\d\d)\]\s+(?:INFO LEVEL:\s+)?Log Time:\s+(\d{1,2}:\d\d:\d\d)\s+(\d{4}-\d\d-\d\d)\s*/#),
              header.1.drop(while: { $0 == "0" }) == header.2.drop(while: { $0 == "0" }) else {
            return .logUnavailable("Ride couldn’t recognize Zwift’s log header.")
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd H:mm:ss"
        // Strictly after launch, even for a stale log written in the same second.
        guard let start = formatter.date(from: "\(header.3) \(header.2)"),
              start > launched, start <= now else { return .waiting(nil) }
        var result = Self(started: start)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        var state = ParseState()
        for (lineOffset, line) in lines[(index + 1)...].enumerated() {
            guard Self.interestingTokens.contains(where: { line.contains($0) }) else { continue }
            guard let time = line.prefixMatch(of: #/\s*\[\s*(\d{1,2}):(\d\d):(\d\d)\]\s+/#),
                  let hour = Int(time.1), let minute = Int(time.2), let second = Int(time.3),
                  hour < 24, minute < 60, second < 60 else { continue }
            // Log stamps are local wall times, including across midnight and DST changes.
            let components = DateComponents(hour: hour, minute: minute, second: second)
            guard let stamp = calendar.nextDate(after: start.addingTimeInterval(-1), matching: components,
                                                matchingPolicy: .strict), stamp <= now else { continue }
            result.apply(message: line[time.range.upperBound...], at: stamp, lineIndex: lineOffset, state: &state)
        }
        return .waiting(result)
    }

    private struct ParseState {
        var clickUUIDs: [String: String] = [:]
        var knownSides: [String: ClickPod] = [:]
        var connectedLine: [String: Int] = [:]
        var pendingDeviceName: String?
        var pendingDeviceID: Int?
        var authChallenge: (at: Date, line: Int)?
        var authResponse: (at: Date, challengeLine: Int)?
        var shuttingDown = false
    }

    private mutating func recordSide(_ side: ClickPod, for id: String, state: inout ParseState) {
        state.knownSides[id] = side
        guard clicks.contains(id) else { return }
        switch side {
        case .left:
            rightClicks.remove(id)
            leftClicks.insert(id)
        case .right:
            leftClicks.remove(id)
            rightClicks.insert(id)
        }
    }

    private mutating func apply(message: Substring, at stamp: Date, lineIndex: Int, state: inout ParseState) {
        // The Mac pairing screen lists discovered devices before selection.
        // This is useful for troubleshooting but never confirms a connection.
        if message.hasPrefix("Non-Selected: Zwift Click ") {
            sawUnselectedClick = true
            return
        }
        if message.contains("EndGameSession") {
            state.shuttingDown = true
        }
        if let stateChange = message.firstMatch(of: #/\[GameState\] \S+ -> (\S+)/#) {
            screen = String(stateChange.1)
            if isPairingOrHome { state.shuttingDown = false }
            return
        }
        if let ble = message.wholeMatch(of: #/(?:INFO LEVEL:\s+)?\[BLE\]\s+Sending DEVICE - BLE CONNECTED\s+\[\s*UUID:\s*([A-Fa-f0-9-]+)\s*\]\s+Zwift Click\s+([A-Fa-f0-9]{4})\s*/#) {
            state.clickUUIDs[ble.1.uppercased()] = ble.2.uppercased()
            return
        }
        if let comms = message.wholeMatch(of: #/(?:INFO LEVEL:\s+)?(?:\[ZwiftProtocol\]\s+)?Comms established with Zwift Click\s+([A-Fa-f0-9]{4})\.?\s*/#) {
            let id = comms.1.uppercased()
            state.shuttingDown = false
            clicks.insert(id)
            clickConnections[id, default: 0] += 1
            state.connectedLine[id] = lineIndex
            if let side = state.knownSides[id] { recordSide(side, for: id, state: &state) }
            state.pendingDeviceName = nil
            state.pendingDeviceID = nil
            return
        }
        if message.contains("Comms established with ") {
            state.pendingDeviceName = nil
            state.pendingDeviceID = nil
            return
        }
        if let name = message.wholeMatch(of: #/(?:INFO LEVEL:\s+)?\[ZwiftProtocol\]\s+Device name:\s+(.+?)\s*/#) {
            state.pendingDeviceName = String(name.1)
            state.pendingDeviceID = nil
            return
        }
        if let serial = message.wholeMatch(of: #/(?:INFO LEVEL:\s+)?\[ZwiftProtocol\]\s+Device serial number:\s+(0[ABab])-[A-Fa-f0-9]*([A-Fa-f0-9]{4})\s*/#) {
            if state.pendingDeviceName == nil || state.pendingDeviceName == "Zwift Click" {
                let side: ClickPod = serial.1.uppercased() == "0B" ? .left : .right
                recordSide(side, for: serial.2.uppercased(), state: &state)
            }
            return
        }
        if let deviceID = message.wholeMatch(of: #/(?:INFO LEVEL:\s+)?\[ZwiftProtocol\]\s+Device ID:\s+(\d+)\s*/#) {
            if state.pendingDeviceName == "Zwift Click" {
                state.pendingDeviceID = Int(deviceID.1)
            }
            return
        }
        if let uid = message.wholeMatch(of: #/(?:INFO LEVEL:\s+)?\[ZwiftProtocol\]\s+Device UID:\s+[A-Fa-f0-9]*([A-Fa-f0-9]{4})\s*/#) {
            if state.pendingDeviceName == "Zwift Click",
               let raw = state.pendingDeviceID, let byte = UInt8(exactly: raw),
               let side = ClickPod(rawValue: byte) {
                recordSide(side, for: uid.1.uppercased(), state: &state)
            }
            state.pendingDeviceName = nil
            state.pendingDeviceID = nil
            return
        }
        if message.prefixMatch(of: #/(?:DEBUG LEVEL:\s+|INFO LEVEL:\s+)?\[ZwiftProtocol\]\s+Received auth challenge\b/#) != nil {
            state.authChallenge = (at: stamp, line: lineIndex)
            state.authResponse = nil
            return
        }
        if message.prefixMatch(of: #/(?:DEBUG LEVEL:\s+|INFO LEVEL:\s+)?\[ZwiftProtocol\]\s+Received auth response\b/#) != nil {
            if let challenge = state.authChallenge {
                let delta = stamp.timeIntervalSince(challenge.at)
                state.authChallenge = nil
                if delta >= 0 && delta <= 10 {
                    state.authResponse = (at: stamp, challengeLine: challenge.line)
                }
            }
            return
        }
        if let write = message.firstMatch(of: #/Performing characteristic write\s+\[UUID\s*=\s*00000003-19[Cc][Aa]-4651-86[Ee]5-[Ff][Aa]29[Dd][Cc][Dd][Dd]09[Dd]1\]\s+of peripheral\s+\[Addr\s*=\s*([A-Fa-f0-9-]+)\]/#) {
            if let response = state.authResponse {
                let delta = stamp.timeIntervalSince(response.at)
                state.authResponse = nil
                if delta >= 0 && delta <= 2,
                   let click = state.clickUUIDs[write.1.uppercased()],
                   clicks.contains(click),
                   let connectedAt = state.connectedLine[click],
                   response.challengeLine > connectedAt {
                    authenticatedClicks.insert(click)
                }
            }
            return
        }
        if let disconnected = message.wholeMatch(of: #/(?:INFO LEVEL:\s+)?\[Connectivity\]\s+Device:\s+"Zwift Click\s+([A-Fa-f0-9]{4})"\s+has new connection status:\s+disconnected\s*/#) {
            let id = disconnected.1.uppercased()
            if !state.shuttingDown && !authenticatedClicks.contains(id) {
                clicks.remove(id)
                leftClicks.remove(id)
                rightClicks.remove(id)
                state.connectedLine.removeValue(forKey: id)
            }
        }
    }
}
