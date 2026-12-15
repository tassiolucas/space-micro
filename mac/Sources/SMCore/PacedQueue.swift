import Foundation

/// Spaces out synthesized keystrokes (mode, effort) so Cursor does not drop or merge them.
/// Extra presses are queued, never dropped; only a runaway backlog is trimmed (oldest first).
public struct PacedQueue<Item: Equatable & Sendable>: Sendable {
    public var minGapMs: Int64
    public var capacity: Int
    public private(set) var pending: [Item] = []
    private var lastPopAt: Int64?

    public init(minGapMs: Int64 = 150, capacity: Int = 12) {
        self.minGapMs = minGapMs; self.capacity = max(1, capacity)
    }

    public var isEmpty: Bool { pending.isEmpty }

    public mutating func push(_ item: Item) {
        pending.append(item)
        if pending.count > capacity { pending.removeFirst(pending.count - capacity) }
    }

    /// The next item to send now, or nil if the queue is empty or the gap has not elapsed.
    public mutating func pop(now: Int64) -> Item? {
        guard !pending.isEmpty else { return nil }
        if let last = lastPopAt, now - last < minGapMs { return nil }
        lastPopAt = now
        return pending.removeFirst()
    }

    public mutating func clear() { pending.removeAll() }
}
