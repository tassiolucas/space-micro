import XCTest
@testable import SMCore

final class ProfileMigrationV2Tests: XCTestCase {
    func testVersion1FileLoadsWithAutomaticRingAndIsMarkedMigrated() {
        let keys = (0..<13).map { _ in #"{"action":"none"}"# }.joined(separator: ",")
        let profile = #"{"name":"A","keys":[\#(keys)],"knobPress":{"action":"enter"}}"#
        let json = #"{"version":1,"profiles":[\#(profile),\#(profile),\#(profile)]}"#
        let loaded = ProfileStore.load(Data(json.utf8))
        XCTAssertTrue(loaded.migrated)
        XCTAssertEqual(loaded.set.version, ProfileSet.currentVersion)
        XCTAssertEqual(loaded.set.profiles[0].name, "A")
    }

    func testCurrentFileRoundTripsWithoutMigration() throws {
        let loaded = ProfileStore.load(try ProfileStore.encode(.default))
        XCTAssertEqual(loaded.set, .default)
        XCTAssertFalse(loaded.migrated)
    }

    /// Field bug (16/12/2026): a v5 profiles.json still carried `"ringRGB": 16777215` from the old ring colour
    /// picker, so the ring stayed white whatever the effort. The stale colour is dropped and the file re-saved.
    func testStaleFixedRingColourIsDroppedAndTheFileIsResaved() throws {
        let profile = #"{"name":"A","keys":[],"knobPress":{"action":"enter"},"ringRGB":16777215}"#
        let json = #"{"version":5,"profiles":[\#(profile),\#(profile),\#(profile)]}"#
        let loaded = ProfileStore.load(Data(json.utf8))
        XCTAssertTrue(loaded.migrated, "re-saved so the stale key leaves the file")
        let text = String(decoding: try ProfileStore.encode(loaded.set), as: UTF8.self)
        XCTAssertFalse(text.contains("ringRGB"))
        for p in loaded.set.profiles {
            XCTAssertEqual(LightFrameBuilder.frame(LightState(profile: p, slots: SlotManager(), effortRGB: 0x22C55E)).ringRGB, 0x22C55E)
        }
    }
}

final class KeyLightsProfileColourTests: XCTestCase {
    func testDynamicColourWinsForEffortAndModeKeys() {
        var p = Profile.cursorDefault(name: "p")
        p.keys[6].rgb = 0x111111
        let l = KeyLights.lights(profile: p, effortRGB: 0xEF4444, modeRGB: 0x22C55E)
        XCTAssertEqual(l[0].rgb, 0x22C55E)
    }

    func testCommandKeysStayOffWithoutLiveReading() {
        var p = Profile.cursorDefault(name: "p")
        p.keys[6].rgb = 0x111111; p.keys[7].rgb = 0x333333
        let l = KeyLights.lights(profile: p, effortRGB: nil, modeRGB: nil)
        XCTAssertEqual(l[0], .off)
        XCTAssertEqual(l[1], .off)
        XCTAssertEqual(l[3], .off)
    }

    func testAgentLightsAlwaysFollowStatusColors() {
        var p = Profile.cursorDefault(name: "p")
        p.keys[0].rgb = 0xEC4899; p.keys[1].rgb = 0xEC4899
        var slots = SlotManager()
        XCTAssertEqual(KeyLights.agentLights(profile: p, slots: slots)[0], .off)
        let conv = ResolvedConversation(id: "c1", title: "t", source: .selectedAgent)
        _ = slots.toggle(1, with: conv)
        _ = slots.apply(HookEvent(event: "beforeSubmitPrompt", conversationID: "c1", status: nil), focusedID: nil)
        XCTAssertEqual(slots.slots[1].status, .running)
        XCTAssertEqual(KeyLights.agentLights(profile: p, slots: slots)[1], slots.lights()[1])
    }

    func testBaseRingShowsTheEffortColour() {
        XCTAssertEqual(KeyLights.ring(effortRGB: 0x3B82F6), LightSpec(rgb: 0x3B82F6, brightness: KeyLights.ringBrightness))
        XCTAssertEqual(KeyLights.ring(effortRGB: nil), .off, "no effort: nothing to show")
    }
}

final class DeviceLayoutTests: XCTestCase {
    func testGridMatchesTheRealDevice() {
        XCTAssertEqual(DeviceLayout.grid.count, 4)
        XCTAssertTrue(DeviceLayout.grid.allSatisfy { $0.count == 4 })
        XCTAssertEqual(DeviceLayout.grid[0], [.knob, .key(0), .key(1), .joystick])
        XCTAssertEqual(DeviceLayout.grid[3].first, .touch)
        XCTAssertEqual(DeviceLayout.cells.compactMap(\.keyIndex).sorted(), Array(0..<13))
    }

