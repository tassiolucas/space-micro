import XCTest
@testable import SMCore

final class ProfileDefaultsTests: XCTestCase {
    func testDefaultMapIsTheCurrentCursorMap() {
        let p = Profile.cursorDefault(name: "Perfil 1")
        XCTAssertEqual(p.keys.count, 13)
        XCTAssertEqual((0..<6).map { p.keys[$0].action }, Array(repeating: ActionID.agentSlotFocus, count: 6))
        XCTAssertEqual((6..<13).map { p.keys[$0].action },
                       [.modeNext, .approve, .closeOrEscape, .sideChat, .dictate, .writeFocusChat, .enterOrAddToChat])
        XCTAssertEqual(p.knobPress.action, .enter)
    }

    func testDefaultSetHasThreeNamedProfiles() {
        let set = ProfileSet.default
        XCTAssertEqual(set.profiles.map(\.name), ["Perfil 1", "Perfil 2", "Perfil 3"])
        XCTAssertEqual(set.profile(number: 2), set.profiles[1])
        XCTAssertEqual(set.profile(number: 9), set.profiles[0])
    }

    func testShortKeyListIsPaddedWithTheCursorMap() {
        let p = Profile(name: "x", keys: [KeyAssignment(.none)], knobPress: KeyAssignment(.enter))
        XCTAssertEqual(p.keys.count, 13)
        XCTAssertEqual(p.keys[0].action, .none)
        XCTAssertEqual(p.keys[9].action, .sideChat)
    }
}

final class ProfileResolutionTests: XCTestCase {
    func testCatalogueResolves() {
        let cases: [(ActionID, ProfileCommand)] = [
            (.approve, .shortcut("cmd+return")), (.reject, .shortcut("cmd+delete")), (.modeNext, .modeNext),
            (.effort, .effort), (.dictate, .shortcut("cmd+shift+space")), (.writeFocusChat, .writeChat),
            (.enter, .shortcut("return")), (.cmdEnter, .shortcut("cmd+return")),
            (.sideChat, .shortcut("cmd+shift+s")), (.modelPicker, .modelPicker), (.none, .none),
        ]
        for (action, expected) in cases {
            XCTAssertEqual(Profile.command(for: KeyAssignment(action)), expected, "\(action)")
        }
        XCTAssertEqual(ActionID.allCases.count, 15 + ActionID.joystickOnly.count)
    }

    func testCustomShortcutNeedsAValidText() {
        XCTAssertEqual(Profile.command(for: KeyAssignment(.customShortcut, shortcut: "cmd+shift+k")), .shortcut("cmd+shift+k"))
        XCTAssertEqual(Profile.command(for: KeyAssignment(.customShortcut, shortcut: "")), .none)
        XCTAssertEqual(Profile.command(for: KeyAssignment(.customShortcut)), .none)
    }

    func testSlotFocusUsesTheAssignedSlotOrTheKeyIndex() {
        XCTAssertEqual(Profile.command(for: KeyAssignment(.agentSlotFocus, slot: 4), keyIndex: 8), .focusSlot(4))
        XCTAssertEqual(Profile.command(for: KeyAssignment(.agentSlotFocus), keyIndex: 2), .focusSlot(2))
        XCTAssertEqual(Profile.command(for: KeyAssignment(.agentSlotFocus), keyIndex: 8), .none)
        XCTAssertEqual(Profile.command(for: KeyAssignment(.agentSlotFocus, slot: 9)), .none)
    }

    func testConfigTurnsCommandsIntoActions() {
        let c = SMConfig.default
        XCTAssertEqual(c.action(for: .shortcut("cmd+return")), .shortcut("cmd+return"))
        XCTAssertEqual(c.action(for: .writeChat), .shortcut("cmd+l"))
        XCTAssertEqual(c.action(for: .modelPicker), .shortcut("cmd+/"))
        XCTAssertNil(c.action(for: .modeNext))
        XCTAssertNil(c.action(for: .effort))
    }
}

