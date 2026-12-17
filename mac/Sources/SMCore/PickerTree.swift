import Foundation

/// One element of an opened picker menu, as plain values (the Accessibility layer fills it).
/// `parent` is the index of the parent node in the same list (nil for the root).
public struct PickerNode: Equatable, Sendable {
    public var role: String
    public var subrole: String
    public var title: String
    public var description: String
    public var value: String
    public var identifier: String
    /// Static texts found right below the element (its visible label when the fields above are empty).
    public var texts: [String]
    public var depth: Int
    public var parent: Int?

    public init(role: String, subrole: String = "", title: String = "", description: String = "", value: String = "",
                identifier: String = "", texts: [String] = [], depth: Int = 0, parent: Int? = nil) {
        self.role = role; self.subrole = subrole; self.title = title; self.description = description
        self.value = value; self.identifier = identifier; self.texts = texts; self.depth = depth; self.parent = parent
    }

    /// The labels the element can be recognised by, normalized: each own field, then its texts joined.
    var labels: [String] {
        var out = [title, description, value].map(EffortLabel.normalize)
        out.append(EffortLabel.normalize(texts.joined(separator: " ")))
        return out.filter { !$0.isEmpty }
    }

    /// The identifier split into words ("effort-option-high" -> "effort option high").
    var identifierWords: String { EffortLabel.normalize(identifier) }
}

/// Tolerant recognition of the rows of Cursor's model picker in the Agents window, whatever shape the
/// menu takes: rows directly in the menu or nested in groups, menu items or radio buttons, labels in the
/// description, title, value, identifier or static texts below, English or localized names. Pure.
public enum PickerRowMatch {
    static let menuRole = "AXMenu"

    /// Roles that can be pressed, best first; anything else ranks after them.
    static let roleRank: [String: Int] = [
        "AXMenuItem": 0, "AXRadioButton": 0, "AXCheckBox": 1, "AXButton": 1, "AXPopUpButton": 1, "AXMenuButton": 1,
        "AXCell": 2, "AXRow": 2, "AXGroup": 3, "AXStaticText": 4,
    ]
    static let subroleRank: [String: Int] = ["AXMenuItemRadio": -1]

    /// Localized names of the levels (Cursor follows the system language in some builds).
    static let levelAliases: [String: [String]] = [
        "none": ["nenhum", "ninguno", "off"],
        "minimal": ["mínimo", "minimo", "mínima", "minima"],
        "low": ["baixo", "baixa", "bajo", "baja"],
        "medium": ["médio", "medio", "média", "media", "med"],
        "high": ["alto", "alta"],
        "xhigh": ["extra high", "extra alto", "extra alta", "muito alto", "very high", "x high"],
        "extra high": ["extra alto", "extra alta", "muito alto", "very high", "xhigh", "x high"],
        "max": ["máximo", "maximo", "máxima", "maxima", "maximum"],
    ]
    /// Localized names of the parameter row (tried only when the catalog's own names match nothing).
    static let parameterAliases = ["esforço", "esforco", "raciocínio", "raciocinio", "razonamiento", "reasoning effort"]

