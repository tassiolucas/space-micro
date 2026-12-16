import Foundation

/// The six agent keys (K1...K6, LEDs 15...20) as an effort bar while the knob selects a level.
///
/// Mapping of the model's levels onto the keys:
/// - up to 6 levels: one key per level (K1 = lowest); keys past the last level stay off;
/// - more than 6 levels: the levels are scaled onto the 6 keys (lowest on K1, highest on K6, linear,
///   rounded), so neighbouring levels may share a key; each key shows the colour of the level it stands for.
///
/// The keys from K1 up to the selected one are lit with each level's colour (the ring's blue -> red scale);
/// the selected key blinks while the knob turns; the keys above are off.
public enum EffortBar {
    public static let keyCount = SlotManager.slotCount
    /// ~4 Hz blink: 125 ms on, 125 ms off (the firmware has no hard blink effect, so the app sends frames).
    public static let blinkHalfPeriodMs: Int64 = 125
    /// How long the committed bar stays before the agent keys go back to their status lights.
    public static let holdMs: Int64 = 1000

    /// Keys used for `count` levels.
    public static func keysUsed(levelCount count: Int) -> Int { min(max(count, 0), keyCount) }

    /// Key (0-based) that shows `level` of `count`, nil when out of range.
    public static func key(forLevel level: Int, count: Int) -> Int? {
        guard count > 0, level >= 0, level < count else { return nil }
        guard count > keyCount else { return level }
        return Int((Double(level) * Double(keyCount - 1) / Double(count - 1)).rounded())
    }

    /// Level (0-based) whose colour key `key` shows, nil when the key is unused.
    public static func level(forKey key: Int, count: Int) -> Int? {
        guard key >= 0, key < keysUsed(levelCount: count) else { return nil }
        guard count > keyCount else { return key }
        return Int((Double(key) * Double(count - 1) / Double(keyCount - 1)).rounded())
    }

    /// Colour of `level`: the configured one when given, else the default ramp.
    public static func color(level: Int, count: Int, colors: [UInt32]) -> UInt32 {
        colors.indices.contains(level) ? colors[level] : EffortRamp.color(index: level, count: count)
    }

    /// The six agent lights for `level` of `count`. `selectedOn` false = the selected key in its "off" blink phase.
    public static func lights(level: Int, count: Int, colors: [UInt32] = [], selectedOn: Bool = true) -> [LightSpec] {
        let clamped = min(max(level, 0), max(count - 1, 0))
        let selected = key(forLevel: clamped, count: count)
        return (0..<keyCount).map { k in
            guard let selected, let shown = Self.level(forKey: k, count: count), k <= selected else { return .off }
            if k == selected {
                guard selectedOn else { return .off }
                return LightSpec(rgb: color(level: clamped, count: count, colors: colors), brightness: KeyLights.brightness)
            }
            return LightSpec(rgb: color(level: shown, count: count, colors: colors), brightness: KeyLights.brightness)
        }
    }

    /// "3B82F6 22C55E *EAB308 ------ ------ ------" for the diagnostics (selected = `*`, off = dashes).
    public static func describe(_ lights: [LightSpec], selected: Int? = nil) -> String {
        lights.enumerated().map { i, light in
            let text = light.isLit ? EffortTrace.hex6(light.rgb) : "------"
            return (i == selected ? "*" : "") + text
        }.joined(separator: " ")
    }
}

/// The knob session as the agent keys show it: selecting (blinking bar) -> holding (steady, ~1 s) -> idle.
/// Pure: time comes in as `now` (ms).
public struct EffortBarSession: Equatable, Sendable {
    public enum Phase: String, Equatable, Sendable {
        case idle, selecting, holding
    }

    public enum Event: Equatable, Sendable {
        /// The knob rested: the level is final (the ring takes its colour).
        case committed(level: Int)
        /// The hold is over: the agent keys show their status again.
        case ended
    }

    public private(set) var phase: Phase = .idle
    public private(set) var level = 0
    public private(set) var count = 0
    private var blinkFrom: Int64 = 0
    private var lastTickAt: Int64 = 0
    private var holdUntil: Int64 = 0

    public init() {}

    public var isActive: Bool { phase != .idle }

    /// A knob detent selected `level` of `count`: the bar shows it at once, the selected key lit.
    public mutating func select(level: Int, count: Int, now: Int64) {
        guard count > 0 else { return }
        self.level = min(max(level, 0), count - 1)
        self.count = count
        phase = .selecting
        blinkFrom = now
        lastTickAt = now
    }

    /// Time housekeeping: commits after the knob rested `restMs`, ends after the hold.
    public mutating func advance(now: Int64, restMs: Int64 = EffortController.coalesceMs) -> Event? {
        switch phase {
        case .idle:
            return nil
        case .selecting:
            guard now - lastTickAt >= restMs else { return nil }
            phase = .holding
            holdUntil = now + EffortBar.holdMs
            return .committed(level: level)
        case .holding:
            guard now >= holdUntil else { return nil }
            phase = .idle
            return .ended
        }
    }

    /// Drops the bar at once (agent switch, model change, effort not available).
    public mutating func cancel() { phase = .idle }

    /// The selected key is on in the first half of each blink period (steady while holding).
    public func selectedOn(now: Int64) -> Bool {
        guard phase == .selecting else { return true }
        let elapsed = max(0, now - blinkFrom)
        return (elapsed / EffortBar.blinkHalfPeriodMs) % 2 == 0
    }

    /// The agent lights of the bar now, nil when idle.
    public func lights(now: Int64, colors: [UInt32] = []) -> [LightSpec]? {
        guard phase != .idle else { return nil }
        return EffortBar.lights(level: level, count: count, colors: colors, selectedOn: selectedOn(now: now))
    }
}
