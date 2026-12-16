import Foundation

/// Raw app state the menu-bar panel needs (no UI types, so the mapping below is testable).
public struct MenuBarInput: Equatable, Sendable {
    /// Same live state the configuration window's status strip shows.
    public var status: StatusStripModel
    /// Profile active on the keyboard (1...3).
    public var activeProfile: Int
    /// Names of profiles 1...3, in order.
    public var profileNames: [String]
    /// Effort level name as Cursor shows it ("High"), nil when unknown.
    public var effortSummary: String?
    public var lastHookNote: String
    public var lastMessage: String
    public var accessibilityOK: Bool
    public var inputMonitoringOK: Bool
    public var hooksInstalled: Bool
    /// "Fonte ao vivo: ..." line of the diagnostics list.
    public var liveSourceText: String

    public init(status: StatusStripModel = StatusStripModel(), activeProfile: Int = 1, profileNames: [String] = [],
                effortSummary: String? = nil, lastHookNote: String = "—", lastMessage: String = "",
                accessibilityOK: Bool = true, inputMonitoringOK: Bool = true, hooksInstalled: Bool = false,
                liveSourceText: String = EffortDiagnosticsStrings.sourceNone) {
        self.status = status; self.activeProfile = activeProfile; self.profileNames = profileNames
        self.effortSummary = effortSummary; self.lastHookNote = lastHookNote; self.lastMessage = lastMessage
        self.accessibilityOK = accessibilityOK; self.inputMonitoringOK = inputMonitoringOK
        self.hooksInstalled = hooksInstalled; self.liveSourceText = liveSourceText
    }
}

/// One chip of the profile switcher.
public struct MenuProfileChip: Equatable, Sendable, Identifiable {
    public var number: Int
    public var name: String
    /// Active on the keyboard right now (selected chip + green dot).
    public var isActive: Bool
    /// Switching needs the keyboard: the firmware owns the active profile.
    public var isEnabled: Bool
    public var id: Int { number }
}

/// A permission the app still lacks, with whether the panel can fix it with one click.
public enum MenuAlert: Equatable, Sendable, Identifiable {
    case accessibility
    case inputMonitoring

    public var id: Self { self }
    public var title: String {
        switch self {
        case .accessibility: return MenuBarStrings.allowAccessibility
        case .inputMonitoring: return MenuBarStrings.inputMonitoringTitle
        }
    }
    public var detail: String {
        switch self {
        case .accessibility: return MenuBarStrings.accessibilityDetail
        case .inputMonitoring: return MenuBarStrings.inputMonitoringDetail
        }
    }
    /// Accessibility can be requested from the app; Input Monitoring only in System Settings.
    public var hasAction: Bool { self == .accessibility }
}

/// Entries of the "Diagnóstico" section, in display order. `separatorBefore` groups them like
/// the previous native submenu did.
public enum MenuDiagnostic: Equatable, Sendable, Identifiable, CaseIterable {
    case installHooks, installExtension, editConfig, reloadConfig
    case diagnoseFocus, liveSource, copyEffortLog, syncPanel, exportAXTree, discoverCommands, beep
    case launchAtLogin

    public var id: Self { self }

    public var separatorBefore: Bool { self == .diagnoseFocus || self == .launchAtLogin }

    /// Read-only line (the live source), shown but not clickable.
    public var isInformational: Bool { self == .liveSource }

    /// Toggle rather than a button.
    public var isToggle: Bool { self == .syncPanel || self == .launchAtLogin }

    public func title(_ input: MenuBarInput) -> String {
        switch self {
        case .installHooks: return input.hooksInstalled ? MenuBarStrings.reinstallHooks : MenuBarStrings.installHooks
        case .installExtension: return MenuBarStrings.installExtension
        case .editConfig: return MenuBarStrings.editConfig
        case .reloadConfig: return MenuBarStrings.reloadConfig
        case .diagnoseFocus: return MenuBarStrings.diagnoseFocus
        case .liveSource: return input.liveSourceText
        case .copyEffortLog: return EffortDiagnosticsStrings.copyLogMenu
        case .syncPanel: return MenuBarStrings.showSyncPanel
        case .exportAXTree: return MenuBarStrings.exportAXTree
        case .discoverCommands: return MenuBarStrings.discoverCommands
        case .beep: return MenuBarStrings.beep
        case .launchAtLogin: return MenuBarStrings.launchAtLogin
        }
    }

