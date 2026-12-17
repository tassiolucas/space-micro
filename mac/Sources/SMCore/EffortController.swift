import Foundation

/// Where an observed level came from. Accessibility reads what Cursor's UI shows right now;
/// the database mirror can lag or describe another composer, so it is low-confidence.
public enum ObservationSource: String, Equatable, Sendable {
    case accessibility = "ax"
    case database = "db"
}

/// Step-and-observe controller for the effort parameter of the model Cursor is using.
///
/// Cursor can only cycle the parameter forward (and wraps), and acknowledged presses are not the
/// same as effective presses, so nothing is ever counted as applied. The knob moves a *target*
/// (one level per detent, clamped, never wrapping) and the controller works from the latest
/// *observed* level:
///
/// - once the knob rested for `coalesceMs`: observed == target ends the run; otherwise it asks for
///   a direct selection (once per target, at most `maxDirectAttempts` per run: a knob turned again while a
///   direct selection runs gets its own instead of falling to presses) and then for ONE press at a time;
/// - after a press (or a direct selection) it waits until the observed value CHANGES, up to a
///   timeout, then decides again from what it sees: a lost press is retried, a double-effect press
///   is corrected, nothing stays offset;
/// - blind stop: after `blindStopPresses` consecutive presses without any observed change the run
///   stops and the observed level is adopted (a label that cannot be read must never make the
///   controller keep pressing);
/// - at most `2 x levels` presses per run, then the observed level is adopted and the run ends;
/// - new detents only move the target. The database is low confidence and NEVER drives presses one at
///   a time: with only the database to observe, the forward distance is computed once and sent as a
///   single unverified burst (`.blind`), and a stale database reading is ignored right after a run.
///
/// Levels are 0-based indices into the parameter values; `unset` (-1) means Cursor has no stored
/// value (its next press goes to the first level). Pure logic: all time comes in as `now` (ms).
public struct EffortController: Equatable, Sendable {
    public static let unset = -1
    public static let coalesceMs: Int64 = 80
    public static let axChangeTimeoutMs: Int64 = 400
    /// Consecutive presses without an observed change before the run stops (blind stop).
    public static let blindStopPresses = 2
    /// The bar's effort is published after two agreeing reads, ~150 ms after the picker closed.
    public static let axDirectTimeoutMs: Int64 = 700
    public static let maxDirectAttempts = 2
    public static let dbDirectTimeoutMs: Int64 = 2500
    public static let dbQuietMs: Int64 = 1500
    public static let unknownTimeoutMs: Int64 = 2500

    public enum Detent: Equatable, Sendable {
        case unsupported
        /// Already at the first/last level: the turn changes nothing.
        case atEdge
        /// The current level is unknown: it must be read first; the turn is remembered.
        case needsReading
        case moved(Int)
    }

    public enum Observation: Equatable, Sendable {
        case unreadable
        case unchanged
        /// The first reading arrived, or Cursor changed on its own (by hand, late press, ...).
        case adopted(Int)
        /// An awaited press or direct selection had an effect.
        case changed(from: Int, to: Int, latencyMs: Int64)
    }

    public enum Action: Equatable, Sendable {
        case none
        /// The level is unknown: read it now.
        case read
        /// Send ONE forward cycle, then call `pressSent` (or `pressFailed`).
        case press
        /// Try selecting this level directly, then call `directSent` or `directFailed`.
        case direct(Int)
        /// The run ended on the target.
        case finished(level: Int, unverified: Bool)
        /// Too many presses without reaching the target: this observed level is adopted.
        case gaveUp(level: Int)
        /// Only the database is available: send exactly `count` forward cycles once, then call
        /// `blindSent`. Nothing is verified and nothing is retried.
        case blind(count: Int)
        /// `blindStopPresses` presses in a row changed nothing: stopped, this observed level adopted.
        case blindStop(level: Int)
    }

    public enum Tick: Equatable, Sendable { case none, unknownGaveUp }

    private enum Wait: Equatable, Sendable { case press, direct }
    private struct Awaiting: Equatable, Sendable {
        var kind: Wait
        var baseline: Int
        var at: Int64
    }

