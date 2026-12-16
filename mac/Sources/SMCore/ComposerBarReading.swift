import Foundation

/// Which Cursor window a thing belongs to: the classic editor window (composer.*) or the Agents
/// window ("glass"). Inferred from the CSS class of the model picker's trigger, or announced by the
/// bridge extension's hello message.
public enum BridgeWindowKind: String, Equatable, Sendable {
    case classic, agents, unknown
}

/// What Accessibility says about the composer bar's model button and the chips before it, as plain strings.
public struct ComposerBarRaw: Equatable, Sendable {
    /// `AXDOMClassList` of the button.
    public var classList: [String]
    /// `AXDescription` (the aria-label).
    public var description: String
    public var title: String
    public var value: String
    /// Static texts inside the button (model name span, effort suffix span).
    public var staticTexts: [String]
    /// Texts of the elements right before the button in its toolbar group, nearest first.
    public var siblingTexts: [String]
    /// `AXExpanded` of the button (the picker popup is open).
    public var expanded: Bool?

    public init(classList: [String] = [], description: String = "", title: String = "", value: String = "",
                staticTexts: [String] = [], siblingTexts: [String] = [], expanded: Bool? = nil) {
        self.classList = classList
        self.description = description
        self.title = title
        self.value = value
        self.staticTexts = staticTexts
        self.siblingTexts = siblingTexts
        self.expanded = expanded
    }
}

/// The model part of a bar reading.
public enum BarModel: Equatable, Sendable {
    case known(id: String, name: String)
    case auto
    case loading
    /// Only the effort is shown (compact variant): the model is whatever the app already knows.
    case compact
    /// There is text, but it is not a catalog model: never guess its levels.
    case unknown
    case none
}

/// The effort part of a bar reading.
public enum BarEffort: Equatable, Sendable {
    case level(Int)
    /// The model has an effort parameter and the label carries no level.
    case unset
    case notApplicable
    case unreadable

    /// The level as the controller wants it (`EffortController.unset` for no stored value).
    public var controllerLevel: Int? {
        switch self {
        case .level(let i): return i
        case .unset: return EffortController.unset
        case .notApplicable, .unreadable: return nil
        }
    }
}

public struct ComposerBarReading: Equatable, Sendable {
    public var model: BarModel
    public var effort: BarEffort
    public var modeID: String
    public var windowKind: BridgeWindowKind
    /// The picker popup is open.
    public var expanded: Bool
    /// The label ended in an ellipsis: parts of it are missing.
    public var truncated: Bool
    /// The glass "MAX" suffix was present.
    public var maxSuffix: Bool
    /// For `.compact`: the text that must be resolved against the current model's levels.
    public var compactEffortText: String?
    /// The text the reading came from (for the trace).
    public var text: String
}

public enum ComposerBarParser {
    static let triggerClassFragment = "model-picker__trigger"
    static let glassClassFragment = "vscode-model-picker"
    static let uiClassFragment = "ui-model-picker"
    public static let autoModelID = "auto-smart"

    /// Mode chip labels (normalized) to Cursor's mode ids. No chip means Agent.
    static let modeLabels: [(label: String, id: String)] = [
        ("agent", "agent"), ("plan", "plan"), ("ask", "chat"), ("debug", "debug"),
        ("multitask", "multitask"), ("spec", "spec"),
    ]

    public static func hasTriggerClass(_ classes: [String]) -> Bool {
        classes.contains { $0.contains(triggerClassFragment) }
    }

    public static func windowKind(_ classes: [String]) -> BridgeWindowKind {
        if classes.contains(where: { $0.contains(glassClassFragment) }) { return .agents }
        if classes.contains(where: { $0.contains(uiClassFragment) }) { return .classic }
        return .unknown
    }

    /// Mode of the chip right before the model picker; no known chip means Agent.
    public static func modeID(fromSiblings texts: [String]) -> String {
        for text in texts {
            let normalized = EffortLabel.normalize(text)
            guard !normalized.isEmpty else { continue }
            for entry in modeLabels where normalized == entry.label || normalized.hasPrefix(entry.label + " ") {
                return entry.id
            }
        }
        return "agent"
    }

    /// The text looks like what a model picker trigger shows (used by the structural fallback search).
    public static func looksLikeModelTrigger(_ text: String, catalog: [CursorModel]) -> Bool {
        switch parseText(text, catalog: catalog).model {
        case .known, .auto, .compact, .loading: return true
        case .unknown, .none: return false
        }
    }

    public static func parse(_ raw: ComposerBarRaw, catalog: [CursorModel]) -> ComposerBarReading {
        let inner = raw.staticTexts.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.joined(separator: " ")
        var best: Parsed?
        var bestText = ""
        for candidate in [raw.description, inner, raw.title, raw.value] {
            let text = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let parsed = parseText(text, catalog: catalog)
            if best == nil || rank(parsed.model) > rank(best!.model) { best = parsed; bestText = text }
        }
        let parsed = best ?? Parsed(model: .none, effort: .unreadable)
        return ComposerBarReading(
            model: parsed.model, effort: parsed.effort, modeID: modeID(fromSiblings: raw.siblingTexts),
            windowKind: windowKind(raw.classList), expanded: raw.expanded ?? false, truncated: parsed.truncated,
            maxSuffix: parsed.maxSuffix, compactEffortText: parsed.compactEffortText, text: bestText)
    }