final class InterpreterProfileTests: XCTestCase {
    private func interpreter(_ edit: (inout Profile) -> Void) -> InputInterpreter {
        var profile = Profile.cursorDefault(name: "p")
        edit(&profile)
        var it = InputInterpreter()
        it.profile = profile
        return it
    }

    func testDefaultProfileKeepsTheCurrentBehaviour() {
        var it = InputInterpreter()
        XCTAssertEqual(it.handle(.key(index: 6, down: true), now: 0), [.perform(.modeNext)])
        XCTAssertEqual(it.handle(.key(index: 8, down: true), now: 0), [.perform(.closeOrEscape)])
        XCTAssertEqual(it.handle(.key(index: 10, down: true), now: 0), [.perform(.shortcut("cmd+shift+space"))])
        XCTAssertEqual(it.handle(.key(index: 12, down: true), now: 0), [.perform(.enterOrAddToChat)])
        XCTAssertEqual(it.handle(.knob(down: true), now: 5000), [.knobPress])
    }

    func testReassigningAKeyChangesWhatItDoes() {
        var it = interpreter { $0.keys[8] = KeyAssignment(.sideChat) }
        XCTAssertEqual(it.handle(.key(index: 8, down: true), now: 0), [.perform(.shortcut("cmd+shift+s"))])
    }

    func testEffortCanLiveOnAnotherKey() {
        var it = interpreter { $0.keys[6] = KeyAssignment(.none); $0.keys[12] = KeyAssignment(.effort) }
        XCTAssertEqual(it.handle(.key(index: 6, down: true), now: 0), [])
        XCTAssertEqual(it.handle(.key(index: 12, down: true), now: 0), [.effortStep(1)])
        XCTAssertEqual(it.handle(.encoder(clockwiseSteps: 1), now: 100), [.effortStep(1)])
    }

    func testAgentKeyCanBeReassignedToACommand() {
        var it = interpreter { $0.keys[0] = KeyAssignment(.modeNext) }
        XCTAssertEqual(it.handle(.key(index: 0, down: true), now: 0), [.perform(.modeNext)])
        XCTAssertEqual(it.handle(.key(index: 0, down: false), now: 50), [])
    }

    func testCommandKeyCanFocusASlot() {
        var it = interpreter { $0.keys[7] = KeyAssignment(.agentSlotFocus, slot: 3) }
        XCTAssertEqual(it.handle(.key(index: 7, down: true), now: 0), [.focusSlot(3)])
    }

    func testAgentKeySlotAssignmentIsHonouredForTapAndLongPress() {
        var it = interpreter { $0.keys[1] = KeyAssignment(.agentSlotFocus, slot: 5) }
        _ = it.handle(.key(index: 1, down: true), now: 0)
        XCTAssertEqual(it.handle(.key(index: 1, down: false), now: 100), [.focusSlot(5)])
        _ = it.handle(.key(index: 1, down: true), now: 1000)
        XCTAssertEqual(it.handle(.key(index: 1, down: false), now: 1800), [.bindSlot(5)])
    }

    func testKnobPressFollowsTheProfile() {
        var it = interpreter { $0.knobPress = KeyAssignment(.approve) }
        XCTAssertEqual(it.handle(.knob(down: true), now: 0), [.perform(.shortcut("cmd+return"))])
        var none = interpreter { $0.knobPress = KeyAssignment(.none) }
        XCTAssertEqual(none.handle(.knob(down: true), now: 0), [])
    }

    func testSwitchingProfileAtRuntimeTakesEffectImmediately() {
        var it = InputInterpreter()
        var other = Profile.cursorDefault(name: "2")
        other.keys[9] = KeyAssignment(.reject)
        it.profile = other
        XCTAssertEqual(it.handle(.key(index: 9, down: true), now: 0), [.perform(.shortcut("cmd+delete"))])
    }
}

