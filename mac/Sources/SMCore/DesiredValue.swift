import Foundation

/// A value the app asked Cursor to take. It is checked against what Cursor's database reports
/// once the keystrokes had time to land; a mismatch asks for a resend, a few times at most.
public struct DesiredValue: Sendable {
    public enum Verdict: Equatable, Sendable { case idle, wait, matched, retry, gaveUp }

    public static let settleMs: Int64 = 900
    public static let maxRetries = 2

    public private(set) var target: String?
    public private(set) var retries = 0
    private var touchedAt: Int64 = 0

    public init() {}

    public mutating func request(_ value: String, now: Int64) {
        target = value
        retries = 0
        touchedAt = now
    }

    /// Keystrokes for this value were just sent: wait for them to land before judging.
    public mutating func touch(now: Int64) { touchedAt = now }

    public mutating func clear() { target = nil; retries = 0 }

    public mutating func verdict(reading: String?, now: Int64) -> Verdict {
        guard target != nil else { return .idle }
        guard let reading, now - touchedAt >= Self.settleMs else { return .wait }
        if reading == target { clear(); return .matched }
        guard retries < Self.maxRetries else { clear(); return .gaveUp }
        retries += 1
        touchedAt = now
        return .retry
    }
}

extension EffortParameter {
    /// Forward "cycle" presses from `from` to `to` (Cursor only cycles forward and wraps).
    public func presses(from: String?, to: String) -> Int {
        guard let target = index(of: to), !values.isEmpty else { return 0 }
        guard let start = index(of: from) else { return target + 1 }
        return (target - start + values.count) % values.count
    }
}