    // MARK: - Text parsing

    struct Parsed {
        var model: BarModel
        var effort: BarEffort
        var truncated = false
        var maxSuffix = false
        var compactEffortText: String?
    }

    private static func rank(_ model: BarModel) -> Int {
        switch model {
        case .known: return 5
        case .auto: return 4
        case .loading: return 3
        case .compact: return 2
        case .unknown: return 1
        case .none: return 0
        }
    }

    static func parseText(_ text: String, catalog: [CursorModel]) -> Parsed {
        var t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return Parsed(model: .none, effort: .unreadable) }
        let lower = t.lowercased()
        if lower == "select model" { return Parsed(model: .none, effort: .unreadable) }
        if lower.hasSuffix(", select model") { t = String(t.dropLast(", select model".count)) }
        if t.lowercased().contains("loading") { return Parsed(model: .loading, effort: .unreadable) }

        var truncated = false
        if t.hasSuffix("…") { t = String(t.dropLast()); truncated = true }
        else if t.hasSuffix("...") { t = String(t.dropLast(3)); truncated = true }
        t = stripMoreCount(t)
        var maxSuffix = false
        if t.hasSuffix(" MAX") { t = String(t.dropLast(4)); maxSuffix = true }
        let norm = EffortLabel.normalize(t)
        guard !norm.isEmpty else { return Parsed(model: .none, effort: .unreadable, truncated: truncated) }

        func finish(_ model: BarModel, _ effort: BarEffort, compact: String? = nil) -> Parsed {
            Parsed(model: model, effort: effort, truncated: truncated, maxSuffix: maxSuffix, compactEffortText: compact)
        }

        if let hit = longestModelPrefix(of: norm, in: catalog) {
            let model = BarModel.known(id: hit.model.id, name: hit.model.displayName)
            guard let parameter = hit.model.effort else { return finish(model, .notApplicable) }
            if hit.rest.isEmpty { return finish(model, truncated ? .unreadable : .unset) }
            if truncated { return finish(model, .unreadable) }
            if let level = levelOf(hit.rest, parameter: parameter, maxSuffix: maxSuffix) { return finish(model, .level(level)) }
            return finish(model, .unreadable)
        }
        if truncated, norm.count >= 3 {
            let matches = catalog.filter { EffortLabel.normalize($0.displayName).hasPrefix(norm) }
            if matches.count == 1, let only = matches.first {
                return finish(.known(id: only.id, name: only.displayName), .unreadable)
            }
        }
        if norm == "auto" || norm.hasPrefix("auto ") { return finish(.auto, .notApplicable) }
        if isEffortOnly(norm, catalog: catalog, maxSuffix: maxSuffix) {
            return finish(.compact, .unreadable, compact: maxSuffix ? norm + " max" : norm)
        }
        return finish(.unknown, .unreadable)
    }

    /// Level of `rest` among the parameter's values; a glass "MAX" suffix is not a level unless the
    /// parameter really has one called "max" and nothing else matches.
    public static func levelOf(_ rest: String, parameter: EffortParameter, maxSuffix: Bool) -> Int? {
        if let level = EffortLabel.level(in: rest, parameter: parameter) { return level }
        if maxSuffix { return EffortLabel.level(in: rest + " max", parameter: parameter) }
        return nil
    }

    /// Resolves a compact variant's effort text against the levels of a known model.
    public static func compactLevel(_ text: String?, model: CursorModel?) -> BarEffort {
        guard let text, let parameter = model?.effort else { return .unreadable }
        if let level = EffortLabel.level(in: EffortLabel.normalize(text), parameter: parameter) { return .level(level) }
        return .unreadable
    }

    private static func longestModelPrefix(of norm: String, in catalog: [CursorModel]) -> (model: CursorModel, rest: String)? {
        var best: (model: CursorModel, length: Int)?
        for model in catalog {
            let name = EffortLabel.normalize(model.displayName)
            guard !name.isEmpty, norm == name || norm.hasPrefix(name + " ") else { continue }
            if best == nil || name.count > best!.length { best = (model, name.count) }
        }
        guard let found = best else { return nil }
        let rest = String(norm.dropFirst(found.length)).trimmingCharacters(in: .whitespaces)
        return (found.model, rest)
    }

    private static func isEffortOnly(_ norm: String, catalog: [CursorModel], maxSuffix: Bool) -> Bool {
        for model in catalog {
            guard let parameter = model.effort else { continue }
            for index in parameter.values.indices where EffortLabel.names(of: parameter, at: index).contains(norm) { return true }
        }
        return false
    }

    /// "Claude Sonnet 5.5 + 2" -> "Claude Sonnet 5.5".
    static func stripMoreCount(_ text: String) -> String {
        guard let plus = text.lastIndex(of: "+") else { return text }
        let tail = text[text.index(after: plus)...].trimmingCharacters(in: .whitespaces)
        guard !tail.isEmpty, tail.allSatisfy(\.isNumber) else { return text }
        return String(text[..<plus]).trimmingCharacters(in: .whitespaces)
    }
}