    /// Every normalized name the level `index` of `parameter` can show up as.
    public static func levelNames(parameter: EffortParameter, index: Int) -> [String] {
        var names = EffortPickerMatch.itemTexts(parameter: parameter, index: index)
        for name in names { names.append(contentsOf: (levelAliases[name] ?? []).map(EffortLabel.normalize)) }
        var seen = Set<String>()
        return names.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// Normalized names of the parameter row: the catalog's ("effort", "reasoning", its title and id) first,
    /// then localized names.
    public static func parameterNames(_ parameter: EffortParameter) -> [String] {
        var names = EffortPickerMatch.parameterNames(parameter)
        names.append(contentsOf: parameterAliases.map(EffortLabel.normalize))
        var seen = Set<String>()
        return names.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// The node is the parameter's own row: a label equal to a parameter name or starting with it
    /// ("Effort", "Effort High", "Effort ›"), or an identifier mentioning it.
    public static func isParameterRow(_ node: PickerNode, parameter: EffortParameter) -> Bool {
        isParameterRow(node, names: parameterNames(parameter), parameter: parameter)
    }

    static func isParameterRow(_ node: PickerNode, names: [String], parameter: EffortParameter) -> Bool {
        if node.role == menuRole { return false }   // "Effort options" is the submenu, not the row opening it
        if node.labels.contains(where: { label in names.contains { label == $0 || label.hasPrefix($0 + " ") } }) { return true }
        let id = node.identifierWords
        return !id.isEmpty && names.contains { id == $0 || id.hasPrefix($0 + " ") || id.contains(" " + $0) }
            && !isValueIdentifier(id, parameter: parameter)
    }

    /// The node names exactly the wanted level (a label equal to one of its names, or an identifier ending
    /// with its value: "effort-option-high").
    public static func isValueRow(_ node: PickerNode, parameter: EffortParameter, index: Int) -> Bool {
        let names = levelNames(parameter: parameter, index: index)
        guard !names.isEmpty else { return false }
        if node.labels.contains(where: { names.contains($0) }) { return true }
        let id = node.identifierWords
        guard !id.isEmpty, parameter.values.indices.contains(index) else { return false }
        let value = EffortLabel.normalize(parameter.values[index])
        return !value.isEmpty && (id == value || id.hasSuffix(" " + value))
    }

    private static func isValueIdentifier(_ id: String, parameter: EffortParameter) -> Bool {
        parameter.values.contains { value in
            let v = EffortLabel.normalize(value)
            return !v.isEmpty && id.hasSuffix(" " + v)
        }
    }

    /// The best node for the parameter row (pressable roles first, then the shallowest), or nil.
    public static func parameterRow(in nodes: [PickerNode], parameter: EffortParameter) -> Int? {
        let own = EffortPickerMatch.parameterNames(parameter)
        if let hit = best(nodes.indices.filter { isParameterRow(nodes[$0], names: own, parameter: parameter) }, in: nodes) {
            return hit
        }
        return best(nodes.indices.filter { isParameterRow(nodes[$0], parameter: parameter) }, in: nodes)
    }

    /// The best node for the wanted level. A node inside (or equal to) the parameter row is never a value
    /// row: "Effort · High" shows the current level but pressing it opens the submenu.
    public static func valueRow(in nodes: [PickerNode], parameter: EffortParameter, index: Int) -> Int? {
        let candidates = nodes.indices.filter { i in
            isValueRow(nodes[i], parameter: parameter, index: index)
                && !isParameterRow(nodes[i], parameter: parameter)
                && !hasAncestor(i, in: nodes, where: { isParameterRow($0, parameter: parameter) })
        }
        return best(candidates, in: nodes)
    }

    /// An ancestor up to the nearest menu satisfies `matches` (a submenu nested in a row is its own scope).
    static func hasAncestor(_ index: Int, in nodes: [PickerNode], where matches: (PickerNode) -> Bool) -> Bool {
        var current = nodes[index].parent
        var guardSteps = 0
        while let p = current, nodes.indices.contains(p), guardSteps < 64 {
            if nodes[p].role == menuRole { return false }
            if matches(nodes[p]) { return true }
            current = nodes[p].parent
            guardSteps += 1
        }
        return false
    }

    static func rank(_ node: PickerNode) -> Int {
        (roleRank[node.role] ?? 5) * 2 + (subroleRank[node.subrole] ?? 0)
    }

    private static func best(_ candidates: [Int], in nodes: [PickerNode]) -> Int? {
        candidates.min { a, b in
            let ra = rank(nodes[a]), rb = rank(nodes[b])
            if ra != rb { return ra < rb }
            if nodes[a].depth != nodes[b].depth { return nodes[a].depth < nodes[b].depth }
            return a < b
        }
    }
}

/// A compact dump of an opened picker for the field log (`PICKER-DUMP`): one line per node, indented by
/// depth, with role, subrole, title, description, value, identifier and texts (empty fields left out).
public enum PickerDump {
    public static let maxNodes = 80
    public static let maxDepth = 6
    public static let fieldLimit = 40

    public static func lines(_ nodes: [PickerNode]) -> [String] {
        let kept = nodes.filter { $0.depth <= maxDepth }
        var out = kept.prefix(maxNodes).map(line)
        if kept.count > maxNodes { out.append("… +\(kept.count - maxNodes) nodes") }
        return out
    }

    static func line(_ node: PickerNode) -> String {
        var parts = [node.subrole.isEmpty ? node.role : "\(node.role)/\(node.subrole)"]
        func add(_ key: String, _ text: String) {
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            let short = trimmed.count > fieldLimit ? String(trimmed.prefix(fieldLimit)) + "…" : trimmed
            parts.append("\(key)='\(short)'")
        }
        add("t", node.title)
        add("d", node.description)
        add("v", node.value)
        add("id", node.identifier)
        add("x", node.texts.joined(separator: " | "))
        return String(repeating: "  ", count: max(0, node.depth)) + parts.joined(separator: " ")
    }
}
