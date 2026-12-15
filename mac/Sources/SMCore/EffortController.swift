import Foundation

/// Closed-loop controller for the effort parameter of the model Cursor is using.
///
/// Cursor can only cycle the parameter forward (and wraps), so the knob works on a *target*:
/// each detent moves `target` by one level (clamped, never wrapping) and the controller plans the
/// forward presses from `applied` (what Cursor is believed to hold) to `target`.
///
/// - Detents are coalesced: nothing is planned until the knob rested for `coalesceMs`, so a quick
///   turn becomes one burst to the final level.
/// - A planned burst is "in flight" until delivery is reported; new detents during that time only
///   move `target`, and the next burst is planned from the updated `applied`.
/// - After delivery, database readings are ignored for `settleMs`, then the first reading is
///   compared with `applied`: equal = confirmed; different = re-plan (at most `maxRetries`),
///   then the reading is adopted as the truth.
///
/// Levels are 0-based indices into the parameter values. `EffortController.unset` (-1) means
/// Cursor has no stored value: its next press goes to the first level.
/// Pure logic: no I/O, all time comes in as `now` (milliseconds).
public struct EffortController: Equatable, Sendable {
    public static let unset = -1
    public static let coalesceMs: Int64 = 180
    public static let settleMs: Int64 = 800
    public static let verifyTimeoutMs: Int64 = 3500
    public static let unknownTimeoutMs: Int64 = 2500
    public static let maxRetries = 2

    public enum Detent: Equatable, Sendable {
        /// The model has fewer than two levels (or the turn had no direction).
        case unsupported
        /// Already at the first/last level: the turn changes nothing.
        case atEdge
        /// The current level is unknown: it must be read from Cursor first; the turn is remembered.
        case needsReading
        /// The target moved to this level.
        case moved(Int)
    }

    public enum Observation: Equatable, Sendable {
        /// Not trusted now (presses in flight, settling, knob still turning, or no reading).
        case ignored
        case unchanged
        /// Cursor changed on its own (or the first reading arrived): this level is now shown.
        case adopted(Int)
        /// The reading matches what was sent.
        case confirmed
        /// Mismatch: a new burst will be planned toward the same target.
        case retry
        /// Retries exhausted: Cursor's level is adopted as the truth.
        case gaveUp(Int)
    }

    public enum Tick: Equatable, Sendable { case none, verificationTimedOut, unknownGaveUp }

    public private(set) var levels: Int
    /// What Cursor is believed to hold: nil = unknown, `unset` = no stored value.
    public private(set) var applied: Int?
    /// Where the knob wants to be; nil when idle.
    public private(set) var target: Int?
    public private(set) var inFlight = 0
    public private(set) var retries = 0
    private var pendingSteps = 0
    private var lastDetentAt: Int64 = -1_000_000
    private var settleUntil: Int64 = 0
    private var verifyDeadline: Int64 = 0
    private var awaiting = false

    public init(levels: Int = 0) { self.levels = max(0, levels) }

    /// The level to show (ring, ⚡, menu): the target while turning, else what Cursor holds.
    public var shownIndex: Int? {
        guard let i = target ?? applied, i >= 0 else { return nil }
        return i
    }

    public var isBusy: Bool { target != nil || inFlight > 0 || awaiting || pendingSteps != 0 }

    /// Forgets everything (another conversation or model parameter).
    public mutating func reset(levels: Int) { self = EffortController(levels: levels) }

    /// For models without a catalog entry: only a local counter is possible, starting unset.
    public mutating func assumeUnset() { if applied == nil { applied = Self.unset } }

    /// One knob detent (`delta` > 0 raises, < 0 lowers).
    public mutating func detent(_ delta: Int, now: Int64) -> Detent {
        guard levels > 1 else { return .unsupported }
        guard delta != 0 else { return .atEdge }
        let sign = delta > 0 ? 1 : -1
        guard let base = target ?? applied else {
            pendingSteps += sign
            lastDetentAt = now
            return .needsReading
        }
        let next = base + sign
        guard next >= 0, next < levels else { return .atEdge }
        target = next
        retries = 0
        lastDetentAt = now
        return .moved(next)
    }

