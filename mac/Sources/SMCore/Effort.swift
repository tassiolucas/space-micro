import Foundation

/// The model parameter Cursor cycles with its "cycle model parameter" hotkey
/// (`isCycleableByHotkey` in the model catalog): usually the effort/reasoning level.
/// `values` keeps Cursor's own order; the first press from an unknown value goes to `values[0]`.
public struct EffortParameter: Codable, Equatable, Sendable {
    public var id: String
    public var values: [String]
    /// Display name of each value as Cursor's UI shows it ("Extra High"); same count as `values`.
    public var labels: [String]
    /// Display name of the parameter itself ("Effort"), when the catalog carries one.
    public var title: String?

    public init(id: String, values: [String], labels: [String]? = nil, title: String? = nil) {
        self.id = id
        self.values = values
        if let labels, labels.count == values.count {
            self.labels = zip(labels, values).map { $0.isEmpty ? Self.defaultLabel(for: $1) : $0 }
        } else {
            self.labels = values.map(Self.defaultLabel(for:))
        }
        self.title = title
    }

    private enum CodingKeys: String, CodingKey { case id, values, labels, title }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(id: try c.decode(String.self, forKey: .id), values: try c.decode([String].self, forKey: .values),
                  labels: try c.decodeIfPresent([String].self, forKey: .labels),
                  title: try c.decodeIfPresent(String.self, forKey: .title))
    }

    /// "xhigh" -> "Extra High", "low" -> "Low", "extra-high" -> "Extra High".
    public static func defaultLabel(for value: String) -> String {
        let lower = value.lowercased()
        if lower == "xhigh" { return "Extra High" }
        return lower.replacingOccurrences(of: "-", with: " ").replacingOccurrences(of: "_", with: " ")
            .split(separator: " ").map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    }

    /// Where `value` sits in `values`, or nil when absent/unknown.
    public func index(of value: String?) -> Int? {
        guard let value else { return nil }
        return values.firstIndex(of: value)
    }

    /// The value Cursor selects after `current` (wraps; unknown current goes to the first value).
    public func next(after current: String?) -> String? {
        guard !values.isEmpty else { return nil }
        guard let i = index(of: current) else { return values[0] }
        return values[(i + 1) % values.count]
    }

    /// Reads the cycleable parameter from one `availableDefaultModels2` entry.
    /// Only parameters with more than one value count (as in Cursor).
    static func parse(modelEntry: [String: Any]) -> EffortParameter? {
        guard let defs = modelEntry["parameterDefinitions"] as? [[String: Any]] else { return nil }
        for def in defs where (def["isCycleableByHotkey"] as? Bool) == true {
            guard let id = def["id"] as? String, let type = def["parameterType"] as? [String: Any] else { continue }
            var entries: [(value: String, label: String)] = []
            if let e = type["enumParameter"] as? [String: Any] {
                entries = allowedValues(e["values"])
            } else if let b = type["booleanParameter"] as? [String: Any] {
                entries = allowedValues(b["values"])
                if entries.isEmpty { entries = [("false", ""), ("true", "")] }
            }
            if entries.count > 1 {
                return EffortParameter(id: id, values: entries.map(\.value), labels: entries.map(\.label),
                                       title: displayText(def))
            }
        }
        return nil
    }

    /// The catalog does not document which key carries the label, so the usual ones are tried.
    private static let labelKeys = ["displayName", "label", "name", "title", "clientDisplayName", "display_name"]

    private static func displayText(_ dict: [String: Any]) -> String? {
        for key in labelKeys {
            if let text = dict[key] as? String, !text.trimmingCharacters(in: .whitespaces).isEmpty { return text }
        }
        return nil
    }

    private static func allowedValues(_ raw: Any?) -> [(value: String, label: String)] {
        (raw as? [[String: Any]] ?? [])
            .filter { ($0["blockedByAdminAllowlist"] as? Bool) != true }
            .compactMap { item in (item["value"] as? String).map { ($0, displayText(item) ?? "") } }
    }

    /// pt-BR label for a parameter value ("xhigh" -> "Extra alto").
    public static func label(for value: String) -> String {
        switch value.lowercased() {
        case "none": return "Nenhum"
        case "minimal": return "Mínimo"
        case "low": return "Baixo"
        case "medium": return "Médio"
        case "high": return "Alto"
        case "xhigh", "extra-high": return "Extra alto"
        case "max": return "Máximo"
        case "true": return "Ligado"
        case "false": return "Desligado"
        default: return value.prefix(1).uppercased() + value.dropFirst()
        }
    }
}

/// Reads `modelConfig.selectedModels[0].parameters` (a JSON array of {id, value}) into a dictionary.
public enum ModelParameterValues {
    public static func parse(_ json: String?) -> [String: String] {
        guard let data = json?.data(using: .utf8),
              let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return [:] }
        var out: [String: String] = [:]
        for item in list {
            if let id = item["id"] as? String, let value = item["value"] as? String { out[id] = value }
        }
        return out
    }
}

