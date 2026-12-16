import Foundation

/// Spacing between searches for a composer bar that is not there (chat panel closed): a full tree walk
/// is expensive for Cursor, so repeated misses back off (1x, 2x, 4x, 8x the base) up to a cap.
public struct RelocateBackoff: Equatable, Sendable {
    public private(set) var misses = 0

    public init() {}

    public mutating func recordMiss() { misses = min(misses + 1, 8) }
    public mutating func recordHit() { misses = 0 }

    public func intervalMs(base: Int64, capMs: Int64) -> Int64 {
        min(capMs, base << Int64(min(misses, 3)))
    }
}

/// The mode chip is the only thing that tells Plan/Debug/Ask from Agent, and "no chip" means Agent.
/// A transient failed read of the chip's siblings looks exactly like "no chip", so a switch TO Agent
/// is only accepted when it is seen in two consecutive reads; every other change passes at once.
public struct ModeDebouncer: Equatable, Sendable {
    public static let fallbackID = "agent"

    private var shown: String?
    private var doubtful = false

    public init() {}

    public mutating func reset() { shown = nil; doubtful = false }

    /// The mode id to publish for a freshly read one.
    public mutating func filter(_ read: String) -> String {
        guard let current = shown else { shown = read; return read }
        if read == Self.fallbackID, current != Self.fallbackID, !doubtful {
            doubtful = true
            return current
        }
        doubtful = false
        shown = read
        return read
    }
}
