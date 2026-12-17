import Foundation

/// A rectangle in screen coordinates (Accessibility's: origin at the top-left of the main display).
public struct ScreenRect: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double

    public init(x: Double, y: Double, width: Double, height: Double) {
        self.x = x; self.y = y; self.width = width; self.height = height
    }

    public var isEmpty: Bool { width < 1 || height < 1 }
    public var midX: Double { x + width / 2 }
    public var midY: Double { y + height / 2 }

    public func intersects(_ other: ScreenRect) -> Bool {
        x < other.x + other.width && other.x < x + width && y < other.y + other.height && other.y < y + height
    }

    public func contains(x px: Double, y py: Double) -> Bool {
        px >= x && px <= x + width && py >= y && py <= y + height
    }
}

/// Is the cached model button still the one the user sees? The Agents window keeps composers of other
/// agents mounted (off-screen, zero-sized or in a background window), and reading one of those shows a
/// stale label for seconds. Pure: the Accessibility layer supplies frames and flags.
public enum BarFreshness {
    public enum Verdict: Equatable, Sendable {
        case fresh
        case stale(reason: String)
    }

    /// `frame` nil = the position could not be read (nothing to conclude). `screens` empty = unknown.
    public static func evaluate(frame: ScreenRect?, window: ScreenRect?, screens: [ScreenRect]) -> Verdict {
        guard let frame else { return .fresh }
        if frame.isEmpty { return .stale(reason: "empty-frame") }
        if !screens.isEmpty, !screens.contains(where: { $0.intersects(frame) }) { return .stale(reason: "offscreen") }
        if let window, !window.isEmpty, !window.contains(x: frame.midX, y: frame.midY) { return .stale(reason: "outside-window") }
        return .fresh
    }

    /// One model button found by a search, with what decides between several.
    public struct Candidate: Equatable, Sendable {
        public var frame: ScreenRect?
        public var window: ScreenRect?
        public var inFocusedWindow: Bool
        /// Found by walking up from the focused element (the composer being typed in).
        public var nearFocus: Bool

        public init(frame: ScreenRect?, window: ScreenRect? = nil, inFocusedWindow: Bool = false, nearFocus: Bool = false) {
            self.frame = frame; self.window = window; self.inFocusedWindow = inFocusedWindow; self.nearFocus = nearFocus
        }
    }

    /// The candidate the user is looking at: visible first, then near the focused composer, then in the
    /// focused window, then the lowest on screen (the composer bar sits at the bottom). Nil when empty.
    public static func best(_ candidates: [Candidate], screens: [ScreenRect]) -> Int? {
        func score(_ c: Candidate) -> (Int, Int, Int, Double) {
            let visible = evaluate(frame: c.frame, window: c.window, screens: screens) == .fresh ? 0 : 1
            return (visible, c.nearFocus ? 0 : 1, c.inFocusedWindow ? 0 : 1, -(c.frame?.y ?? 0))
        }
        return candidates.indices.min { a, b in
            let sa = score(candidates[a]), sb = score(candidates[b])
            if sa.0 != sb.0 { return sa.0 < sb.0 }
            if sa.1 != sb.1 { return sa.1 < sb.1 }
            if sa.2 != sb.2 { return sa.2 < sb.2 }
            if sa.3 != sb.3 { return sa.3 < sb.3 }
            return a < b
        }
    }
}

/// How often a stale cached button may trigger a new search (a bar that is legitimately off-screen, for
/// example a minimised window, must not cause a search on every read). Pure.
public struct StaleRelocationThrottle: Equatable, Sendable {
    public static let minGapMs: Int64 = 1500
    private var lastAt: Int64?

    public init() {}

    public mutating func allow(now: Int64) -> Bool {
        if let last = lastAt, now - last < Self.minGapMs { return false }
        lastAt = now
        return true
    }
}

/// When the cycle is the only route: after each press the bar is read again right away, at these offsets
/// (ms), without waiting for an Accessibility notification. The change is usually seen in the first one.
public enum PressReadBurst {
    public static let offsetsMs = [0, 15, 35, 70, 120, 200, 300]
}

/// How long to wait for a press's label change before deciding again. Starts at the controller's safe
/// timeout and adapts to the latencies actually observed on this machine (never below `floorMs`, never
/// above the safe timeout), so a lost press is noticed sooner while a slow Cursor is never pressed twice
/// for one change. Pure.
public struct PressPacing: Equatable, Sendable {
    public static let floorMs: Int64 = 200
    public static let marginMs: Int64 = 60
    public static let factor: Int64 = 3
    public static let keep = 4

    public let ceilingMs: Int64
    public private(set) var latencies: [Int64] = []

    public init(ceilingMs: Int64) { self.ceilingMs = ceilingMs }

    public mutating func observed(latencyMs: Int64) {
        guard latencyMs >= 0 else { return }
        latencies.append(latencyMs)
        if latencies.count > Self.keep { latencies.removeFirst(latencies.count - Self.keep) }
    }

    public var timeoutMs: Int64 {
        guard let worst = latencies.max() else { return ceilingMs }
        return min(ceilingMs, max(Self.floorMs, worst * Self.factor + Self.marginMs))
    }
}
