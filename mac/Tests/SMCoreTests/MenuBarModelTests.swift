import XCTest
@testable import SMCore

final class MenuBarModelTests: XCTestCase {
    private func connected(battery: Int? = 82) -> StatusStripModel {
        StatusStripModel(deviceName: "Space Micro", transport: "USB", cursorLinked: true,
                         modelLabel: "Claude Sonnet 5.5", modeLabel: "Plan", modeRGB: 0x3B82F6,
                         effortIndex: 2, effortCount: 4, battery: battery, ideName: "Cursor")
    }

    // MARK: Header

    func testConnectedLineShowsTransportAndBattery() {
        let menu = MenuBarModel(MenuBarInput(status: connected()))
        XCTAssertEqual(menu.connectionLine, "USB · 82%")
        XCTAssertEqual(menu.connectionTone, .ok)
        XCTAssertEqual(menu.title, "Space Micro")
    }

    func testConnectedWithoutBatteryShowsTransportOnly() {
        XCTAssertEqual(MenuBarModel(MenuBarInput(status: connected(battery: nil))).connectionLine, "USB")
    }

    func testConnectedWithoutTransportFallsBackToDeviceName() {
        let status = StatusStripModel(deviceName: "Space Micro")
        XCTAssertEqual(MenuBarModel(MenuBarInput(status: status)).connectionLine, "Space Micro")
    }

    func testDisconnectedHeader() {
        let menu = MenuBarModel(MenuBarInput())
        XCTAssertEqual(menu.connectionLine, MenuBarStrings.disconnected)
        XCTAssertEqual(menu.connectionTone, .off)
    }

    // MARK: Profiles

    func testChipsMarkTheActiveProfileAndUseNames() {
        let menu = MenuBarModel(MenuBarInput(status: connected(), activeProfile: 2,
                                             profileNames: ["Dia a dia", "Revisão", "Perfil 3"]))
        XCTAssertEqual(menu.profileChips.map(\.number), [1, 2, 3])
        XCTAssertEqual(menu.profileChips.map(\.name), ["Dia a dia", "Revisão", "Perfil 3"])
        XCTAssertEqual(menu.profileChips.map(\.isActive), [false, true, false])
        XCTAssertTrue(menu.profileChips.allSatisfy(\.isEnabled))
    }

    func testChipsAreDisabledWithoutTheKeyboard() {
        let menu = MenuBarModel(MenuBarInput(activeProfile: 1, profileNames: ["A", "B", "C"]))
        XCTAssertTrue(menu.profileChips.allSatisfy { !$0.isEnabled })
    }

    func testMissingProfileNamesFallBackToNumberedNames() {
        let menu = MenuBarModel(MenuBarInput(profileNames: ["Só um"]))
        XCTAssertEqual(menu.profileChips.map(\.name), ["Só um", "Perfil 2", "Perfil 3"])
    }

    func testOutOfRangeActiveProfileMarksNoChip() {
        let menu = MenuBarModel(MenuBarInput(activeProfile: 7))
        XCTAssertFalse(menu.profileChips.contains { $0.isActive })
    }

    // MARK: Status card

    func testStatusCardReadsLiveState() {
        let menu = MenuBarModel(MenuBarInput(status: connected(), effortSummary: "High", lastHookNote: "stop"))
        XCTAssertEqual(menu.ideText, "Cursor")
        XCTAssertEqual(menu.modelText, "Claude Sonnet 5.5")
        XCTAssertEqual(menu.modeText, "Plan")
        XCTAssertEqual(menu.modeRGB, 0x3B82F6)
        XCTAssertEqual(menu.effortText, "High")
        XCTAssertEqual(menu.effortPillCount, 4)
        XCTAssertEqual(menu.litEffortPills, 3)
        XCTAssertEqual(menu.lastHookText, "stop")
        XCTAssertNil(menu.cursorHint)
    }

    func testEffortPillsUseTheSameScaleAsTheStatusStrip() {
        let status = connected()
        let menu = MenuBarModel(MenuBarInput(status: status))
        for n in 0..<4 { XCTAssertEqual(menu.effortPillRGB(n), status.effortPillRGB(n)) }
        XCTAssertEqual(menu.effortPillRGB(0), EffortRamp.color(index: 0, count: 4))
    }

    func testConfiguredEffortColoursWin() {
        var status = connected()
        status.effortLevelColors = [0x111111, 0x222222, 0x333333, 0x444444]
        XCTAssertEqual(MenuBarModel(MenuBarInput(status: status)).effortPillRGB(2), 0x333333)
    }

