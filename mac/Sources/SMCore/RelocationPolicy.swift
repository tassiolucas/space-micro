import Foundation

/// When the composer bar must be searched for again (a full Accessibility tree walk, hundreds of ms in
/// Cursor's big windows). Generic over the window handle so it is testable without Accessibility.
///
/// The old rule ("the focused window is not the one the bar was found in") fired every second when the bar
/// lives in another window than the focused one (Agents window + editor window, a second display...):
/// each check walked the focused window, found nothing, walked the next, found the same bar again.
/// Now a search happens only on a real invalidation:
/// - the cached button died (`invalidated`), or nothing is located (the watchdog retries with backoff);
/// - the focused window is neither the bar's window nor one searched without a bar in the last
///   `barlessTTLms`; then only that window is searched. A focused window without a bar is therefore looked
///   at again at most every `barlessTTLms` while it stays focused (a chat may have opened in it), never
///   every second.
/// Pure: time comes in as `now` (ms).
public struct RelocationPolicy<Window: Equatable> {
    public static var barlessTTLms: Int64 { 15_000 }
    public static var barlessCapacity: Int { 8 }

    public enum Decision: Equatable {
        /// The cached bar is still valid: no search.
        case keep
        /// Search only this (newly focused) window; the cached bar stays if it is not there.
        case searchWindow(Window)
    }

    public private(set) var lastFocused: Window?
    private var barless: [(window: Window, until: Int64)] = []

    public init() {}

    /// The focused window seen now (from a focus notification or the watchdog). `located` is the window
    /// the cached bar lives in (nil = nothing located).
    public mutating func focused(_ window: Window?, located: Window?, now: Int64) -> Decision {
        guard let window else { return .keep }
        lastFocused = window
        if let located, window == located { return .keep }
        barless.removeAll { $0.until <= now }
        if barless.contains(where: { $0.window == window }) { return .keep }
        return .searchWindow(window)
    }

    /// A search of `window` found no bar (or was cut short): do not search it again for a while.
    public mutating func noBar(in window: Window, now: Int64) {
        barless.removeAll { $0.window == window || $0.until <= now }
        barless.append((window, now + Self.barlessTTLms))
        if barless.count > Self.barlessCapacity { barless.removeFirst(barless.count - Self.barlessCapacity) }
    }

    /// The bar was found in `window`.
    public mutating func found(in window: Window) {
        barless.removeAll { $0.window == window }
    }

    /// Everything is forgotten (the IDE process changed).
    public mutating func reset() {
        lastFocused = nil
        barless.removeAll()
    }

    public func isKnownBarless(_ window: Window, now: Int64) -> Bool {
        barless.contains { $0.window == window && $0.until > now }
    }
}

/// Readings of the effort taken while Cursor's picker is open (or right after it closed) can show a
/// transient value (the label re-renders, the menu's highlighted row...). The gate only lets an effort
/// CHANGE through after two consecutive reads agree: right after the picker closed, once it settled
/// (`settleAfterCloseMs`); while the picker stays open, once the new value held for `settleWhileOpenMs`
/// (Cursor keeps the picker open after a value is chosen by hand, and that change must still sync fast).
/// The first reading passes at once; the same value passes at once.
public struct EffortReadGate: Equatable, Sendable {
    public static let settleAfterCloseMs: Int64 = 150
    public static let settleWhileOpenMs: Int64 = 200

    public private(set) var stable: BarEffort?
    private var candidate: BarEffort?
    private var candidateSince: Int64 = 0
    private var wasExpanded = false
    private var closedAt: Int64 = -1_000_000

    public init() {}

    public enum Verdict: Equatable, Sendable {
        /// Publish this effort.
        case pass(BarEffort)
        /// Keep the stable effort; read again soon to confirm `candidate`.
        case hold(stable: BarEffort?, confirmSoon: Bool)
    }

    public mutating func reset() { self = EffortReadGate() }

    public mutating func filter(_ effort: BarEffort, expanded: Bool, now: Int64) -> Verdict {
        if wasExpanded, !expanded { closedAt = now }
        wasExpanded = expanded
        if let current = stable, effort == current {
            candidate = nil
            return .pass(effort)
        }
        if stable == nil, !expanded {
            stable = effort
            return .pass(effort)
        }
        guard effort == candidate else {
            candidate = effort
            candidateSince = now
            return .hold(stable: stable, confirmSoon: true)
        }
        let settled = expanded ? now - candidateSince >= Self.settleWhileOpenMs
                               : now - closedAt >= Self.settleAfterCloseMs
        guard settled else { return .hold(stable: stable, confirmSoon: true) }
        stable = effort
        candidate = nil
        return .pass(effort)
    }
}
