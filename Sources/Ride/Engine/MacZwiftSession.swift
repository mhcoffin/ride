import AppKit
import ApplicationServices
import Security

/// Only Launch Services starts Zwift. We never inspect process arguments or send
/// global input. A game launched separately or reparented too soon is left alone.
@MainActor
final class MacZwiftSession: ZwiftSession {
    private static let launcherID = "com.zwift.ZwiftLauncher"
    private let url = URL(fileURLWithPath: "/Applications/Zwift.app")
    private var launcher: NSRunningApplication?
    // Watching a game exit does not grant permission to quit it.
    private var game: NSRunningApplication?
    private var ownsGame = false
    var gameExited: Bool {
        if let game { return game.isTerminated }
        return launcher?.isTerminated == true && processes.isEmpty
    }
    private var launched: Date?
    private var opening = false
    private var quitting = false
    private var failure: String?
    private var reader: Task<Void, Never>?
    private var button: Task<Bool, Never>?
    private var pressed = false
    private var observation: ZwiftProgress = .opening
    private var safeScreenAt: ContinuousClock.Instant?

    private var processes: [NSRunningApplication] {
        NSWorkspace.shared.runningApplications.filter { app in
            !app.isTerminated && (app.bundleIdentifier == Self.launcherID ||
                Self.isGame(app) || app.executableURL?.lastPathComponent == "ZwiftLauncher-OSX")
        }
    }

    private static func isGame(_ app: NSRunningApplication) -> Bool {
        guard let name = app.executableURL?.lastPathComponent else { return false }
        return ["ZwiftAppMetal", "ZwiftApp", "ZwiftAppSilicon", "Zwift"].contains(name)
    }

    func preflight() -> String? {
        guard processes.isEmpty else { return "Zwift is already open. Quit Zwift and its launcher before activating." }
        guard FileManager.default.fileExists(atPath: url.path) else {
            return "Install the official Zwift app in Applications and pair both Clicks there first."
        }
        return nil
    }

    func launch() {
        Task {
            let verified = await Task.detached { [url] in Self.isOfficialLauncher(url) }.value
            guard !quitting else { return }
            guard verified else {
                failure = "Couldn’t verify the official Zwift launcher in Applications. Open Zwift manually."
                return
            }
            if let problem = preflight() { failure = problem; return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.createsNewApplicationInstance = true
            configuration.promptsUserIfNeeded = false
            opening = true
            let start = Date()
            launched = start
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { [self] app, _ in
                Task { @MainActor in
                    opening = false
                    guard let app, app.bundleIdentifier == Self.launcherID,
                          app.bundleURL?.standardizedFileURL.path == url.standardizedFileURL.path,
                          let date = app.launchDate, date >= start else {
                        failure = "Ride couldn’t identify a new Zwift launcher. If Zwift opened, finish pairing and quit it manually."
                        return
                    }
                    launcher = app
                    if quitting { requestQuit() }
                }
            }
        }
    }

    nonisolated private static func isOfficialLauncher(_ url: URL) -> Bool {
        var code: SecStaticCode?
        var requirement: SecRequirement?
        let rule = #"anchor apple generic and identifier "com.zwift.ZwiftLauncher" and certificate leaf[subject.OU] = "C2GM8Y9VFM""#
        let flags = SecCSFlags()
        guard SecStaticCodeCreateWithPath(url as CFURL, flags, &code) == errSecSuccess, let code,
              SecRequirementCreateWithString(rule as CFString, flags, &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, flags, requirement) == errSecSuccess
    }

    func poll() -> ZwiftProgress {
        if let failure { return .failed(failure) }
        guard let launcher, let launched else { return .opening }
        let apps = processes
        let games = apps.filter(Self.isGame)
        if game == nil, games.count == 1, let observed = games.first {
            game = observed
            ownsGame = !launcher.isTerminated && Self.ownedGame(observed, launcher: launcher)
        }
        if apps.contains(where: { !$0.isEqual(launcher) && !Self.isGame($0) }) ||
            games.count > 1 || (game != nil && games.contains(where: { !$0.isEqual(game) })) {
            return .failed("Another Zwift instance appeared. Finish pairing and quit Zwift manually.")
        }
        if !launcher.isTerminated && launcher.isActive && game == nil && games.isEmpty,
           !pressed && button == nil && AXIsProcessTrusted() {
            let task = Task.detached { ZwiftLauncherButton.press(in: launcher) }
            button = task
            Task {
                pressed = await task.value
                button = nil
            }
        }
        if reader == nil {
            let log = URL.documentsDirectory.appending(path: "Zwift/Logs/Log.txt")
            reader = Task {
                let sampleTime = ContinuousClock.now
                let current = await Task.detached {
                    ZwiftConnectionLog.inspect(at: log, launched: launched, now: Date())
                }.value
                guard !quitting else { return }
                safeScreenAt = nil
                if ContinuousClock.now - sampleTime < .seconds(3) {
                    if case .waiting(let sample) = current, sample?.isPairingOrHome == true {
                        safeScreenAt = sampleTime
                    }
                    observation = current
                }
                reader = nil
            }
        }
        // Consume each sample once. An unanswered Documents permission prompt
        // must not advance pairing or prevent cancellation and timeout.
        defer { observation = .opening }
        return observation
    }

    private static func ownedGame(_ app: NSRunningApplication, launcher: NSRunningApplication) -> Bool {
        guard isGame(app), let path = app.executableURL else { return false }
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(app.processIdentifier, PROC_PIDTBSDINFO, 0, &info, size) == size else { return false }
        return ownsChild(path: path, parent: info.pbi_ppid, launcher: launcher.processIdentifier)
    }

    static func ownsChild(path: URL, parent: UInt32, launcher: pid_t) -> Bool {
        let directory = URL.applicationSupportDirectory.appending(path: "Zwift", directoryHint: .isDirectory)
        return launcher > 0 && parent == launcher &&
            path.deletingLastPathComponent().standardizedFileURL.path == directory.standardizedFileURL.path
    }

    func requestQuit() {
        quitting = true
        button?.cancel()
        reader?.cancel()
        guard let launcher else { return }
        let games = processes.filter(Self.isGame)
        if let game, !game.isTerminated {
            guard ownsGame, games.count == 1, games[0].isEqual(game),
                  let safeScreenAt, ContinuousClock.now - safeScreenAt < .seconds(3) else { return }
            _ = game.terminate()
        } else if !games.isEmpty {
            return
        }
        if !launcher.isTerminated { _ = launcher.terminate() }
    }

    var hasClosed: Bool {
        !opening && (launcher == nil || (processes.isEmpty && launcher?.isTerminated == true &&
            (game?.isTerminated ?? true)))
    }
}

enum ZwiftLauncherButton {
    static func matches(_ title: String) -> Bool {
        title.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "’", with: "'").lowercased() == "let's go"
    }

