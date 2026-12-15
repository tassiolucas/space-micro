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
/// - After delivery, database readings (sampled at least `settleMs` after the ack) are compared
///   with `applied`: equal = confirmed. A *different* reading is only acted on once it stayed the
///   same for `stableMs` (`staleStableMs` when it equals the level before the burst, which is what
///   a lagging database looks like): then re-plan (at most `maxRetries`), then adopt the reading.
///   Acting on a single lagging reading would press the same burst twice.
/// - A delivery whose answer never came (`deliveryUnknown`) may or may not have run: the controller
///   forgets `applied` and re-reads it before planning anything else, never replaying the burst.
///
/// Levels are 0-based indices into the parameter values. `EffortController.unset` (-1) means
/// Cursor has no stored value: its next press goes to the first level.
/// Pure logic: no I/O, all time comes in as `now` (milliseconds).
public struct EffortController: Equatable, Sendable {
    public static let unset = -1
    public static let coalesceMs: Int64 = 180
    public static let settleMs: Int64 = 800
    public static let verifyTimeoutMs: Int64 = 6000
    public static let stableMs: Int64 = 500
    public static let staleStableMs: Int64 = 1500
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
    /// A delivery got no answer: `applied` is unknown until a stable reading says where Cursor is.
    private var resyncing = false
    /// Level before the bursts still waiting for verification (what a lagging database reports).
    private var baseline: Int?
    private var candidate: Int?
    private var candidateSince: Int64 = 0
    /// Why the last `observe` did not act (for the trace log); empty when it did.
    public private(set) var lastNote = ""

    public init(levels: Int = 0) { self.levels = max(0, levels) }

    /// The level to show (ring, ⚡, menu): the target while turning, else what Cursor holds.
    public var shownIndex: Int? {
        guard let i = target ?? applied, i >= 0 else { return nil }
        return i
    }

    public var isBusy: Bool { target != nil || inFlight > 0 || awaiting || resyncing || pendingSteps != 0 }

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
        if !awaiting { baseline = applied }
        if ok > 0, let a = applied { applied = advance(a, by: ok) }
        awaiting = true
        candidate = nil
        settleUntil = now + Self.settleMs
        verifyDeadline = now + Self.verifyTimeoutMs
    }

    /// The planned burst got no answer (timeout): the presses may or may not have run, so the burst
    /// is never replayed. `applied` becomes unknown and is re-read (stable reading) before anything
    /// else is planned; the knob's `target` is kept.
    public mutating func deliveryUnknown(now: Int64) {
        guard inFlight > 0 else { return }
        inFlight = 0
        retries += 1
        applied = nil
        awaiting = false
        resyncing = true
        baseline = nil
        candidate = nil
        settleUntil = now + Self.settleMs + Self.staleStableMs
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
        if awaiting || resyncing { return now >= settleUntil }
        return applied == nil && pendingSteps != 0
    }

    /// A reading of Cursor's level: nil = unreadable, `unset` = readable but no stored value.
    /// `takenAt` is when the database was sampled (defaults to `now`): a sample taken before the
    /// settle window ended says nothing about the burst, even if it is handled later.
    public mutating func observe(_ reading: Int?, now: Int64, takenAt: Int64? = nil) -> Observation {
        lastNote = ""
        guard let r = reading, r >= Self.unset, r < levels else { lastNote = "unreadable"; return .ignored }
        guard inFlight == 0 else { lastNote = "presses in flight"; return .ignored }
        guard now - lastDetentAt >= Self.coalesceMs else { lastNote = "knob still turning"; return .ignored }
        let sampled = takenAt ?? now
        if resyncing {
            guard sampled >= settleUntil else { lastNote = "resync: sampled before settle ends"; return .ignored }
            guard isStable(r, now: now, needed: Self.stableMs) else { return .ignored }
            return resync(to: r)
        }
        if awaiting {
            guard sampled >= settleUntil else { lastNote = "settling: sampled before settle ends"; return .ignored }
            return verify(r, now: now)
        }
        if let t = target, t != applied { lastNote = "burst still planned"; return .ignored }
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

    /// True once `r` was read unchanged for `needed` ms (the first sighting starts the count).
    private mutating func isStable(_ r: Int, now: Int64, needed: Int64) -> Bool {
        if candidate != r {
            candidate = r
            candidateSince = now
            lastNote = "mismatch: first sighting, waiting for a stable reading"
            return false
        }
        guard now - candidateSince >= needed else {
            lastNote = "mismatch: stable for \(now - candidateSince) ms of \(needed)"
            return false
        }
        return true
    }

    private mutating func resync(to r: Int) -> Observation {
        resyncing = false
        candidate = nil
        applied = r
        if target == r { target = nil; retries = 0; return .confirmed }
        if target != nil, retries > Self.maxRetries { target = nil; retries = 0; return .gaveUp(r) }
        return .adopted(r)
    }

    private mutating func verify(_ r: Int, now: Int64) -> Observation {
        if r == applied {
            finishVerification()
            if target == applied { target = nil; retries = 0 }
            return .confirmed
        }
        let needed = r == baseline ? Self.staleStableMs : Self.stableMs
        guard isStable(r, now: now, needed: needed) else { return .ignored }
        finishVerification()
        applied = r
        if target == r { target = nil; retries = 0; return .confirmed }
        if target != nil, retries < Self.maxRetries { retries += 1; return .retry }
        target = nil
        retries = 0
        return .gaveUp(r)
    }

    private mutating func finishVerification() {
        awaiting = false
        baseline = nil
        candidate = nil
    }

    /// Time-based housekeeping: gives up waiting for a reading that never comes.
    public mutating func tick(now: Int64) -> Tick {
        if awaiting, inFlight == 0, now >= verifyDeadline {
            finishVerification()
            if target == applied { target = nil }
            return .verificationTimedOut
        }
        if resyncing, inFlight == 0, now >= verifyDeadline {
            resyncing = false
            candidate = nil
            target = nil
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