    func testShortIDsAndKinds() {
        XCTAssertEqual(ControlID.key(0).shortID, "AG00")
        XCTAssertEqual(ControlID.key(5).shortID, "AG05")
        XCTAssertEqual(ControlID.key(6).shortID, "ACT06")
        XCTAssertEqual(ControlID.key(12).shortID, "ACT12")
        XCTAssertNil(ControlID.knob.shortID)
        XCTAssertTrue(ControlID.key(3).isAgentKey)
        XCTAssertTrue(ControlID.key(9).isCommandKey)
        XCTAssertTrue(ControlID.ring.hasLED)
        XCTAssertFalse(ControlID.joystick.hasLED)
        XCTAssertNotNil(DeviceLayout.symbolName(forKey: 12))
        XCTAssertNil(DeviceLayout.symbolName(forKey: 2))
    }
}

final class ColorPaletteTests: XCTestCase {
    func testTenSwatchesLastOneIsOff() {
        XCTAssertEqual(ColorPalette.swatches.count, 10)
        XCTAssertNil(ColorPalette.swatches.last?.rgb)
        XCTAssertEqual(ColorPalette.ringSwatches.count, 9)
    }

    func testNames() {
        XCTAssertEqual(ColorPalette.name(for: 0x8B5CF6), "Roxo")
        XCTAssertEqual(ColorPalette.name(for: nil), "Apagado")
        XCTAssertEqual(ColorPalette.name(for: 0x112233), "Personalizada #112233")
    }

    func testEffortMeterHasOnePillPerLevelAndLevelILightsIPills() {
        XCTAssertEqual(EffortMeter.litPills(index: nil, count: 4), 0)
        XCTAssertEqual(EffortMeter.litPills(index: 0, count: 4), 1)   // Low = 1 pill
        XCTAssertEqual(EffortMeter.litPills(index: 1, count: 4), 2)
        XCTAssertEqual(EffortMeter.litPills(index: 3, count: 4), 4)   // Extra High of 4 = 4 pills, not 5
        XCTAssertEqual(EffortMeter.litPills(index: 99, count: 3), 3)
        XCTAssertEqual(EffortMeter.litPills(index: 0, count: 0), 0)
    }

    func testStatusStripPillsFollowTheModelLevelCountAndConfiguredColours() {
        var s = StatusStripModel(effortIndex: 2, effortCount: 4, effortLevelColors: [1, 2, 3, 4])
        XCTAssertEqual(s.effortPillCount, 4)
        XCTAssertEqual(s.litEffortPills, 3)
        XCTAssertEqual(s.effortPillRGB(0), 1)
        XCTAssertEqual(s.effortPillRGB(3), 4)
        s.effortLevelColors = []
        XCTAssertEqual(s.effortPillRGB(0), EffortRamp.color(index: 0, count: 4))
        XCTAssertEqual(StatusStripModel().effortPillCount, 0)
    }
}

final class FunctionCatalogueTests: XCTestCase {
    func testGroupsCoverEveryActionOnce() {
        let all = FunctionCatalogue.groups.flatMap(\.actions)
        XCTAssertEqual(Set(all), Set(ActionID.allCases))
        XCTAssertEqual(all.count, ActionID.allCases.count)
    }

    func testSearchIgnoresCaseAndAccents() {
        let found = FunctionCatalogue.groups(for: .key(7), query: "proximo").flatMap(\.actions)
        XCTAssertEqual(found, [.modeNext])
        XCTAssertEqual(FunctionCatalogue.groups(for: .key(7), query: "ENTER").flatMap(\.actions), [.enter, .cmdEnter, .enterOrAddToChat])
        XCTAssertTrue(FunctionCatalogue.groups(for: .key(7), query: "zzz").isEmpty)
    }

    func testGroupTitleMatchesToo() {
        XCTAssertEqual(FunctionCatalogue.groups(for: .key(7), query: "entrada").first?.title, "Entrada")
    }