    func testEmptyStateUsesPlaceholdersAndCursorHint() {
        let menu = MenuBarModel(MenuBarInput())
        XCTAssertEqual(menu.ideText, MenuBarStrings.placeholder)
        XCTAssertEqual(menu.modelText, MenuBarStrings.placeholder)
        XCTAssertNil(menu.modeText)
        XCTAssertEqual(menu.modeRGB, MenuBarModel.unknownModeRGB)
        XCTAssertEqual(menu.effortText, MenuBarStrings.placeholder)
        XCTAssertEqual(menu.effortPillCount, 0)
        XCTAssertEqual(menu.cursorHint, ConfigStrings.openCursorBanner)
    }

    // MARK: Alerts and footer

    func testNoAlertsWhenPermissionsAreGranted() {
        XCTAssertEqual(MenuBarModel(MenuBarInput()).alerts, [])
    }

    func testAlertsListMissingPermissionsInOrder() {
        let menu = MenuBarModel(MenuBarInput(accessibilityOK: false, inputMonitoringOK: false))
        XCTAssertEqual(menu.alerts, [.accessibility, .inputMonitoring])
        XCTAssertTrue(MenuAlert.accessibility.hasAction)
        XCTAssertFalse(MenuAlert.inputMonitoring.hasAction)
        XCTAssertEqual(MenuAlert.accessibility.title, "Permitir Acessibilidade…")
    }

    func testFooterNoteIgnoresBlankMessages() {
        XCTAssertNil(MenuBarModel(MenuBarInput(lastMessage: "  \n")).footerNote)
        XCTAssertEqual(MenuBarModel(MenuBarInput(lastMessage: "Hooks instalados")).footerNote, "Hooks instalados")
    }

    // MARK: Diagnostics (nothing from the previous menu may be lost)

    func testDiagnosticsKeepEveryPreviousEntryInOrder() {
        let input = MenuBarInput(hooksInstalled: false, liveSourceText: EffortDiagnosticsStrings.sourceBar)
        let titles = MenuBarModel(input).diagnostics.map { $0.title(input) }
        XCTAssertEqual(titles, [
            "Instalar hooks", "Instalar extensão", "Editar config.json", "Recarregar config.json",
            "Qual conversa está em foco? (copia o resultado)", EffortDiagnosticsStrings.sourceBar,
            "Copiar log de sincronia", "Mostrar painel de sincronia", "Exportar árvore de Acessibilidade do Cursor",
            "Listar comandos do Cursor (via extensão)", "Bipar teclado", "Abrir no login",
        ])
    }

    func testHooksEntrySaysReinstallOnceInstalled() {
        XCTAssertEqual(MenuDiagnostic.installHooks.title(MenuBarInput(hooksInstalled: true)), "Reinstalar hooks")
    }

    func testDiagnosticKinds() {
        XCTAssertEqual(MenuDiagnostic.allCases.filter(\.isInformational), [.liveSource])
        XCTAssertEqual(MenuDiagnostic.allCases.filter(\.isToggle), [.syncPanel, .launchAtLogin])
        XCTAssertEqual(MenuDiagnostic.allCases.filter(\.separatorBefore), [.diagnoseFocus, .launchAtLogin])
        XCTAssertTrue(MenuDiagnostic.allCases.allSatisfy { !$0.symbol.isEmpty })
    }
}

final class LightFrameControlTests: XCTestCase {
    func testLightForControlReadsTheSameFrame() {
        let agent = LightSpec(rgb: 0x3B82F6, brightness: 1)
        let command = LightSpec(rgb: 0x22C55E, brightness: 1)
        let ring = LightSpec(rgb: 0x8B5CF6, brightness: 1)
        var agents = LightFrame.off.agents; agents[1] = agent
        var commands = LightFrame.off.commands; commands[0] = command
        let frame = LightFrame(agents: agents, commands: commands, ring: ring)
        XCTAssertEqual(frame.light(for: .key(1)), agent)
        XCTAssertEqual(frame.light(for: .key(6)), command)
        XCTAssertEqual(frame.light(for: .ring), ring)
        XCTAssertEqual(frame.light(for: .knob), .off)
        XCTAssertEqual(frame.light(for: .joystick), .off)
        XCTAssertEqual(frame.light(for: .touch), .off)
        XCTAssertEqual(frame.light(for: .key(99)), .off)
    }

    func testEveryGridCellHasALight() {
        for control in DeviceLayout.cells { _ = LightFrame.off.light(for: control) }
        XCTAssertEqual(DeviceLayout.cells.count, 16)
    }

    func testAccessibilityStringsOfThePanel() {
        XCTAssertEqual(MenuBarStrings.disclosure(expanded: true), "aberto")
        XCTAssertEqual(MenuBarStrings.disclosure(expanded: false), "fechado")
        XCTAssertEqual(MenuBarStrings.effortPills(lit: 3, of: 5), "3 de 5")
        XCTAssertFalse(MenuBarStrings.activeOnKeyboard.isEmpty)
    }
}
