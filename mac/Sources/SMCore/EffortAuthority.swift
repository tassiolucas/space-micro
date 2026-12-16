import Foundation

/// Who decides the effort level shown on the keyboard and in the app.
///
/// One-way authority during a knob session: from the first detent until the IDE confirms the target
/// (or `confirmTimeoutMs` after the knob rested), the app owns the level. IDE readings still feed the
/// step-and-observe controller, but they never change what is shown nor re-target the knob: echoes of
/// intermediate levels are counted and ignored. Outside a session the IDE is followed as before.
///
/// After a timeout (or when the controller gives up) the app's value stays shown ("pinned") until the IDE
/// reports something different from what it reported then, i.e. a real change made elsewhere.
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
        /// Inside a session (or a stale reading while pinned): ignored for display and targeting.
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
    /// The app's value kept on screen after a timeout, and the IDE reading seen at that moment.
    public private(set) var pinnedLevel: Int?
    private var pinnedReading: Int?
    private var lastReading: Int?

    public init() {}

    public var isSessionActive: Bool { owner == .app }

    /// A knob detent moved the target: the app owns the level from now on.
    public mutating func knobTick(target: Int, now: Int64) {
        owner = .app
        self.target = target
        committedAt = nil
        pinnedLevel = nil
        pinnedReading = nil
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
        switch owner {
        case .app:
            if committedAt != nil, level == target {
                endSession()
                return .confirmed
            }
            if isNew { ignoredEchoes += 1 }
            return .ignoredEcho
        case .ide:
            guard let pinned = pinnedLevel else { return .follow }
            if level != pinned, level == pinnedReading {   // the IDE still reports what it did at the timeout
                if isNew { ignoredEchoes += 1 }
                return .ignoredEcho
            }
            unpin()   // the IDE caught up, or something changed it elsewhere: follow it again
            return .follow
        }
    }

    /// The controller reached the target by itself (e.g. a delivered direct selection with nothing to read).
    public mutating func controllerFinished(level: Int) -> Bool {
        guard owner == .app, level == target else { return false }
        endSession()
        return true
    }

    /// Ends a session that waited too long for the IDE; the app's value stays shown.
    public mutating func tick(now: Int64) -> Ending? {
        guard owner == .app, let committed = committedAt, let t = target,
              now - committed >= Self.confirmTimeoutMs else { return nil }
        pin(t)
        return .timedOut(level: t)
    }

    /// The controller stopped without reaching the target: same as a timeout, at once.
    public mutating func giveUp() -> Ending? {
        guard owner == .app, let t = target else { return nil }
        pin(t)
        return .gaveUp(level: t)
    }

    /// The session no longer applies (agent or model switch): back to following the IDE, nothing pinned.
    public mutating func cancel() {
        endSession()
        unpin()
    }

    /// The level to show: the app's while it owns it (or pinned), else the IDE's.
    public func displayLevel(ideLevel: Int?) -> Int? {
        if owner == .app, let target { return target }
        return pinnedLevel ?? ideLevel
    }

    private mutating func endSession() {
        owner = .ide
        target = nil
        committedAt = nil
    }

    private mutating func pin(_ level: Int) {
        endSession()
        pinnedLevel = level
        pinnedReading = lastReading
    }

    private mutating func unpin() {
        pinnedLevel = nil
        pinnedReading = nil
    }
}
