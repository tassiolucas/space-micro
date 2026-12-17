import Foundation

/// Ring colours per agent mode and per effort value. Efforts are keyed by value name, so every
/// model that uses "low", "high", "max"... shares the same colour, even models not seen yet.
public struct RingColors: Codable, Equatable, Sendable {
    public static let modeOrder = ["agent", "plan", "chat", "multitask", "debug"]
    public static let effortOrder = ["none", "minimal", "low", "medium", "high", "xhigh", "max"]

    public static let defaultModes: [String: UInt32] = [
        "agent": 0x22C55E, "plan": 0x3B82F6, "chat": AgentStatusColors.yellow, "multitask": 0x8B5CF6, "debug": 0xEF4444,
    ]
    public static let defaultEfforts: [String: UInt32] = [
        "none": 0x94A3B8, "minimal": 0x06B6D4, "low": 0x3B82F6, "medium": 0x22C55E,
        "high": AgentStatusColors.yellow, "xhigh": 0xF97316, "max": 0xEF4444,
    ]

    public var modes: [String: UInt32]
    public var efforts: [String: UInt32]
    public var modelEfforts: [String: [String: UInt32]] = [:]

    public static let `default` = RingColors(modes: defaultModes, efforts: defaultEfforts)

    public init(modes: [String: UInt32], efforts: [String: UInt32]) {
        self.modes = modes; self.efforts = efforts
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let modes = try c.decodeIfPresent([String: UInt32].self, forKey: .modes) ?? [:]
        let efforts = try c.decodeIfPresent([String: UInt32].self, forKey: .efforts) ?? [:]
        self.init(modes: Self.defaultModes.merging(modes) { $1 }, efforts: Self.defaultEfforts.merging(efforts) { $1 })
        modelEfforts = try c.decodeIfPresent([String: [String: UInt32]].self, forKey: .modelEfforts) ?? [:]
    }

    public func mode(_ id: String) -> UInt32 { modes[id] ?? CursorMode.named(id).rgb }

    public func effort(_ value: String, model: String? = nil) -> UInt32? {
        let key = Self.effortKey(value)
        return model.flatMap { modelEfforts[$0]?[key] } ?? efforts[key]
    }

    /// Ring colour of the effort level `tracker` shows (the knob's target during a session, the observed level
    /// otherwise): the colour configured for its value (per model, then the default), else the level ramp.
    public func effortRGB(of tracker: EffortTracker, model: String?) -> UInt32? {
        tracker.currentValue.flatMap { effort($0, model: model) } ?? tracker.rgb
    }

    public func hasModelColors(_ model: String) -> Bool { !(modelEfforts[model]?.isEmpty ?? true) }

    public mutating func setEffort(_ rgb: UInt32, for value: String, model: String?) {
        let key = Self.effortKey(value)
        guard let model else { efforts[key] = rgb; return }
        modelEfforts[model, default: [:]][key] = rgb
    }

    public mutating func clearEfforts(model: String) { modelEfforts[model] = nil }

    static func effortKey(_ value: String) -> String {
        let v = value.lowercased()
        return v == "extra-high" || v == "extra_high" ? "xhigh" : v
    }
}