final class ProfileStoreTests: XCTestCase {
    func testRoundTrip() throws {
        var set = ProfileSet.default
        set.profiles[1].name = "Escrita"
        set.profiles[1].keys[10] = KeyAssignment(.customShortcut, shortcut: "cmd+shift+k", rgb: 0x112233)
        let loaded = ProfileStore.load(try ProfileStore.encode(set))
        XCTAssertEqual(loaded.set, set)
        XCTAssertFalse(loaded.migrated)
    }

    func testMissingFileGivesTheCursorMapForAllThreeAndAsksToSave() {
        let loaded = ProfileStore.load(nil)
        XCTAssertEqual(loaded.set, ProfileSet.default)
        XCTAssertTrue(loaded.migrated)
    }

    func testBrokenJSONFallsBackToDefaults() {
        let loaded = ProfileStore.load(Data("{not json".utf8))
        XCTAssertEqual(loaded.set, ProfileSet.default)
        XCTAssertTrue(loaded.migrated)
    }

    func testNewerVersionFallsBackToDefaultsInsteadOfGuessing() {
        let json = #"{"version": 99, "profiles": []}"#
        XCTAssertEqual(ProfileStore.load(Data(json.utf8)).set, ProfileSet.default)
    }

    func testOldVersionWithFewProfilesAndKeysIsPaddedAndMarkedMigrated() {
        let json = """
        {"version": 0, "profiles": [{"name": "Só um", "keys": [{"action": "reject"}], "knobPress": {"action": "enter"}}]}
        """
        let loaded = ProfileStore.load(Data(json.utf8))
        XCTAssertTrue(loaded.migrated)
        XCTAssertEqual(loaded.set.version, ProfileSet.currentVersion)
        XCTAssertEqual(loaded.set.profiles.count, 3)
        XCTAssertEqual(loaded.set.profiles[0].name, "Só um")
        XCTAssertEqual(loaded.set.profiles[0].keys.count, 13)
        XCTAssertEqual(loaded.set.profiles[0].keys[0].action, .reject)
        XCTAssertEqual(loaded.set.profiles[0].keys[6].action, .modeNext)
        XCTAssertEqual(loaded.set.profiles[2], Profile.cursorDefault(name: "Perfil 3"))
    }

    func testUnknownActionDegradesToNone() throws {
        let json = #"{"action": "teleport", "rgb": 255}"#
        let a = try JSONDecoder().decode(KeyAssignment.self, from: Data(json.utf8))
        XCTAssertEqual(a.action, .none)
        XCTAssertEqual(a.rgb, 255)
    }

    func testEncodingIsStableAndHasTheVersion() throws {
        let text = String(decoding: try ProfileStore.encode(.default), as: UTF8.self)
        XCTAssertTrue(text.contains("\"version\" : \(ProfileSet.currentVersion)"))
        XCTAssertEqual(text, String(decoding: try ProfileStore.encode(.default), as: UTF8.self))
    }
}

final class KeyLightsTests: XCTestCase {
    func testOnlyTheModeKeyIsLitByDefault() {
        let lights = KeyLights.lights(profile: .cursorDefault(name: "p"), effortRGB: 0xEF4444, modeRGB: 0x22C55E)
        XCTAssertEqual(lights.count, 7)
        XCTAssertEqual(lights[0].rgb, 0x22C55E)       // ⚡ = mode
        XCTAssertGreaterThan(lights[0].brightness, 0)
        for i in [1, 2, 3, 4, 5, 6] { XCTAssertEqual(lights[i], .off, "key \(i)") }
    }

    func testKeysWithoutAColourAreOffWhenNothingToShow() {
        let lights = KeyLights.lights(profile: .cursorDefault(name: "p"), effortRGB: nil, modeRGB: nil)
        XCTAssertEqual(lights, Array(repeating: LightSpec.off, count: 7))
    }

