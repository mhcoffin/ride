import Foundation

/// The observed desktop log identifies Clicks by four hex digits, without a side.
/// Never compare these with CoreBluetooth's UUIDs or combine different sessions.
struct ZwiftConnectionLog: Equatable, Sendable {
    let started: Date
    var clicks: Set<String> = []
    var screen: String?
    var sawUnselectedClick = false

    var isPairingOrHome: Bool {
        screen == "ZSF_PAIRING_SCREEN" || screen == "ZSF_DROPIN_SCREEN"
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
        for line in lines[(index + 1)...] {
            guard line.contains("Comms established") || line.contains("[GameState]") ||
                    line.contains("Non-Selected: Zwift Click") else { continue }
            guard let time = line.prefixMatch(of: #/\s*\[\s*(\d{1,2}):(\d\d):(\d\d)\]\s+/#),
                  let hour = Int(time.1), let minute = Int(time.2), let second = Int(time.3),
                  hour < 24, minute < 60, second < 60 else { continue }
            // Log stamps are local wall times, including across midnight and DST changes.
            let components = DateComponents(hour: hour, minute: minute, second: second)
            guard let stamp = calendar.nextDate(after: start.addingTimeInterval(-1), matching: components,
                                                matchingPolicy: .strict), stamp <= now else { continue }
            let message = line[time.range.upperBound...]
            // The Mac pairing screen lists discovered devices before selection.
            // This is useful for troubleshooting but never confirms a connection.
            if message.hasPrefix("Non-Selected: Zwift Click ") { result.sawUnselectedClick = true }
            if let comms = message.wholeMatch(of: #/(?:INFO LEVEL:\s+)?(?:\[ZwiftProtocol\]\s+)?Comms established with Zwift Click\s+([A-Fa-f0-9]{4})\.?\s*/#) {
                result.clicks.insert(comms.1.uppercased())
            }
            if let state = message.firstMatch(of: #/\[GameState\] \S+ -> (\S+)/#) {
                result.screen = String(state.1)
            }
        }
        return .waiting(result)
    }
}