    /// Forward presses to send now (0 = nothing to do or still coalescing). When positive, those
    /// presses are in flight until `delivered` or `abandon` is called.
    public mutating func plan(now: Int64) -> Int {
        guard inFlight == 0, let t = target, let a = applied else { return 0 }
        guard now - lastDetentAt >= Self.coalesceMs else { return 0 }
        if retries > Self.maxRetries { abandon(); return 0 }   // bursts keep failing: stop pressing
        let needed = forwardDistance(from: a, to: t)
        if needed == 0 {
            if !awaiting { target = nil }
            return 0
        }
        inFlight = needed
        return needed
    }

    /// The planned burst was delivered; `succeeded` presses actually landed (partial acks count).
    public mutating func delivered(succeeded: Int, now: Int64) {
        let sent = inFlight
        inFlight = 0
        guard sent > 0 else { return }
        let ok = min(max(0, succeeded), sent)
        if ok == 0 { retries += 1 }
        if ok > 0, let a = applied { applied = advance(a, by: ok) }
        awaiting = true
        settleUntil = now + Self.settleMs
        verifyDeadline = now + Self.verifyTimeoutMs
    }

    /// The planned burst could not be sent at all: the tracker does not move.
    public mutating func abandon() {
        inFlight = 0
        target = nil
        pendingSteps = 0
        retries = 0
    }

    /// True when a database reading would be useful (and trusted) right now.
    public func wantsReading(now: Int64) -> Bool {
        guard inFlight == 0 else { return false }
        if awaiting { return now >= settleUntil }
        return applied == nil && pendingSteps != 0
    }

    /// A reading of Cursor's level: nil = unreadable, `unset` = readable but no stored value.
    public mutating func observe(_ reading: Int?, now: Int64) -> Observation {
        guard let r = reading, r >= Self.unset, r < levels, inFlight == 0 else { return .ignored }
        guard now - lastDetentAt >= Self.coalesceMs else { return .ignored }
        if awaiting {
            guard now >= settleUntil else { return .ignored }
            return verify(r)
        }
        if let t = target, t != applied { return .ignored }   // a burst is still planned
        if applied == nil {
            applied = r
            let steps = pendingSteps
            pendingSteps = 0
            if steps != 0 {
                let next = r < 0 ? (steps > 0 ? 0 : r) : min(max(r + steps, 0), levels - 1)
                if next != r { target = next; retries = 0 }
            }
            return .adopted(r)
        }
        if r != applied { applied = r; return .adopted(r) }
        return .unchanged
    }

    private mutating func verify(_ r: Int) -> Observation {
        awaiting = false
        if r == applied {
            if target == applied { target = nil; retries = 0 }
            return .confirmed
        }
        applied = r
        if target == r { target = nil; retries = 0; return .confirmed }
        if target != nil, retries < Self.maxRetries { retries += 1; return .retry }
        target = nil
        retries = 0
        return .gaveUp(r)
    }

    /// Time-based housekeeping: gives up waiting for a reading that never comes.
    public mutating func tick(now: Int64) -> Tick {
        if awaiting, inFlight == 0, now >= verifyDeadline {
            awaiting = false
            if target == applied { target = nil }
            return .verificationTimedOut
        }
        if applied == nil, pendingSteps != 0, now - lastDetentAt >= Self.unknownTimeoutMs {
            pendingSteps = 0
            return .unknownGaveUp
        }
        return .none
    }

    // MARK: - Cursor's cycle arithmetic

    /// Forward presses from `a` to `t` (Cursor wraps; from `unset` the first press lands on level 0).
    func forwardDistance(from a: Int, to t: Int) -> Int {
        guard levels > 0 else { return 0 }
        return a < 0 ? t + 1 : (t - a + levels) % levels
    }

    func advance(_ a: Int, by presses: Int) -> Int {
        guard levels > 0 else { return a }
        return a < 0 ? (presses - 1) % levels : (a + presses) % levels
    }
}