    public private(set) var levels: Int
    /// The latest observed level: nil = unknown, `unset` = no stored value.
    public private(set) var observed: Int?
    public private(set) var source = ObservationSource.accessibility
    /// Where the knob wants to be; nil when idle.
    public private(set) var target: Int?
    /// Presses sent in the current run (never counted as applied).
    public private(set) var presses = 0
    /// The caller may ask the controller for a direct selection.
    public var directAllowed = false
    /// The target a direct selection was last tried for in this run, and how many were tried.
    private var directTarget: Int?
    private var directAttempts = 0
    private var awaiting: Awaiting?
    private var pendingSteps = 0
    private var noChangeStreak = 0
    private var lastDetentAt: Int64 = -1_000_000
    private var quietUntil: Int64 = 0
    /// No readings exist (unknown model): presses move a local counter and nothing is verified.
    private var openLoop = false
    /// The wait for a press's label change adapts to the latencies seen (never above `axChangeTimeoutMs`).
    public private(set) var pacing = PressPacing(ceilingMs: EffortController.axChangeTimeoutMs)

    public init(levels: Int = 0) { self.levels = max(0, levels) }

    public var maxPresses: Int { 2 * levels }
    /// Alias kept for the trace and the UI: what Cursor is believed to show.
    public var applied: Int? { observed }
    public var inFlight: Int { awaiting == nil ? 0 : 1 }
    public var retries: Int { presses }
    public var consecutiveNoChange: Int { noChangeStreak }
    public var isLooping: Bool { target != nil }
    public var isBusy: Bool { target != nil || awaiting != nil || pendingSteps != 0 }

    /// The level to show (ring, ⚡, menu): the target while the loop runs, else what Cursor shows.
    public var shownIndex: Int? {
        guard let i = target ?? observed, i >= 0 else { return nil }
        return i
    }

    public mutating func reset(levels: Int) {
        let kept = pacing   // latencies belong to the machine, not to the model
        self = EffortController(levels: levels)
        pacing = kept
    }

    /// Forward presses still needed from the observed level to the target (nil when either is unknown).
    public var plannedPresses: Int? {
        guard let t = target, let o = observed else { return nil }
        return forwardDistance(from: o, to: t)
    }

    /// For models without a catalog entry: only a local counter is possible, starting unset.
    public mutating func assumeUnset() {
        openLoop = true
        if observed == nil { observed = Self.unset }
    }

    /// One knob detent (`delta` > 0 raises, < 0 lowers). `shown` is the level on screen when it differs
    /// from the observed one (a value the app kept after a session timed out): a new run starts from it.
    public mutating func detent(_ delta: Int, now: Int64, from shown: Int? = nil) -> Detent {
        guard levels > 1 else { return .unsupported }
        guard delta != 0 else { return .atEdge }
        let sign = delta > 0 ? 1 : -1
        let start = shown.flatMap { $0 >= 0 && $0 < levels ? $0 : nil }
        guard let base = target ?? start ?? observed else {
            pendingSteps += sign
            lastDetentAt = now
            return .needsReading
        }
        let next = base + sign
        guard next >= 0, next < levels else { return .atEdge }
        if target == nil { startRun() }
        target = next
        lastDetentAt = now
        return .moved(next)
    }

    private mutating func startRun() {
        presses = 0
        noChangeStreak = 0
        directTarget = nil
        directAttempts = 0
    }

    /// The bar has not been readable for a while: what is observed now comes from the database.
    public mutating func degradeToDatabase() { source = .database }

    /// A reading of Cursor's level: nil = unreadable, `unset` = readable but no stored value.
    @discardableResult
    public mutating func observe(_ level: Int?, now: Int64, source: ObservationSource = .accessibility) -> Observation {
        guard let r = level, r >= Self.unset, r < levels else { return .unreadable }
        if source == .database, target == nil, awaiting == nil, now < quietUntil { return .unchanged }
        self.source = source
        let previous = observed
        observed = r
        if previous != r { noChangeStreak = 0 }
        if let w = awaiting {
            guard r != w.baseline else { return .unchanged }
            awaiting = nil
            if w.kind == .press { pacing.observed(latencyMs: now - w.at) }
            return .changed(from: w.baseline, to: r, latencyMs: now - w.at)
        }
        if previous == nil {
            let steps = pendingSteps
            pendingSteps = 0
            if steps != 0 {
                let next = r < 0 ? (steps > 0 ? 0 : r) : min(max(r + steps, 0), levels - 1)
                if next != r { startRun(); target = next }
            }
            return .adopted(r)
        }
        return previous == r ? .unchanged : .adopted(r)
    }