    /// Look only at roles, button labels and enabled state in the launcher's
    /// focused window. Bound the search and fail closed on ambiguity.
    static func press(in launcher: NSRunningApplication) -> Bool {
        func attribute(_ element: AXUIElement, _ name: CFString) -> CFTypeRef? {
            var result: CFTypeRef?
            guard !Task.isCancelled,
                  AXUIElementCopyAttributeValue(element, name, &result) == .success else { return nil }
            return result
        }
        func isGoButton(_ element: AXUIElement) -> Bool {
            let title = attribute(element, kAXTitleAttribute as CFString) as? String
            let label = title?.isEmpty == false ? title : attribute(element, kAXDescriptionAttribute as CFString) as? String
            return label.map(matches) == true && attribute(element, kAXEnabledAttribute as CFString) as? Bool == true
        }
        let app = AXUIElementCreateApplication(launcher.processIdentifier)
        AXUIElementSetMessagingTimeout(app, 0.2)
        guard let focused = attribute(app, kAXFocusedWindowAttribute as CFString),
              CFGetTypeID(focused) == AXUIElementGetTypeID() else { return false }
        var stack = [focused as! AXUIElement]
        var candidate: AXUIElement?
        let deadline = ContinuousClock.now + .seconds(1)
        for _ in 0..<150 {
            guard !Task.isCancelled, ContinuousClock.now < deadline else { return false }
            guard let element = stack.popLast() else { break }
            guard let role = attribute(element, kAXRoleAttribute as CFString) as? String else { return false }
            if role == kAXButtonRole {
                if isGoButton(element) {
                    guard candidate == nil else { return false }
                    candidate = element
                }
            } else if let children = attribute(element, kAXChildrenAttribute as CFString) as? [AXUIElement] {
                stack.append(contentsOf: children)
            }
        }
        guard stack.isEmpty, let candidate, !Task.isCancelled, !launcher.isTerminated, launcher.isActive,
              let current = attribute(app, kAXFocusedWindowAttribute as CFString), CFEqual(focused, current),
              isGoButton(candidate), !Task.isCancelled else { return false }
        _ = AXUIElementPerformAction(candidate, kAXPressAction as CFString)
        return true
    }
}
