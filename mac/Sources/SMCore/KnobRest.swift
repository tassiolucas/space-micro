import Foundation

/// Tells when the knob rested: after the last detent of a turn, `restMs` without another one commits the
/// selected level (the authority's confirmation clock starts then). Pure: time comes in as `now` (ms).
public struct KnobRest: Equatable, Sendable {
    public private(set) var level: Int?
    public private(set) var lastDetentAt: Int64 = 0
    /// When the last level was committed (the knob rested), nil before the first commit.
    public private(set) var restedAt: Int64?

    public init() {}

    /// A turn is in progress (a detent arrived and the knob has not rested yet).
    public var isTurning: Bool { level != nil }

    /// A detent selected `level`.
    public mutating func detent(level: Int, now: Int64) {
        self.level = level
        lastDetentAt = now
    }

    /// The committed level once the knob rested `restMs`; nil otherwise.
    public mutating func advance(now: Int64, restMs: Int64 = EffortController.coalesceMs) -> Int? {
        guard let level, now - lastDetentAt >= restMs else { return nil }
        self.level = nil
        restedAt = lastDetentAt + restMs
        return level
    }

    /// Drops the turn (agent switch, model change, effort not available).
    public mutating func cancel() { level = nil }
}
