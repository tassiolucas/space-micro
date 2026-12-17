import Foundation
import SMCore

/// Thread-safe holder of `SectionTimings` (the per-subsystem timing lines of the sync panel). The main
/// thread has one board and the background queues share another.
final class TimingBoard: @unchecked Sendable {
    private let lock = NSLock()
    private var timings = SectionTimings()

    static func clockMs() -> Int64 { Int64(ProcessInfo.processInfo.systemUptime * 1000) }

    func record(_ name: String, ms: Double) {
        let now = Self.clockMs()
        lock.lock(); timings.record(name, ms: ms, now: now); lock.unlock()
    }

    /// Runs `work` and records how long it took under `name`.
    @discardableResult
    func measure<T>(_ name: String, _ work: () throws -> T) rethrows -> T {
        let started = DispatchTime.now().uptimeNanoseconds
        defer { record(name, ms: Double(DispatchTime.now().uptimeNanoseconds - started) / 1_000_000) }
        return try work()
    }

    func summary() -> String {
        let now = Self.clockMs()
        lock.lock(); defer { lock.unlock() }
        return timings.summary(now: now)
    }
}
