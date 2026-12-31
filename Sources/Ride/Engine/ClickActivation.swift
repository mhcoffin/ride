import Foundation
import Combine

enum ZwiftProgress: Sendable {
    case opening
    case waiting(ZwiftConnectionLog?)
    case logUnavailable(String)
    case failed(String)
}

@MainActor
protocol ZwiftSession: AnyObject {
    func preflight() -> String?
    func launch()
    func poll() -> ZwiftProgress
    func requestQuit()
    var hasClosed: Bool { get }
    var gameExited: Bool { get }
}

/// One operation per Ride engine, shared across windows. The production timer only
/// drives advance(). Tests supply a clock and an inert session instead.
@MainActor
final class ClickActivation: ObservableObject {
    private static let lastKey = "ride.zwiftClick.lastPair"
    private static let autoKey = "ride.zwiftClick.autoActivate"
    private let defaults: UserDefaults
    private let suspend: (Bool) -> Void
    private let eligible: () -> Bool
    private var attemptedStartup = false
    private var session: ZwiftSession?
    private var timer: Timer?
    private var deadline: ContinuousClock.Instant = .now
    private var settling: (start: ContinuousClock.Instant, log: ZwiftConnectionLog)?
    private var outcome: String?
    private var exitedAt: ContinuousClock.Instant?
    private var logStatus = ""
    private(set) var showInputCheck = false
    @Published private(set) var message = ""
    @Published private(set) var running = false
    @Published private(set) var closing = false
    @Published private(set) var result: String?
    @Published var automatic: Bool {
        didSet { defaults.set(automatic, forKey: Self.autoKey) }
    }

    init(defaults: UserDefaults, eligible: @escaping () -> Bool, suspend: @escaping (Bool) -> Void) {
        self.defaults = defaults
        self.eligible = eligible
        self.suspend = suspend
        automatic = defaults.bool(forKey: Self.autoKey)
    }

    var isPresented: Bool { running || result != nil }
    var canStart: Bool { !running && eligible() }

    func due(at now: Date) -> Bool {
        guard let last = defaults.object(forKey: Self.lastKey) as? Date else { return true }
        let age = now.timeIntervalSince(last)
        return age < 0 || age >= 20 * 3600
    }

    func shouldStartOnLaunch(clicksEnabled: Bool, now: Date = Date()) -> Bool {
        guard !attemptedStartup else { return false }
        attemptedStartup = true
        return clicksEnabled && automatic && due(at: now) && canStart
    }

    func start() {
        begin(MacZwiftSession(), at: .now)
        guard running, timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] timer in
            MainActor.assumeIsolated {
                guard let self else { timer.invalidate(); return }
                self.advance(at: .now, date: Date())
            }
        }
    }

    func begin(_ candidate: ZwiftSession, at now: ContinuousClock.Instant) {
        guard canStart else { return }
        showInputCheck = false
        if let problem = candidate.preflight() {
            result = problem
            return
        }
        result = nil
        logStatus = "Ride couldn’t read Zwift’s current log."
        exitedAt = nil
        running = true
        session = candidate
        deadline = now + .seconds(240)
        message = "Opening Zwift. Choose Let’s Go if prompted, then wake both Clicks on the pairing or home screen."
        suspend(true)
        candidate.launch()
    }

    func advance(at now: ContinuousClock.Instant, date: Date) {
        guard let session else { return }
        if closing {
            // An unowned game can outlive our first quit request. Once it exits,
            // give our own launcher one chance to close too.
            if exitedAt == nil && session.gameExited && !session.hasClosed {
                exitedAt = now
                session.requestQuit()
            }
            if session.hasClosed || now >= deadline { restore() }
            return
        }
        guard now < deadline else {
            finish("Timed out. \(logStatus)", at: now, checkInput: true)
            return
        }
        let progress = session.poll()
        // The launcher can disappear briefly before the game registers.
        exitedAt = session.gameExited ? (exitedAt ?? now) : nil
        switch progress {
        case .opening: break
        case .logUnavailable(let reason):
            settling = nil
            logStatus = reason
            message = "\(reason) Pair both Clicks in Zwift, then quit Zwift to test them in Ride."
        case .failed(let problem):
            finish(problem, at: now)
            return
        case .waiting(let log):
            if let log, log.clicks.count == 2 {
                logStatus = "Ride saw two Clicks but couldn’t finish checking them."
                if let settling, settling.log.started == log.started, settling.log.clicks == log.clicks {
                    if now - settling.start >= .seconds(5) {
                        defaults.set(date, forKey: Self.lastKey)
                        finish("Zwift logged two Clicks.", at: now, checkInput: true)
                        return
                    }
                } else {
                    settling = (now, log)
                    message = "Zwift logged two distinct Clicks. Waiting a few seconds for pairing to finish…"
                }
            } else {
                settling = nil
                if let log {
                    switch log.clicks.count {
                    case 0 where log.sawUnselectedClick:
                        logStatus = "Zwift discovered a Click. No Click connection was confirmed in its log."
                    case 0: logStatus = "No Click connections in Zwift’s log yet."
                    case 1: logStatus = "Zwift’s log shows only one Click."
                    default: logStatus = "Ride found \(log.clicks.count) distinct Clicks in Zwift’s log and expected two."
                    }
                    message = "\(logStatus) Wake both Clicks or check Paired Devices in Zwift."
                } else {
                    logStatus = "No current Zwift log detected."
                    message = "Choose Let’s Go and handle any prompts in Zwift. Wake both Clicks at pairing or home. \(logStatus)"
                }
            }
        }
        // A user can quit the game before the log is flushed. Give the reader
        // a final chance, even when the separate launcher is still running.
        if let exitedAt, !closing {
            let elapsed = now - exitedAt
            if (settling == nil && elapsed >= .seconds(3)) || elapsed >= .seconds(10) {
                finish("Zwift closed. \(logStatus) The automatic schedule is unchanged.", at: now, checkInput: true)
            } else {
                message = "Zwift closed. Checking the final log before reconnecting…"
            }
        }
    }

    func cancel(at now: ContinuousClock.Instant = .now) {
        finish("Activation cancelled. No new connection saved.", at: now)
    }

    func finishManually(at now: ContinuousClock.Instant = .now) {
        finish("\(logStatus) Finished manually. The automatic schedule is unchanged.", at: now, checkInput: true)
    }

    private func finish(_ text: String, at now: ContinuousClock.Instant, checkInput: Bool = false) {
        guard let session, !closing else { return }
        showInputCheck = checkInput
        closing = true
        outcome = text
        message = "Waiting for Zwift to quit. Close it yourself if it stays open."
        deadline = now + .seconds(20)
        session.requestQuit()
        if session.hasClosed { restore() }
    }

    func shutdown() {
        guard running else { return }
        cancel()
        if running { restore() }
    }

    private func restore() {
        timer?.invalidate()
        timer = nil
        var text = outcome ?? ""
        if session?.hasClosed != true { text.append(" Quit Zwift if still open so Ride can reconnect.") }
        session = nil
        settling = nil
        outcome = nil
        suspend(false)
        closing = false
        running = false
        result = text
    }

    func dismissResult() { result = nil }
}
