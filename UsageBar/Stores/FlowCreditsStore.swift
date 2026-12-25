import Foundation
import Observation

/// The Flow balance on the Gemini card. One, because there is one Gemini account per machine
/// (GeminiProvider). Read rarely: Flow's balance moves only when the user makes something there.
@MainActor @Observable
final class FlowCreditsStore {
    private(set) var state: FlowCredits.State = .notConnected {
        didSet { if state != oldValue { save() } }
    }

    /// Between two automatic reads, and the floor for one the user asked for. A little under half
    /// an hour, so the round that falls on it reads instead of the one after.
    static let interval: TimeInterval = 30 * 60 - 15
    static let userInterval: TimeInterval = 60
    /// How long Google is left alone after asking for a pause without naming a time.
    static let throttleHold: TimeInterval = 60 * 60
    /// A saved balance older than this is not shown at launch.
    static let lastReadMaxAge: TimeInterval = 7 * 86_400
    static let lastReadKey = "flowCredits.lastRead"

    private var lastAttempt: Date?
    private var heldUntil: Date?
    private var reading: Task<FlowCredits.Outcome, Never>?
    private var erasing: Task<Void, Never>?
    /// The sign-in window is open.
    private var signingIn = false
    /// Counts sign-ins and sign-outs, so a read that was under way when one happened is dropped.
    private var generation = 0

    private let fetch: @Sendable (_ mayRenew: Bool) async -> FlowCredits.Outcome
    /// True once nothing of the session is left.
    private let clearSession: @MainActor () async -> Bool
    private let closeSignIn: @MainActor () -> Void
    private let defaults: UserDefaults
    private let clock: () -> Date

    init(fetch: @escaping @Sendable (_ mayRenew: Bool) async -> FlowCredits.Outcome,
         clearSession: @escaping @MainActor () async -> Bool,
         closeSignIn: @escaping @MainActor () -> Void = {},
         defaults: UserDefaults = .standard, clock: @escaping () -> Date = Date.init) {
        self.fetch = fetch
        self.clearSession = clearSession
        self.closeSignIn = closeSignIn
        self.defaults = defaults
        self.clock = clock
        guard FlowCreditsFetch.isConnected(defaults) else {
            // Quit halfway through a sign-in or a disconnect: what it left behind goes now.
            if defaults.bool(forKey: FlowCreditsFetch.sessionKey) { erase() }
            return
        }
        if let data = defaults.data(forKey: Self.lastReadKey),
           let last = try? JSONDecoder().decode(LastRead.self, from: data),
           clock().timeIntervalSince(last.readAt) < Self.lastReadMaxAge {
            state = .ready(last.reading, readAt: last.readAt, stale: false)
        } else {
            state = .unavailable
        }
    }

    private struct LastRead: Codable {
        var reading: FlowCredits.Reading
        var readAt: Date
    }

    private func save() {
        switch state {
        case .ready(let reading, let readAt, _):
            if let data = try? JSONEncoder().encode(LastRead(reading: reading, readAt: readAt)) {
                defaults.set(data, forKey: Self.lastReadKey)
            }
        case .notConnected, .needsReconnect: defaults.removeObject(forKey: Self.lastReadKey)
        case .unavailable: break
        }
    }

    func refresh(userInitiated: Bool = false) async {
        guard FlowCreditsFetch.isConnected(defaults), reading == nil else { return }
        let now = clock()
        if let heldUntil, now < heldUntil { return }
        if let lastAttempt, now.timeIntervalSince(lastAttempt) < (userInitiated ? Self.userInterval : Self.interval) { return }
        await read(now: now)
    }

    private func read(now: Date) async {
        lastAttempt = now
        let started = generation
        // A session already known to be over is not worth a page load every half hour.
        let mayRenew = state != .needsReconnect
        let task = Task { [fetch] in await fetch(mayRenew) }
        reading = task
        let outcome = await task.value
        if reading == task { reading = nil }
        guard started == generation else { return }
        if case .throttled(let seconds) = outcome {
            heldUntil = clock().addingTimeInterval(max(seconds ?? Self.throttleHold, Self.interval))
        }
        state = FlowCredits.next(state, outcome, now: clock())
    }

    /// Opens the sign-in, once a session still being deleted is gone.
    func signIn(open: @MainActor () -> Void) async {
        let started = generation
        await erasing?.value
        guard started == generation else { return }
        signingIn = true
        defaults.set(true, forKey: FlowCreditsFetch.sessionKey)
        open()
    }

    /// The sign-in window closed without a working session: a half-finished Google sign-in is not kept.
    func signInAbandoned() async {
        guard signingIn else { return }
        signingIn = false
        if !FlowCreditsFetch.isConnected(defaults) { await erase().value }
    }

    /// The sign-in window saw a working session. One that was abandoned or disconnected meanwhile
    /// does not count, and is deleted.
    func didConnect() async {
        guard signingIn else {
            if !FlowCreditsFetch.isConnected(defaults) { await erase().value }
            return
        }
        signingIn = false
        generation += 1
        let started = generation
        defaults.set(true, forKey: FlowCreditsFetch.connectedKey)
        heldUntil = nil
        state = .unavailable
        reading?.cancel()
        _ = await reading?.value
        guard started == generation else { return }
        await read(now: clock())
    }

    /// Off, and the Google session deleted from this Mac.
    func disconnect() async {
        generation += 1
        signingIn = false
        defaults.set(false, forKey: FlowCreditsFetch.connectedKey)
        state = .notConnected
        lastAttempt = nil
        heldUntil = nil
        closeSignIn()
        await erase().value
    }

    /// Deletes the session after the read under way has ended, so nothing it saves is left over.
    @discardableResult
    private func erase() -> Task<Void, Never> {
        reading?.cancel()
        let task = Task { [reading, erasing] in
            await erasing?.value
            _ = await reading?.value
            // Left standing when the session was not deleted: the next launch tries again (`init`).
            if await clearSession(), !signingIn, !FlowCreditsFetch.isConnected(defaults) {
                defaults.removeObject(forKey: FlowCreditsFetch.sessionKey)
            }
        }
        erasing = task
        return task
    }
}