    func testKnobDoesNotOfferWhatItCannotRun() {
        let all = FunctionCatalogue.groups(for: .knob).flatMap(\.actions)
        XCTAssertFalse(all.contains(.effort))
        XCTAssertFalse(all.contains(.agentSlotFocus))
        XCTAssertTrue(all.contains(.approve))
    }
}

final class ProfileEditorTests: XCTestCase {
    private func editor() -> ProfileEditor { ProfileEditor(set: .default, editing: 2) }

    func testClickingAProfileOnlyChangesWhatIsEdited() {
        var e = editor()
        e.edit(profile: 3)
        XCTAssertEqual(e.editing, 3)
        e.edit(profile: 9)
        XCTAssertEqual(e.editing, 3)
    }

    func testUseOnKeyboardIsDisabledForTheActiveProfile() {
        let e = editor()
        XCTAssertFalse(e.canActivate(activeOnDevice: 2))
        XCTAssertTrue(e.canActivate(activeOnDevice: 1))
    }

    func testEditsOnlyTouchTheEditedProfile() {
        var e = editor()
        e.setColor(0x8B5CF6, for: .key(0))
        XCTAssertEqual(e.set.profiles[1].keys[0].rgb, 0x8B5CF6)
        XCTAssertNil(e.set.profiles[0].keys[0].rgb)
        XCTAssertNil(e.set.profiles[2].keys[0].rgb)
    }

    func testCustomisedFlagFollowsDifferencesFromTheFactoryMap() {
        var e = editor()
        XCTAssertFalse(e.isCustomized(.key(7)))
        e.setColor(0xEF4444, for: .key(7))
        XCTAssertTrue(e.isCustomized(.key(7)))
        e.reset(.key(7))
        XCTAssertFalse(e.isCustomized(.key(7)))
        e.setAction(.reject, for: .key(8))
        XCTAssertTrue(e.isCustomized(.key(8)))
        e.setAction(.closeOrEscape, for: .key(8))
        XCTAssertFalse(e.isCustomized(.key(8)))
    }

    func testRingHasNoColourOfItsOwn() {
        var e = editor()
        let before = e.profile
        XCTAssertNil(e.chosenColor(for: .ring))
        e.setColor(0x06B6D4, for: .ring)
        XCTAssertEqual(e.profile, before, "the ring always shows the effort colour")
        XCTAssertNil(e.chosenColor(for: .ring))
        XCTAssertFalse(e.isCustomized(.ring))
        e.reset(.ring)
        XCTAssertEqual(e.profile, before)
    }

    func testColourIsMaskedTo24Bits() {
        var e = editor()
        e.setColor(0xFF112233, for: .key(0))
        XCTAssertEqual(e.profile.keys[0].rgb, 0x112233)
    }

    func testChangingActionKeepsTheColourAndCleansParameters() {
        var e = editor()
        e.setColor(0x22C55E, for: .key(10))
        e.setAction(.customShortcut, for: .key(10))
        e.setShortcut("  cmd+shift+k ", for: .key(10))
        XCTAssertEqual(e.profile.keys[10].shortcut, "cmd+shift+k")
        e.setAction(.enter, for: .key(10))
        XCTAssertNil(e.profile.keys[10].shortcut)
        XCTAssertEqual(e.profile.keys[10].rgb, 0x22C55E)
    }

    func testSlotDefaults() {
        var e = editor()
        e.setAction(.agentSlotFocus, for: .key(8))
        XCTAssertEqual(e.profile.keys[8].slot, 0)
        e.setSlot(4, forKey: 8)
        XCTAssertEqual(e.profile.keys[8].slot, 4)
        e.setSlot(9, forKey: 8)
        XCTAssertEqual(e.profile.keys[8].slot, 4)
        e.setAction(.none, for: .key(1))
        e.setAction(.agentSlotFocus, for: .key(1))
        XCTAssertEqual(e.profile.keys[1].slot, 1)
    }

    func testKnobClickEditsAndRejectsUnrunnableActions() {
        var e = editor()
        e.setAction(.approve, for: .knob)
        XCTAssertEqual(e.profile.knobPress.action, .approve)
        XCTAssertTrue(e.isCustomized(.knob))
        e.setAction(.effort, for: .knob)
        XCTAssertEqual(e.profile.knobPress.action, .approve)
        e.reset(.knob)
        XCTAssertEqual(e.profile.knobPress.action, .enter)
    }

