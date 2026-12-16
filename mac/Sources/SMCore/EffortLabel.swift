import Foundation

/// Reads the effort level out of the text Cursor's UI shows for the composer's model button
/// ("Claude Sonnet 5.5 High"). Pure: the Accessibility layer only supplies the text.
public enum EffortLabel {
    /// Lowercase, `-`/`_` as spaces, symbols (chevrons, bullets) dropped, spaces collapsed.
    public static func normalize(_ text: String) -> String {
        var out = ""
        for ch in text.lowercased() {
            if ch == "-" || ch == "_" { out.append(" ") }
            else if ch.isLetter || ch.isNumber || ch == "." { out.append(ch) }
            else { out.append(" ") }
        }
        return out.split(separator: " ").joined(separator: " ")
    }

    /// Every name a level can show up as: the catalog label, the raw value and spelled-out aliases.
    static func names(of parameter: EffortParameter, at index: Int) -> [String] {
        var names = [normalize(parameter.labels[index]), normalize(parameter.values[index])]
        if names.contains("xhigh") { names.append("extra high") }
        return Array(Set(names.filter { !$0.isEmpty }))
    }

    /// The level whose name ends (or, after the model name, starts) the text; the longest name wins
    /// so "Extra High" is never read as "High". Nil when nothing matches or two levels tie.
    public static func level(in text: String, modelName: String? = nil, parameter: EffortParameter) -> Int? {
        var rest = normalize(text)
        if let modelName {
            let model = normalize(modelName)
            if !model.isEmpty, let range = rest.range(of: model) {
                rest = (String(rest[..<range.lowerBound]) + " " + String(rest[range.upperBound...]))
                    .split(separator: " ").joined(separator: " ")
            }
        }
        guard !rest.isEmpty, parameter.values.count == parameter.labels.count else { return nil }
        var best: (index: Int, length: Int)?
        var tie = false
        for index in parameter.values.indices {
            for name in names(of: parameter, at: index) where matches(rest, name) {
                if let b = best, name.count < b.length { continue }
                if let b = best, name.count == b.length, b.index != index { tie = true; continue }
                best = (index, name.count)
                tie = false
            }
        }
        guard let found = best, !tie else { return nil }
        return found.index
    }

    private static func matches(_ text: String, _ name: String) -> Bool {
        text == name || text.hasSuffix(" " + name) || text.hasPrefix(name + " ")
    }
}

/// Matching of the model picker's items (opened through Accessibility) with the wanted level.
public enum EffortPickerMatch {
    /// Texts a picker item for `parameter.values[index]` can have (normalized).
    public static func itemTexts(parameter: EffortParameter, index: Int) -> [String] {
        guard parameter.values.indices.contains(index), parameter.labels.indices.contains(index) else { return [] }
        return EffortLabel.names(of: parameter, at: index)
    }

    /// The item's own text is exactly one of the wanted level's names.
    public static func isValueItem(_ text: String, parameter: EffortParameter, index: Int) -> Bool {
        let normalized = EffortLabel.normalize(text)
        return !normalized.isEmpty && itemTexts(parameter: parameter, index: index).contains(normalized)
    }

    /// Names of the submenu entry that opens the parameter's values ("Effort", "Reasoning", ...).
    public static func parameterNames(_ parameter: EffortParameter) -> [String] {
        var names = ["effort", "reasoning"]
        if let title = parameter.title { names.append(EffortLabel.normalize(title)) }
        names.append(EffortLabel.normalize(parameter.id))
        var seen = Set<String>()
        return names.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The item is the parameter's own entry (equal to a name, or "Effort ›" with an arrow/value after it).
    public static func isParameterEntry(_ text: String, parameter: EffortParameter) -> Bool {
        let normalized = EffortLabel.normalize(text)
        guard !normalized.isEmpty else { return false }
        return parameterNames(parameter).contains { normalized == $0 || normalized.hasPrefix($0 + " ") }
    }
}

/// Which way the app tries to put the knob's target in place, in order.
public enum EffortRoute: String, Equatable, Sendable {
    /// Classic window: `setModelParams` through the bridge (sets the chat's parameters directly).
    case setParams
    /// Agents window: open the model picker through Accessibility and press the level.
    case axPicker
    /// Fallback: cycle one press at a time and watch the label change.
    case step
}

public enum EffortRoutePlan {
    /// Direct routes first, always ending with `.step`. `setParamsRefused` is learned from a bridge
    /// answer of `handled: false` (the Agents window); the command would create a new agent there.
    /// `axPickerDisabled`: the picker route failed twice in a row and is off for the session.
    /// `cursorFrontLongEnough`: Cursor has been frontmost long enough to accept presses on its rows.
    public static func routes(directEnabled: Bool, bridgeSupportsSetParams: Bool, setParamsRefused: Bool,
                              hasSelectedChat: Bool, axReachable: Bool, axPickerDisabled: Bool = false,
                              cursorFrontLongEnough: Bool = true) -> [EffortRoute] {
        guard directEnabled else { return [.step] }
        var out: [EffortRoute] = []
        if bridgeSupportsSetParams, !setParamsRefused, hasSelectedChat { out.append(.setParams) }
        if axReachable, !axPickerDisabled, cursorFrontLongEnough { out.append(.axPicker) }
        out.append(.step)
        return out
    }
}

/// The parameter list `setModelParams` sends: Cursor replaces the model's whole list, so every
/// current value is kept and only the effort one changes. Every value is a string.
public enum ModelParams {
    public static func list(current: [String: String], effortID: String, value: String) -> [[String: String]] {
        var merged = current
        merged[effortID] = value
        return merged.keys.sorted().map { ["id": $0, "value": merged[$0] ?? ""] }
    }
}
