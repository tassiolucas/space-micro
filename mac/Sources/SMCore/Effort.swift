import Foundation

/// The model parameter Cursor cycles with its "cycle model parameter" hotkey
/// (`isCycleableByHotkey` in the model catalog): usually the effort/reasoning level.
/// `values` keeps Cursor's own order; the first press from an unknown value goes to `values[0]`.
public struct EffortParameter: Codable, Equatable, Sendable {
    public var id: String
    public var values: [String]
    public init(id: String, values: [String]) { self.id = id; self.values = values }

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
            var values: [String] = []
            if let e = type["enumParameter"] as? [String: Any] {
                values = allowedValues(e["values"])
            } else if let b = type["booleanParameter"] as? [String: Any] {
                values = allowedValues(b["values"])
                if values.isEmpty { values = ["false", "true"] }
            }
            if values.count > 1 { return EffortParameter(id: id, values: values) }
        }
        return nil
    }

    private static func allowedValues(_ raw: Any?) -> [String] {
        (raw as? [[String: Any]] ?? [])
            .filter { ($0["blockedByAdminAllowlist"] as? Bool) != true }
            .compactMap { $0["value"] as? String }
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

/// What the app knows about the effort of the model in use.
public struct EffortTracker: Sendable {
    public static let fallbackLevels = 4

    public enum Support: Equatable, Sendable {
        /// The catalog says this model has no cycleable parameter: the key does nothing.
        case unsupported
        /// The catalog describes the parameter.
        case known(EffortParameter)
        /// No catalog or unknown model: only a local counter is possible.
        case unknown
    }

    public private(set) var support: Support = .unknown
    private var current = OptimisticValue<String>()
    private var counter = OptimisticValue<Int>()

    public init() {}

    public var levelCount: Int? {
        switch support {
        case .unsupported: return nil
        case .known(let p): return p.values.count
        case .unknown: return Self.fallbackLevels
        }
    }

    /// 0-based level, or nil when unknown or unsupported.
    public var levelIndex: Int? {
        switch support {
        case .unsupported: return nil
        case .known(let p): return p.index(of: current.value)
        case .unknown: return counter.value
        }
    }

    /// Colour of the current level, nil when there is nothing to show.
    public var rgb: UInt32? {
        guard let i = levelIndex, let n = levelCount else { return nil }
        return EffortRamp.color(index: i, count: n)
    }

    public var currentValue: String? { current.value }

    /// "Alto (4/5)" for the menu, nil when unknown.
    public var summary: String? {
        guard let i = levelIndex, let n = levelCount else { return nil }
        if case .known(let p) = support, let v = current.value { return "\(EffortParameter.label(for: v)) (\(i + 1)/\(p.values.count))" }
        return "Nível \(i + 1)/\(n)"
    }

    /// Switches to another model's parameter; the known value is dropped when the parameter changes.
    public mutating func setSupport(_ new: Support) {
        guard new != support else { return }
        let sameParameter: Bool
        switch (support, new) {
        case (.known(let a), .known(let b)): sameParameter = a == b
        default: sameParameter = false
        }
        support = new
        if !sameParameter { current.reset(); counter.reset() }
    }

    /// Takes Cursor's own value as the truth (the app's request did not land).
    public mutating func adoptReading(_ value: String?) { current.reset(value) }

    /// Forgets the level (the conversation or model changed and the new one is not read yet).
    public mutating func forgetLevel() { current.reset(); counter.reset() }

    /// A reading of the parameter value from Cursor's database. Returns true when the level changed.
    @discardableResult
    public mutating func observe(parameterValue: String?, now: Int64) -> Bool {
        guard case .known = support else { return false }
        return current.observe(parameterValue, now: now)
    }

    /// Knob step: how many "cycle parameter" presses to send now. Cursor only cycles forward
    /// (and wraps), so going down one level takes `count - 1` presses. Stops at both ends.
    public mutating func step(delta: Int, now: Int64) -> Int {
        guard delta != 0, let count = levelCount, count > 1 else { return 0 }
        guard let index = levelIndex else {
            advance(now: now)
            return 1
        }
        if delta > 0 {
            guard index < count - 1 else { return 0 }
            advance(now: now)
            return 1
        }
        guard index > 0 else { return 0 }
        setLevel(index - 1, now: now)
        return count - 1
    }

    private mutating func setLevel(_ index: Int, now: Int64) {
        switch support {
        case .unsupported: break
        case .known(let p): current.setLocal(p.values[index], now: now)
        case .unknown: counter.setLocal(index, now: now)
        }
    }

    /// The effort key was sent to Cursor: advance the same way Cursor does.
    public mutating func advance(now: Int64) {
        switch support {
        case .unsupported:
            break
        case .known(let p):
            current.setLocal(p.next(after: current.value), now: now)
        case .unknown:
            let next = ((counter.value ?? -1) + 1) % Self.fallbackLevels
            counter.setLocal(next, now: now)
        }
    }
}


/// Lets at most one effort level through per conscious knob step, so a fast spin does not skip levels.
public struct EffortKnobLimiter: Sendable {
    public let stepCooldownMs: Int64
    private var lastAcceptedAt: Int64?

    public init(stepCooldownMs: Int64 = 140) { self.stepCooldownMs = stepCooldownMs }

    public mutating func accept(now: Int64) -> Bool {
        if let last = lastAcceptedAt, now - last < stepCooldownMs { return false }
        lastAcceptedAt = now
        return true
    }
}
