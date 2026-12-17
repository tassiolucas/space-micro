import Foundation

/// How long named pieces of work took recently (worst case in a sliding window), for the sync panel's
/// per-subsystem timing lines: "where did the main thread go?" Pure: durations and time come in.
public struct SectionTimings: Equatable, Sendable {
    public struct Sample: Equatable, Sendable {
        public var at: Int64
        public var ms: Double
    }

    public let windowMs: Int64
    /// Samples kept per section (the window is short and the worst one is what matters).
    public static let maxSamplesPerSection = 64
    public private(set) var samples: [String: [Sample]] = [:]

    public init(windowMs: Int64 = 5000) { self.windowMs = max(1, windowMs) }

    public mutating func record(_ name: String, ms: Double, now: Int64) {
        var list = samples[name] ?? []
        list.removeAll { $0.at <= now - windowMs }
        list.append(Sample(at: now, ms: max(0, ms)))
        if list.count > Self.maxSamplesPerSection { list.removeFirst(list.count - Self.maxSamplesPerSection) }
        samples[name] = list
    }

    /// Worst duration of `name` in the window (0 when none).
    public func maxMs(_ name: String, now: Int64) -> Double {
        (samples[name] ?? []).filter { $0.at > now - windowMs }.map(\.ms).max() ?? 0
    }

    /// Total time spent in `name` within the window.
    public func totalMs(_ name: String, now: Int64) -> Double {
        (samples[name] ?? []).filter { $0.at > now - windowMs }.reduce(0) { $0 + $1.ms }
    }

    /// "hid 312 · log 4 · ide 2" (worst ms per section in the window, largest first, at most `limit`).
    /// Sections under `minMs` are left out; "-" when nothing is worth showing.
    public func summary(now: Int64, limit: Int = 8, minMs: Double = 0.5) -> String {
        let worst = samples.keys.map { ($0, maxMs($0, now: now)) }.filter { $0.1 >= minMs }
        let sorted = worst.sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }.prefix(max(0, limit))
        guard !sorted.isEmpty else { return "-" }
        return sorted.map { "\($0.0) \(Self.format($0.1))" }.joined(separator: " · ")
    }

    static func format(_ ms: Double) -> String {
        ms >= 10 ? String(Int(ms.rounded())) : String(format: "%.1f", ms)
    }
}
