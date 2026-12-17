import Foundation

/// Route B (the Agents window's model picker, driven through Accessibility) can fail in ways nobody
/// can fix at runtime. After `maxConsecutiveFailures` failures in a row it rests for `cooldownMs` so the
/// next knob turns do not pay for it, then it is tried again (it used to stay off until the app restarted,
/// which left every later turn on the visible forward cycle).
public struct PickerRouteHealth: Equatable, Sendable {
    public static let maxConsecutiveFailures = 3
    public static let cooldownMs: Int64 = 5_000

    public private(set) var consecutiveFailures = 0
    public private(set) var disabledUntil: Int64?

    public init() {}

    public func isDisabled(now: Int64) -> Bool {
        guard let until = disabledUntil else { return false }
        return now < until
    }

    public mutating func recordSuccess() {
        consecutiveFailures = 0
        disabledUntil = nil
    }

    /// Returns true when this failure starts a cooldown.
    @discardableResult
    public mutating func recordFailure(now: Int64) -> Bool {
        if let until = disabledUntil, now >= until {   // the cooldown is over: a fresh count
            disabledUntil = nil
            consecutiveFailures = 0
        }
        consecutiveFailures += 1
        guard consecutiveFailures >= Self.maxConsecutiveFailures, disabledUntil == nil else { return false }
        disabledUntil = now + Self.cooldownMs
        return true
    }
}

/// Why a direct selection did not happen or did not work (the sync panel's `DIRECT-FAIL <reason>`).
public enum DirectFailReason: String, Equatable, Sendable {
    case directDisabled = "direct-disabled"
    case modelUnknown = "model-unknown"
    case axUnreachable = "ax-unreachable"
    case routeCoolingDown = "picker-cooling-down"
    case focusTooRecent = "ide-focus-too-recent"
    case noRoute = "no-route"
    case notLocated = "bar-not-located"
    case triggerPress = "trigger-press-failed"
    case rootMenuMissing = "root-menu-missing"
    case parameterRowMissing = "parameter-row-missing"
    case optionsMenuMissing = "options-menu-missing"
    case valueRowMissing = "value-row-missing"
    case valuePress = "value-press-failed"
    case notConfirmed = "not-confirmed"
    case setParamsRefused = "setparams-refused"
    case setParamsFailed = "setparams-failed"
}

extension EffortRoutePlan {
    /// Why the Accessibility picker route is left out of the plan (nil = it is in).
    public static func pickerExclusion(directEnabled: Bool, axReachable: Bool, axPickerDisabled: Bool,
                                       cursorFrontLongEnough: Bool) -> DirectFailReason? {
        if !directEnabled { return .directDisabled }
        if !axReachable { return .axUnreachable }
        if axPickerDisabled { return .routeCoolingDown }
        if !cursorFrontLongEnough { return .focusTooRecent }
        return nil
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
    /// The stage that failed, for `DIRECT-FAIL <reason>`.
    public var reason: DirectFailReason?
    /// Attempts made (a failed first open of the menus is retried once).
    public var attempts = 0
    /// The opened picker, node by node, when the rows could not be used (`PickerDump`); empty otherwise.
    public var dump: [String] = []
    /// How the value was reached: "inline" (value row in the root menu) or "submenu".
    public var path: String?

    public init() {}
}