    /// SF Symbol of the row.
    public var symbol: String {
        switch self {
        case .installHooks: return "link"
        case .installExtension: return "puzzlepiece.extension"
        case .editConfig: return "doc.text"
        case .reloadConfig: return "arrow.clockwise"
        case .diagnoseFocus: return "scope"
        case .liveSource: return "dot.radiowaves.left.and.right"
        case .copyEffortLog: return "doc.on.clipboard"
        case .syncPanel: return "waveform.path.ecg"
        case .exportAXTree: return "list.bullet.indent"
        case .discoverCommands: return "terminal"
        case .beep: return "speaker.wave.2"
        case .launchAtLogin: return "power"
        }
    }
}

/// What the menu-bar panel shows for a given app state. Pure: same input, same panel.
public struct MenuBarModel: Equatable, Sendable {
    public let input: MenuBarInput

    public init(_ input: MenuBarInput) { self.input = input }

    public var status: StatusStripModel { input.status }

    // MARK: Header

    public var title: String { ConfigStrings.windowTitle }
    public var connectionTone: StatusTone { status.connectionTone }
    /// "USB · 82%" when connected, "Teclado desconectado" otherwise.
    public var connectionLine: String {
        guard status.deviceConnected else { return MenuBarStrings.disconnected }
        let parts = [status.transport ?? status.deviceName, status.batteryText].compactMap { $0 }
        return parts.isEmpty ? MenuBarStrings.connected : parts.joined(separator: " · ")
    }

    // MARK: Profiles

    public var profileChips: [MenuProfileChip] {
        (1...ProfileSet.profileCount).map { n in
            let name = input.profileNames.indices.contains(n - 1) ? input.profileNames[n - 1] : "Perfil \(n)"
            return MenuProfileChip(number: n, name: name, isActive: n == input.activeProfile,
                                   isEnabled: status.deviceConnected)
        }
    }

    // MARK: Live status card

    public var ideText: String { status.ideName ?? MenuBarStrings.placeholder }
    public var modelText: String { status.modelLabel ?? MenuBarStrings.placeholder }
    public var modeText: String? { status.modeLabel }
    public var modeRGB: UInt32 { status.modeRGB ?? MenuBarModel.unknownModeRGB }
    /// Effort name next to the pills; placeholder when Cursor shows none.
    public var effortText: String { input.effortSummary ?? MenuBarStrings.placeholder }
    public var effortPillCount: Int { status.effortPillCount }
    public var litEffortPills: Int { status.litEffortPills }
    public func effortPillRGB(_ n: Int) -> UInt32 { status.effortPillRGB(n) }
    public var lastHookText: String { input.lastHookNote }
    /// Banner shown in the card when the Cursor bridge is not linked.
    public var cursorHint: String? { status.cursorLinked ? nil : ConfigStrings.openCursorBanner }

    // MARK: Permissions and messages

    public var alerts: [MenuAlert] {
        var list: [MenuAlert] = []
        if !input.accessibilityOK { list.append(.accessibility) }
        if !input.inputMonitoringOK { list.append(.inputMonitoring) }
        return list
    }

    /// Last app message (feedback of a diagnostic action), nil when empty.
    public var footerNote: String? {
        let text = input.lastMessage.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? nil : text
    }

    public var diagnostics: [MenuDiagnostic] { MenuDiagnostic.allCases }

    /// Grey used for an unknown mode (design 2.3).
    public static let unknownModeRGB: UInt32 = 0x94A3B8
    /// Width of the panel in points.
    public static let panelWidth: Double = 320
}
