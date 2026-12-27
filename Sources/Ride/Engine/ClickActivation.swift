import Foundation
import Combine

enum ZwiftProgress {
    case opening
    case waiting(ZwiftConnectionLog?)
    case failed(String)
}

@MainActor
protocol ZwiftSession: AnyObject {
    func preflight() -> String?
    func launch()
    func poll() -> ZwiftProgress
    func requestQuit()
    var hasClosed: Bool { get }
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
        if let problem = candidate.preflight() {
            result = problem
            return
        }
        result = nil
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
            if session.hasClosed || now >= deadline { restore() }
            return
        }
        guard now < deadline else {
            finish("Timed out without confirming both Clicks. Check pairing in Zwift.", at: now)
            return
        }
        switch session.poll() {
        case .opening: break
        case .failed(let problem): finish(problem, at: now)
        case .waiting(let log):
            guard let log, log.clicks.count == 2 else {
                settling = nil
                if log == nil {
                    message = "Choose Let’s Go and handle any prompts in Zwift. Wake both Clicks at pairing or home. No current log detected yet."
                } else if log?.clicks.count == 1 {
                    message = "One Click connected. Wake the other Click or check Paired Devices in Zwift."
                } else if let log, log.clicks.count > 2 {
                    message = "More than two Clicks detected. Check the pair manually in Zwift."
                } else {
                    message = "Wake both Clicks on Zwift’s pairing or home screen. Stay there until Ride finishes."
                }
                return
            }
            if let settling, settling.log.started == log.started, settling.log.clicks == log.clicks {
                if now - settling.start >= .seconds(5) {
                    defaults.set(date, forKey: Self.lastKey)
                    finish("Zwift logged two Clicks. Check both L and R in Ride and press a button on each.", at: now)
                }
            } else {
                settling = (now, log)
                message = "Zwift logged two distinct Clicks. Waiting a few seconds for pairing to finish…"
            }
        }
    }

    func cancel(at now: ContinuousClock.Instant = .now) {
        finish("Activation cancelled. No new connection saved.", at: now)
    }

    func finishManually(at now: ContinuousClock.Instant = .now) {
        finish("Finished manually. Ride couldn’t verify the pair, so the automatic schedule is unchanged.", at: now)
    }

    private func finish(_ text: String, at now: ContinuousClock.Instant) {
        guard let session, !closing else { return }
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
