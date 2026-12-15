import XCTest
@testable import SMCore

final class KnobEffortTests: XCTestCase {
    func testKnobTurnsAreDirectionalEffortSteps() {
        var it = InputInterpreter()
        XCTAssertEqual(it.handle(.encoder(clockwiseSteps: 1), now: 0), [.effortStep(1)])
        XCTAssertEqual(it.handle(.encoder(clockwiseSteps: -2), now: 100), [.effortStep(-2)])
        XCTAssertEqual(it.handle(.encoder(clockwiseSteps: 0), now: 200), [])
    }

    func testInvertedEncoderFlipsTheDirection() {
        var it = InputInterpreter(invertEncoder: true)
        XCTAssertEqual(it.handle(.encoder(clockwiseSteps: 1), now: 0), [.effortStep(-1)])
    }

    func testLightningIsOneModeStepAndReleaseSendsNothing() {
        var it = InputInterpreter()
        XCTAssertEqual(it.handle(.key(index: 6, down: true), now: 0), [.perform(.modeNext)])
        XCTAssertEqual(it.handle(.key(index: 6, down: false), now: 50), [])
    }

    func testKnobClickIsAlwaysThePlainPress() {
        var it = InputInterpreter()
        _ = it.handle(.key(index: 6, down: true), now: 0)
        XCTAssertEqual(it.handle(.knob(down: true), now: 100), [.knobPress])
    }
}

final class TouchTests: XCTestCase {
    func testTouchOnlyTracksTheHeldFlag() {
        var it = InputInterpreter()
        XCTAssertEqual(it.handle(.touch(down: true), now: 0), [])
        XCTAssertTrue(it.touchHeld)
        XCTAssertEqual(it.handle(.encoder(clockwiseSteps: 1), now: 100), [.effortStep(1)])
        XCTAssertEqual(it.handle(.touch(down: false), now: 300), [])
        XCTAssertFalse(it.touchHeld)
    }

    func testTouchStillForcesJoystickArrowsFlag() {
        var it = InputInterpreter()
        _ = it.handle(.touch(down: true), now: 0)
        XCTAssertEqual(it.handle(.joystick(.up, down: true), now: 50), [.joystick(.up)])
        XCTAssertTrue(it.touchHeld)
    }
}

final class ModeKeyTests: XCTestCase {
    func testForkKeyIsTheModeKeyAndEachPressIsOneIntent() {
        var it = InputInterpreter()
        XCTAssertEqual(it.handle(.key(index: 6, down: true), now: 0), [.perform(.modeNext)])
        XCTAssertEqual(it.handle(.key(index: 6, down: false), now: 50), [])
        XCTAssertEqual(it.handle(.key(index: 6, down: true), now: 100), [.perform(.modeNext)])
    }

    func testSideChatIsOnTheForkKey() {
        var it = InputInterpreter()
        XCTAssertEqual(it.handle(.key(index: 9, down: true), now: 0), [.perform(.shortcut("cmd+shift+s"))])
    }

    func testWriteKeyStaysFocusChat() {
        var it = InputInterpreter()
        XCTAssertEqual(it.handle(.key(index: 11, down: true), now: 0), [.perform(.writeChat)])
    }
}

final class CursorModeTests: XCTestCase {
    func testKnownModesHaveLabelsAndDistinctColors() {
        let ids = ["agent", "plan", "chat", "debug", "multitask"]
        XCTAssertEqual(ids.map { CursorMode.named($0).label }, ["Agent", "Plan", "Ask", "Debug", "Multitask"])
        XCTAssertEqual(Set(ids.map { CursorMode.named($0).rgb }).count, ids.count)
    }

    func testAskIsYellow() {
        XCTAssertEqual(CursorMode.named("chat").rgb, AgentStatusColors.yellow)
    }

    func testUnknownModeKeepsItsIdAndUsesTheNeutralColor() {
        let mode = CursorMode.named("triage")
        XCTAssertEqual(mode.label, "Triage")
        XCTAssertEqual(mode.rgb, CursorMode.unknownRGB)
    }
}

final class ModelPresetTests: XCTestCase {
    func testPresetsCarryTheCursorModelId() throws {
        let settings = CursorModelSettings(enabled: ["claude-haiku-5-5"],
                                           catalog: [CursorModel(id: "claude-haiku-5-5", displayName: "Claude Haiku 5.5")])
        XCTAssertEqual(CursorModelMenu.presets(for: settings).first?.id, "claude-haiku-5-5")
    }
}

final class DefaultShortcutsTests: XCTestCase {
    func testJoystickPanelDefaults() {
        let d = SMConfig.default
        XCTAssertTrue(d.joystickTogglesPanels)
        XCTAssertEqual(d.toggleLeftPanel, .shortcut("ctrl+alt+shift+b"))
        XCTAssertEqual(d.toggleRightPanel, .shortcut("ctrl+alt+shift+p"))
    }

    func testDefaultsMatchTheValidatedPlugAndPlayMap() {
        let d = SMConfig.default
        XCTAssertEqual(d.openModelPicker, .shortcut("cmd+/"))
        XCTAssertEqual(d.cycleParameter, .shortcut("ctrl+alt+shift+e"))
        XCTAssertEqual(d.cycleMode, .shortcut("ctrl+alt+shift+m"))
        XCTAssertEqual(d.commandKeys[0].action, .none)
        XCTAssertEqual(d.commandKeys[3].action, .shortcut("ctrl+alt+shift+m"))
        XCTAssertEqual(d.commandKeys[6].action, .shortcut("cmd+return"))
    }
}
