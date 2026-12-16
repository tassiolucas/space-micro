import SMCore

/// Read-only adapters from `AppModel` to the pure SMCore view-models of the status strip and the
/// menu-bar panel, plus the dispatch of the panel's diagnostic entries. Only existing published
/// state and existing intents are used here.
extension AppModel {
    /// Live state shown by the status strip (configuration window) and the menu-bar panel.
    var statusStrip: StatusStripModel {
        let level = effortLevel
        return StatusStripModel(
            deviceName: device?.product, transport: device?.transport,
            cursorLinked: ideLinked, modelLabel: modelLabel,
            modeLabel: currentMode?.label, modeRGB: modeRGB,
            effortIndex: level.index, effortCount: level.count,
            effortLevelColors: effortLevelColors, battery: battery,
            ideName: activeIDEName, targetIDEName: targetIDEName,
            extensionConnected: extensionConnected)
    }

    var menuBarModel: MenuBarModel {
        MenuBarModel(MenuBarInput(
            status: statusStrip, activeProfile: activeProfile,
            profileNames: profiles.profiles.map(\.name),
            effortSummary: effortSummary, lastHookNote: lastHookNote, lastMessage: lastMessage,
            accessibilityOK: accessibilityOK, inputMonitoringOK: inputMonitoringOK,
            hooksInstalled: hooksInstalled, liveSourceText: liveSourceText))
    }

    /// Runs a diagnostic entry of the panel (the toggle and the read-only line are handled by the view).
    func runDiagnostic(_ diagnostic: MenuDiagnostic) {
        switch diagnostic {
        case .installHooks: installHooks()
        case .installExtension: installExtension()
        case .editConfig: openConfig()
        case .reloadConfig: reloadConfig()
        case .diagnoseFocus: diagnoseFocus()
        case .copyEffortLog: copyEffortLog()
        case .exportAXTree: exportAXTree()
        case .discoverCommands: discoverCommands()
        case .beep: beep(2200, 120)
        case .liveSource, .syncPanel, .launchAtLogin: break
        }
    }
}