    func testOrdinaryKeysStayOffEvenWithStoredColor() {
        var p = Profile.cursorDefault(name: "p")
        p.keys[10] = KeyAssignment(.dictate, rgb: 0x123456)
        let lights = KeyLights.lights(profile: p, effortRGB: nil, modeRGB: nil)
        XCTAssertEqual(lights[4], .off)
    }

    func testLightsFollowTheActionNotTheKeyPosition() {
        var p = Profile.cursorDefault(name: "p")
        p.keys[12] = KeyAssignment(.effort)
        p.keys[6] = KeyAssignment(.none)
        let lights = KeyLights.lights(profile: p, effortRGB: 0x3B82F6, modeRGB: nil)
        XCTAssertEqual(lights[6].rgb, 0x3B82F6)
        XCTAssertEqual(lights[0], .off)
    }
}

final class DeviceProtocolTests: XCTestCase {
    func testProfileEventUsesTheMethodParamsEnvelope() {
        XCTAssertEqual(DeviceCodec.decode(#"{"method":"sm.profile","params":{"n":3},"m":"sm.profile","p":{"n":3}}"#), .profile(3))
        XCTAssertEqual(DeviceCodec.decode(#"{"method":"sm.profile","params":{"n":1}}"#), .profile(1))
        XCTAssertEqual(DeviceCodec.decode(#"{"m":"sm.profile","p":{"n":2}}"#), .profile(2))
    }

    func testProfileEventOutOfRangeIsIgnored() {
        if case .profile = DeviceCodec.decode(#"{"m":"sm.profile","p":{"n":0}}"#) { XCTFail("0 is not a profile") }
        if case .profile = DeviceCodec.decode(#"{"m":"sm.profile","p":{"n":4}}"#) { XCTFail("4 is not a profile") }
        if case .profile = DeviceCodec.decode(#"{"m":"sm.profile","p":{}}"#) { XCTFail("no number") }
    }

    func testHelloReplyCarriesTheProfile() {
        guard case .reply(_, let result, _) = DeviceCodec.decode(#"{"id":5,"result":{"profile":2,"firmware":"1.0"}}"#) else {
            return XCTFail("expected a reply")
        }
        XCTAssertEqual(result?["profile"]?.number, 2)
    }

    func testRequests() throws {
        let set = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(DeviceCodec.profileSet(id: 7, n: 3).utf8)) as? [String: Any])
        XCTAssertEqual(set["method"] as? String, "sm.profile.set")
        XCTAssertEqual((set["params"] as? [String: Any])?["n"] as? Int, 3)
        XCTAssertEqual(set["id"] as? Int, 7)
    }

    func testLightsKeysArePerKeyAndOptional() throws {
        let keys: [LightSpec?] = [LightSpec(rgb: 0xEF4444, brightness: 0.12), .off, nil, nil, nil, nil, nil]
        let json = DeviceCodec.lights(agents: [], ambient: nil, commands: .off, keys: keys)
        let obj = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let p = try XCTUnwrap(obj["params"] as? [String: Any])
        let sent = try XCTUnwrap(p["keys"] as? [Any])
        XCTAssertEqual(sent.count, 7)
        XCTAssertEqual((sent[0] as? [String: Any])?["c"] as? Int, Int(LEDColor.calibrate(0xEF4444)))
        XCTAssertEqual((sent[1] as? [String: Any])?["e"] as? Int, 0)
        XCTAssertTrue(sent[2] is NSNull)
        XCTAssertEqual((p["commands"] as? [String: Any])?["e"] as? Int, 0)
    }

    func testLightsWithoutKeysKeepTheOldShape() throws {
        let json = DeviceCodec.lights(agents: [nil], ambient: nil, commands: nil)
        let p = try XCTUnwrap((JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])?["params"] as? [String: Any])
        XCTAssertNil(p["keys"])
    }
}