/// Effort level -> colour ramp: lowest blue, green, yellow, orange, highest red.
public enum EffortRamp {
    public static let stops: [UInt32] = [0x3B82F6, 0x22C55E, 0xEAB308, 0xF97316, 0xEF4444]

    /// Colour for `index` of `count` levels (0 = lowest). One level alone is blue.
    public static func color(index: Int, count: Int) -> UInt32 {
        guard count > 1 else { return stops[0] }
        let t = Double(min(max(0, index), count - 1)) / Double(count - 1)
        let scaled = t * Double(stops.count - 1)
        let lo = min(Int(scaled.rounded(.down)), stops.count - 2)
        return mix(stops[lo], stops[lo + 1], scaled - Double(lo))
    }

    static func mix(_ a: UInt32, _ b: UInt32, _ f: Double) -> UInt32 {
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
            return UInt32((x + (y - x) * f).rounded()) & 0xFF
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }
}

/// A value that the app changed itself and that Cursor's database may still report the old way
/// for a while. Within `holdMs` of a local change, database readings equal to a value the app
/// showed since the burst of changes began are ignored instead of reverting the display.
public struct OptimisticValue<T: Equatable & Sendable>: Sendable {
    public static var holdMs: Int64 { 1500 }
    public private(set) var value: T?
    private var stale: [T] = []
    private var holdUntil: Int64 = 0

    public init(_ value: T? = nil) { self.value = value }

    /// The app is changing the value to `new` (nil = "changing, new value unknown").
    public mutating func setLocal(_ new: T?, now: Int64) {
        if now >= holdUntil { stale = [] }
        if let old = value { stale.append(old) }
        if let new { value = new }
        holdUntil = now + Self.holdMs
    }

    /// A database reading. Returns true when the shown value changed.
    @discardableResult
    public mutating func observe(_ reading: T?, now: Int64) -> Bool {
        guard let reading else { return false }
        if reading == value { holdUntil = 0; return false }
        if now < holdUntil, stale.contains(reading) { return false }
        value = reading
        holdUntil = 0
        return true
    }

    /// Forgets the value (e.g. the conversation changed).
    public mutating func reset(_ new: T? = nil) { value = new; stale = []; holdUntil = 0 }
}

/// What the app knows about the effort of the model in use: which parameter the key cycles
/// (`support`) and the closed-loop `controller` that tracks the level and the knob's target.
public struct EffortTracker: Sendable {
    public static let fallbackLevels = 4

    public enum Support: Equatable, Sendable {
        /// The catalog says this model has no cycleable parameter: the key does nothing.
        case unsupported
        /// The catalog describes the parameter.
        case known(EffortParameter)
        /// No catalog or unknown model: only a local counter is possible (no readings to verify).
        case unknown
    }

    public private(set) var support: Support = .unknown
    public var controller: EffortController
    /// Who decides the level shown during and right after a knob session (see `EffortAuthority`).
    public var authority = EffortAuthority()

    public init() {
        controller = EffortController(levels: Self.fallbackLevels)
        controller.assumeUnset()
    }

    public var levelCount: Int? {
        switch support {
        case .unsupported: return nil
        case .known(let p): return p.values.count
        case .unknown: return Self.fallbackLevels
        }
    }

    /// 0-based level shown (the knob's target while the app owns the level), or nil when unknown or unsupported.
    public var levelIndex: Int? {
        guard support != .unsupported, let n = levelCount,
              let i = authority.displayLevel(ideLevel: controller.shownIndex), i >= 0, i < n else { return nil }
        return i
    }

    /// Colour of the shown level, nil when there is nothing to show.
    public var rgb: UInt32? {
        guard let i = levelIndex, let n = levelCount else { return nil }
        return EffortRamp.color(index: i, count: n)
    }

    /// Parameter value of the shown level (known parameters only).
    public var currentValue: String? {
        guard case .known(let p) = support, let i = levelIndex else { return nil }
        return p.values[i]
    }

    /// "Alto (4/5)" for the menu, nil when unknown.
    public var summary: String? {
        guard let i = levelIndex, let n = levelCount else { return nil }
        if let v = currentValue { return "\(EffortParameter.label(for: v)) (\(i + 1)/\(n))" }
        return "Nível \(i + 1)/\(n)"
    }

    /// Switches to another model's parameter; the known level is dropped when the parameter changes.
    public mutating func setSupport(_ new: Support) {
        guard new != support else { return }
        let sameParameter: Bool
        switch (support, new) {
        case (.known(let a), .known(let b)): sameParameter = a == b
        default: sameParameter = false
        }
        support = new
        if !sameParameter { forgetLevel() }
    }

    /// Forgets the level (the conversation or model changed and the new one is not read yet).
    public mutating func forgetLevel() {
        authority.cancel()
        controller.reset(levels: levelCount ?? 0)
        if support == .unknown { controller.assumeUnset() }
    }
}
