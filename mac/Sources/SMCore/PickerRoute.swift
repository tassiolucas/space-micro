import Foundation

/// Route B (the Agents window's model picker, driven through Accessibility) can fail in ways nobody
/// can fix at runtime. After `maxConsecutiveFailures` failures in a row it is switched off for the
/// session so later knob turns do not pay for it; an app restart (or the config flag) brings it back.
public struct PickerRouteHealth: Equatable, Sendable {
    public static let maxConsecutiveFailures = 2

    public private(set) var consecutiveFailures = 0
    public private(set) var disabled = false

    public init() {}

    public mutating func recordSuccess() { consecutiveFailures = 0 }

    /// Returns true when this failure disabled the route.
    @discardableResult
    public mutating func recordFailure() -> Bool {
        consecutiveFailures += 1
        if consecutiveFailures >= Self.maxConsecutiveFailures, !disabled {
            disabled = true
            return true
        }
        return false
    }
}

/// Recognising the picker's menus and rows from their Accessibility text.
public enum PickerMenuMatch {
    /// The picker's root menu: description "<model name> parameters".
    public static func isRootMenu(description: String) -> Bool {
        EffortLabel.normalize(description).hasSuffix(" parameters")
    }

    /// The parameter's submenu: description "<Parameter title> options" ("Effort options").
    public static func isOptionsMenu(description: String, parameter: EffortParameter) -> Bool {
        let normalized = EffortLabel.normalize(description)
        guard normalized.hasSuffix(" options") else { return false }
        let head = String(normalized.dropLast(" options".count))
        return EffortPickerMatch.parameterNames(parameter).contains(head)
    }

    /// A root-menu row that opens the parameter's values: its text starts with the parameter title.
    public static func isParameterRow(_ text: String, parameter: EffortParameter) -> Bool {
        EffortPickerMatch.isParameterEntry(text, parameter: parameter)
    }

    /// A submenu row for exactly the wanted level.
    public static func isValueRow(_ text: String, parameter: EffortParameter, index: Int) -> Bool {
        EffortPickerMatch.isValueItem(text, parameter: parameter, index: index)
    }
}

/// What the picker route did, stage by stage, for the trace and the health counter.
public struct PickerOutcome: Equatable, Sendable {
    public var ok = false
    /// The bar reading showed the target level afterwards (false = delivered but not confirmed).
    public var confirmed = false
    public var steps: [String] = []
    public var failure: String?

    public init() {}
}
