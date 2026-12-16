import Foundation

/// Counts events in a sliding window (e.g. relocations per minute for the sync panel). Pure.
public struct RateCounter: Equatable, Sendable {
    public let windowMs: Int64
    public private(set) var stamps: [Int64] = []

    public init(windowMs: Int64 = 60_000) { self.windowMs = max(1, windowMs) }

    public mutating func record(_ now: Int64) {
        stamps.append(now)
        prune(now)
    }

    public mutating func count(now: Int64) -> Int {
        prune(now)
        return stamps.count
    }

    private mutating func prune(_ now: Int64) {
        let cutoff = now - windowMs
        if let first = stamps.firstIndex(where: { $0 > cutoff }) {
            if first > 0 { stamps.removeFirst(first) }
        } else {
            stamps.removeAll()
        }
    }
}

/// How late the main loop runs: the largest gap between two ticks in the last `windowMs`, minus the
/// expected period. A stalled main thread shows up here (the knob's actions wait for it). Pure.
public struct LoopLagMeter: Equatable, Sendable {
    public let periodMs: Int64
    public let windowMs: Int64
    private var lastTick: Int64?
    private var gaps: [(at: Int64, lag: Int64)] = []

    public init(periodMs: Int64, windowMs: Int64 = 5000) {
        self.periodMs = periodMs
        self.windowMs = windowMs
    }

    public static func == (a: LoopLagMeter, b: LoopLagMeter) -> Bool {
        a.periodMs == b.periodMs && a.windowMs == b.windowMs && a.lastTick == b.lastTick
            && a.gaps.map(\.at) == b.gaps.map(\.at) && a.gaps.map(\.lag) == b.gaps.map(\.lag)
    }

    public mutating func tick(_ now: Int64) {
        if let last = lastTick {
            let lag = max(0, now - last - periodMs)
            if lag > 0 { gaps.append((now, lag)) }
        }
        lastTick = now
        gaps.removeAll { $0.at <= now - windowMs }
    }

    /// Largest lag (ms) in the window.
    public func maxLagMs(now: Int64) -> Int64 {
        gaps.filter { $0.at > now - windowMs }.map(\.lag).max() ?? 0
    }
}