    /// What to do now. Call it only when no direct attempt is running.
    public mutating func next(now: Int64) -> Action {
        guard let t = target else { return .none }
        guard now - lastDetentAt >= Self.coalesceMs else { return .none }
        guard let current = observed else { return .read }
        if let w = awaiting {
            guard now - w.at >= timeout(for: w.kind) else { return .none }
            awaiting = nil
            if w.kind == .direct, source == .database {
                // Nothing to verify with: trust a delivered direct selection.
                observed = t
                return finish(level: t, unverified: true, now: now)
            }
            if w.kind == .press { noChangeStreak += 1 }
        }
        if current == t { return finish(level: current, unverified: false, now: now) }
        if noChangeStreak >= Self.blindStopPresses {
            endRun(now: now)
            return .blindStop(level: current)
        }
        if directAllowed, directTarget != t, directAttempts < Self.maxDirectAttempts { return .direct(t) }
        if presses >= maxPresses {
            endRun(now: now)
            return .gaveUp(level: current)
        }
        if source == .database, !openLoop { return .blind(count: forwardDistance(from: current, to: t)) }
        return .press
    }

    /// Forward cycles from `current` to `target` (wrapping; from `unset` the first press lands on level 0).
    func forwardDistance(from current: Int, to target: Int) -> Int {
        guard levels > 0 else { return 0 }
        if current < 0 { return target + 1 }
        return (target - current + levels) % levels
    }

    /// The blind burst was sent: the run ends and the target is shown, unverified.
    public mutating func blindSent(now: Int64) {
        if let t = target { observed = t }
        endRun(now: now)
    }

    private func timeout(for kind: Wait) -> Int64 {
        switch (kind, source) {
        case (.press, .accessibility): return pacing.timeoutMs
        case (.press, .database): return Self.axChangeTimeoutMs
        case (.direct, .accessibility): return Self.axDirectTimeoutMs
        case (.direct, .database): return Self.dbDirectTimeoutMs
        }
    }

    private mutating func finish(level: Int, unverified: Bool, now: Int64) -> Action {
        endRun(now: now)
        return .finished(level: level, unverified: unverified)
    }

    private mutating func endRun(now: Int64) {
        target = nil
        presses = 0
        noChangeStreak = 0
        directTarget = nil
        directAttempts = 0
        awaiting = nil
        quietUntil = now + Self.dbQuietMs
    }

    /// One forward cycle was sent: wait until the observed level changes.
    public mutating func pressSent(now: Int64) {
        presses += 1
        guard let current = observed else { return }
        if openLoop {
            observed = advance(current)
            return
        }
        awaiting = Awaiting(kind: .press, baseline: current, at: now)
    }

    /// The press could not be sent at all; it still counts against the budget.
    public mutating func pressFailed() {
        presses += 1
        awaiting = nil
    }

    /// A direct selection was delivered: wait until the observed level changes.
    public mutating func directSent(now: Int64) {
        markDirectTried()
        guard let current = observed else { return }
        awaiting = Awaiting(kind: .direct, baseline: current, at: now)
    }

    /// A direct route delivered and the observed level already equals the target: nothing to wait for.
    public mutating func directConfirmed() {
        markDirectTried()
        awaiting = nil
    }

    /// Every direct route failed: continue with presses.
    public mutating func directFailed() {
        markDirectTried()
        awaiting = nil
    }

    private mutating func markDirectTried() {
        directTarget = target
        directAttempts += 1
    }

    /// The presses could not be sent: the run is dropped and the observed level stays.
    public mutating func abandon() {
        target = nil
        awaiting = nil
        pendingSteps = 0
        presses = 0
        noChangeStreak = 0
        directTarget = nil
        directAttempts = 0
    }

    /// Time-based housekeeping: gives up waiting for a first reading that never comes.
    public mutating func tick(now: Int64) -> Tick {
        if observed == nil, pendingSteps != 0, now - lastDetentAt >= Self.unknownTimeoutMs {
            pendingSteps = 0
            return .unknownGaveUp
        }
        return .none
    }

    /// Cursor's cycle: forward, wrapping; from `unset` the first press lands on level 0.
    func advance(_ level: Int) -> Int {
        guard levels > 0 else { return level }
        return level < 0 ? 0 : (level + 1) % levels
    }
}
