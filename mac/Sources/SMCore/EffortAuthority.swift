import Foundation

/// Who decides the effort level shown on the keyboard and in the app.
///
/// One-way authority during a knob session: from the first detent until the IDE confirms the target
/// (or `confirmTimeoutMs` after the knob rested), the app owns the level. IDE readings still feed the
/// step-and-observe controller, but they never change what is shown nor re-target the knob: echoes of
/// intermediate levels are counted and ignored. Outside a session the IDE is followed.
///
/// A timeout (or a controller that gives up) ends the session at once and the IDE is followed again:
/// the keyboard never keeps showing a value the IDE does not have.
/// Pure: time comes in as `now` (ms).
public struct EffortAuthority: Equatable, Sendable {
    public static let confirmTimeoutMs: Int64 = 4000

    public enum Owner: String, Equatable, Sendable {
        case ide = "IDE"
        case app = "APP"
    }

    public enum Verdict: Equatable, Sendable {
        /// Outside a session: show the IDE's value.
        case follow
        /// Inside a session: ignored for display and targeting.
        case ignoredEcho
        /// The IDE now shows the target: the session ended.
        case confirmed
    }

    public enum Ending: Equatable, Sendable {
        case timedOut(level: Int)
        case gaveUp(level: Int)
    }

    public private(set) var owner = Owner.ide
    public private(set) var target: Int?
    public private(set) var committedAt: Int64?
    public private(set) var ignoredEchoes = 0
    private var lastReading: Int?

    public init() {}

    public var isSessionActive: Bool { owner == .app }

    /// A knob detent moved the target: the app owns the level from now on.
    public mutating func knobTick(target: Int, now: Int64) {
        owner = .app
        self.target = target
        committedAt = nil
    }

    /// The knob rested: the target is final and the confirmation clock starts.
    public mutating func commit(now: Int64) {
        guard owner == .app else { return }
        committedAt = now
    }

    /// An IDE reading (nil = unreadable).
    public mutating func reading(_ level: Int?, now: Int64) -> Verdict {
        guard let level else { return owner == .app ? .ignoredEcho : .follow }
        // Readings repeat (the bar is re-read on a heartbeat): only a new value counts as another echo.
        let isNew = level != lastReading
        lastReading = level
        guard owner == .app else { return .follow }
        if committedAt != nil, level == target {
            endSession()
            return .confirmed
        }
        if isNew { ignoredEchoes += 1 }
        return .ignoredEcho
    }

    /// The controller reached the target by itself (e.g. a delivered direct selection with nothing to read).
    public mutating func controllerFinished(level: Int) -> Bool {
        guard owner == .app, level == target else { return false }
        endSession()
        return true
    }

    /// Ends a session that waited too long for the IDE: the IDE is followed again at once.
    public mutating func tick(now: Int64) -> Ending? {
        guard owner == .app, let committed = committedAt, let t = target,
              now - committed >= Self.confirmTimeoutMs else { return nil }
        endSession()
        return .timedOut(level: t)
    }

    /// The controller stopped without reaching the target: same as a timeout, at once.
    public mutating func giveUp() -> Ending? {
        guard owner == .app, let t = target else { return nil }
        endSession()
        return .gaveUp(level: t)
    }

    /// The session no longer applies (agent or model switch): back to following the IDE.
    public mutating func cancel() { endSession() }

    /// The level to show: the app's while it owns it, else the IDE's.
    public func displayLevel(ideLevel: Int?) -> Int? {
        if owner == .app, let target { return target }
        return ideLevel
    }

    private mutating func endSession() {
        owner = .ide
        target = nil
        committedAt = nil
    }
}
