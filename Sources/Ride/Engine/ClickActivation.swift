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
    private var settling: (start: ContinuousClock.Instant, authAt: ContinuousClock.Instant?, started: Date, targets: [String: Int])?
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
        message = "Opening Zwift. Choose Let’s Go if prompted, then wake your Left Click on the pairing or home screen."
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
            message = "\(reason) Wake your Left Click in Zwift, wait ~25 seconds, then quit Zwift to test both Clicks in Ride."
        case .failed(let problem):
            finish(problem, at: now)
            return
        case .waiting(let log):
            if let log, log.hasActivationTarget {
                let targets = log.targetConnections
                let isLeft = !log.leftClicks.isEmpty
                var current: (start: ContinuousClock.Instant, authAt: ContinuousClock.Instant?, started: Date, targets: [String: Int])
                if let existing = settling, existing.started == log.started, existing.targets == targets {
                    current = existing
                } else {
                    current = (start: now, authAt: nil, started: log.started, targets: targets)
                }
                if current.authAt == nil && log.hasAuthenticatedTarget {
                    current.authAt = now
                }
                settling = current

                let settled: Bool
                if let authAt = current.authAt {
                    logStatus = isLeft
                        ? "Zwift authenticated the Left Click, but didn’t finish settling."
                        : "Zwift authenticated the Clicks, but didn’t finish settling."
                    message = isLeft
                        ? "Zwift authenticated the Left Click. Finishing up…"
                        : "Zwift completed Click authentication. Finishing up…"
                    settled = now - authAt >= .seconds(3)
                } else {
                    logStatus = isLeft
                        ? "Zwift connected to the Left Click, but didn’t finish the handshake wait."
                        : "Ride saw two Clicks, but didn’t finish checking them."
                    message = isLeft
                        ? "Zwift connected to the Left Click. Waiting for the authentication handshake to finish…"
                        : "Zwift logged two distinct Clicks. Waiting for pairing and handshake to finish…"
                    let activeUntil = exitedAt ?? now
                    settled = activeUntil - current.start >= .seconds(25)
                }

                if settled {
                    defaults.set(date, forKey: Self.lastKey)
                    let successText: String
                    if current.authAt != nil {
                        successText = isLeft ? "Zwift authenticated the Left Click." : "Zwift authenticated the Click pair."
                    } else {
                        successText = isLeft ? "Zwift connected to the Left Click." : "Zwift logged two Clicks."
                    }
                    finish(successText, at: now, checkInput: true)
                    return
                }
            } else {
                settling = nil
                if let log {
                    if log.clicks.isEmpty && log.sawUnselectedClick {
                        logStatus = "Zwift discovered a Click. No Click connection was confirmed in its log."
                        message = "\(logStatus) Wake your Left Click or check Paired Devices in Zwift."
                    } else if log.clicks.isEmpty {
                        logStatus = "No Click connections in Zwift’s log yet."
                        message = "\(logStatus) Wake your Left Click or check Paired Devices in Zwift."
                    } else if !log.rightClicks.isEmpty && log.leftClicks.isEmpty {
                        logStatus = "Zwift connected to the Right Click, not the Left Click."
                        message = "\(logStatus) Wake the Left Click or check Paired Devices in Zwift."
                    } else if log.clicks.count == 1 {
                        logStatus = "Zwift’s log shows one Click without a Left/Right ID."
                        message = "\(logStatus) Wake both Clicks or check Paired Devices in Zwift."
                    } else {
                        logStatus = "Ride found \(log.clicks.count) distinct Clicks in Zwift’s log without a Left/Right ID."
                        message = "\(logStatus) Wake your Left Click or check Paired Devices in Zwift."
                    }
                } else {
                    logStatus = "No current Zwift log detected."
                    message = "Choose Let’s Go and handle any prompts in Zwift. Wake your Left Click at pairing or home. \(logStatus)"
                }
            }
        }
        // A user can quit the game before the log is flushed. Give the reader
        // a final chance, even when the separate launcher is still running.
        if let exitedAt, !closing {
            let elapsed = now - exitedAt
            if (settling?.authAt == nil && elapsed >= .seconds(3)) || elapsed >= .seconds(10) {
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