    func testRenameIsTrimmedLimitedAndNeverEmpty() {
        var e = editor()
        e.rename(to: "  Revisão  ")
        XCTAssertEqual(e.profile.name, "Revisão")
        e.rename(to: "   ")
        XCTAssertEqual(e.profile.name, "Perfil 2")
        e.rename(to: String(repeating: "x", count: 80))
        XCTAssertEqual(e.profile.name.count, ProfileEditor.maxNameLength)
    }

    func testSelectionRejectsOutOfRangeKeys() {
        var e = editor()
        e.select(.key(3))
        e.select(.key(40))
        XCTAssertEqual(e.selection, .key(3))
        e.select(nil)
        XCTAssertNil(e.selection)
    }

    func testEditsSurviveAnEncodeDecodeCycle() throws {
        var e = editor()
        e.setColor(0x8B5CF6, for: .ring)
        e.setAction(.sideChat, for: .key(11))
        let loaded = ProfileStore.load(try ProfileStore.encode(e.set))
        XCTAssertEqual(loaded.set, e.set)
    }
}

final class StatusStripModelTests: XCTestCase {
    func testDisconnectedDefaults() {
        let s = StatusStripModel()
        XCTAssertEqual(s.connectionText, "Desconectado")
        XCTAssertEqual(s.connectionTone, .off)
        XCTAssertEqual(s.cursorText, "Abra o Cursor")
        XCTAssertEqual(s.litEffortPills, 0)
        XCTAssertNil(s.batteryText)
    }

    func testConnectedText() {
        let s = StatusStripModel(deviceName: "Space Micro", transport: "USB", cursorLinked: true,
                                 effortIndex: 2, effortCount: 5, battery: 82)
        XCTAssertEqual(s.connectionText, "USB · Space Micro")
        XCTAssertEqual(s.cursorTone, .ok)
        XCTAssertEqual(s.litEffortPills, 3)
        XCTAssertEqual(s.batteryText, "82%")
    }

    func testEditingCaption() {
        XCTAssertEqual(StatusStripModel.editingCaption(editing: 2, activeOnDevice: 2), "Editando Perfil 2 · ativo no teclado")
        XCTAssertEqual(StatusStripModel.editingCaption(editing: 1, activeOnDevice: 2), "Editando Perfil 1 · não está ativo no teclado")
    }
}

final class ConfigStringsTests: XCTestCase {
    func testControlTitles() {
        XCTAssertEqual(ConfigStrings.title(for: .key(2)), "AG02 · K03")
        XCTAssertEqual(ConfigStrings.title(for: .key(9)), "ACT09")
        XCTAssertEqual(ConfigStrings.inspectorSubtitle(for: .key(9), profile: 2), "Tecla de comando · Perfil 2")
        XCTAssertEqual(ConfigStrings.inspectorSubtitle(for: .ring, profile: 1), "LEDs ao redor da caixa · Perfil 1")
    }

    func testSlotStatusColoursMatchTheDesign() {
        XCTAssertEqual(ConfigStrings.slotStatusRGB(.running), 0x3B82F6)
        XCTAssertEqual(ConfigStrings.slotStatusRGB(.error), 0xEF4444)
        XCTAssertEqual(ConfigStrings.slotStatusRGB(.unbound), 0x94A3B8)
    }
}

final class StatusStripIDELinkTests: XCTestCase {
    func testARenamedCursorBuildShowsLinked() {
        let s = StatusStripModel(cursorLinked: true, ideName: "Grok Build", targetIDEName: "Grok Build", extensionConnected: true)
        XCTAssertEqual(s.cursorText, "Grok Build · Conectado")
        XCTAssertEqual(s.cursorTone, .ok)
    }

    func testLinkedWithoutTheExtensionWarns() {
        let s = StatusStripModel(cursorLinked: true, targetIDEName: "Grok Build", extensionConnected: false)
        XCTAssertEqual(s.cursorTone, .warn)
        XCTAssertEqual(s.cursorText, "Grok Build · Conectado, sem extensão")
    }

    func testNotRunningNamesTheIDE() {
        let s = StatusStripModel(cursorLinked: false, targetIDEName: "Grok Build")
        XCTAssertEqual(s.cursorText, "Abra o Grok Build")
        XCTAssertEqual(s.cursorTone, .off)
    }
}
