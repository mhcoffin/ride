import Foundation

/// The observed desktop log identifies Clicks by four hex digits, without a side.
/// Never compare these with CoreBluetooth's UUIDs or combine different sessions.
struct ZwiftConnectionLog: Equatable, Sendable {
    let started: Date
    var clicks: Set<String> = []
    var screen: String?

    var isPairingOrHome: Bool {
        screen == "ZSF_PAIRING_SCREEN" || screen == "ZSF_DROPIN_SCREEN"
    }

    static func read(at url: URL, launched: Date, now: Date, zone: TimeZone = .current) -> Self? {
        // Read only the current file, from its header. Replacing/truncating the file
        // invalidates all previous observations. Ignore the last incomplete line.
        let limit = 8 * 1024 * 1024
        guard let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        var info = stat()
        guard fstat(file.fileDescriptor, &info) == 0, (info.st_mode & S_IFMT) == S_IFREG,
              TimeInterval(info.st_mtimespec.tv_sec) >= floor(launched.timeIntervalSince1970),
              let data = try? file.read(upToCount: limit + 1), data.count <= limit,
              let end = data.lastIndex(of: 10) else { return nil }
        let offset = data.starts(with: [0xEF, 0xBB, 0xBF]) ? 3 : 0
        let text = String(decoding: data[offset..<end], as: UTF8.self)
        var lines = text.split(whereSeparator: \.isNewline).makeIterator()
        guard let first = lines.next(),
              let header = first.wholeMatch(of: #/\[(\d{1,2}:\d\d:\d\d)\] Log Time: (\d{1,2}:\d\d:\d\d) (\d{4}-\d\d-\d\d)\s*/#),
              header.1 == header.2 else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = zone
        formatter.dateFormat = "yyyy-MM-dd H:mm:ss"
        // Strictly after launch, even for a stale log written in the same second.
        guard let start = formatter.date(from: "\(header.3) \(header.2)"),
              start > launched, start <= now else { return nil }
        var result = Self(started: start)
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = zone
        while let line = lines.next() {
            guard line.contains("[ZwiftProtocol]") || line.contains("[GameState]") else { continue }
            guard let time = line.prefixMatch(of: #/\[(\d{1,2}):(\d\d):(\d\d)\] /#),
                  let hour = Int(time.1), let minute = Int(time.2), let second = Int(time.3),
                  hour < 24, minute < 60, second < 60 else { continue }
            // Log stamps are local wall times, including across midnight and DST changes.
            let components = DateComponents(hour: hour, minute: minute, second: second)
            guard let stamp = calendar.nextDate(after: start.addingTimeInterval(-1), matching: components,
                                                matchingPolicy: .strict), stamp <= now else { continue }
            let message = line[time.range.upperBound...]
            if let comms = message.wholeMatch(of: #/(?:INFO LEVEL: )?\[ZwiftProtocol\] Comms established with Zwift Click ([A-Fa-f0-9]{4})\.\s*/#) {
                result.clicks.insert(comms.1.uppercased())
            }
            if let state = message.firstMatch(of: #/\[GameState\] \S+ -> (\S+)/#) {
                result.screen = String(state.1)
            }
        }
        return result
    }
}
