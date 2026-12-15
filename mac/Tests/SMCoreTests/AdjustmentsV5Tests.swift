import XCTest
@testable import SMCore

final class AdjustmentsV5Tests: XCTestCase {
    func testJoystickPanelsMapToTheToggleActions() {
        let config = SMConfig.default
        XCTAssertEqual(config.action(for: .panel(.left)), config.toggleLeftPanel)
        XCTAssertEqual(config.action(for: .panel(.right)), config.toggleRightPanel)
    }

    func testModeCycleFollowsPlanAskMultitaskDebug() {
        XCTAssertEqual(CursorMode.next(after: "plan").id, "chat")
        XCTAssertEqual(CursorMode.next(after: "chat").id, "multitask")
        XCTAssertEqual(CursorMode.next(after: "multitask").id, "debug")
        XCTAssertEqual(CursorMode.next(after: "debug").id, "plan")
        XCTAssertEqual(CursorMode.next(after: "agent").id, "plan")
        XCTAssertEqual(CursorMode.next(after: nil).id, "plan")
    }

    func testEveryCycleModeHasCommands() {
        for id in CursorMode.cycleOrder { XCTAssertFalse(CursorMode.named(id).commands.isEmpty) }
    }

    func testLimiterLetsOneLevelPerStepThrough() {
        var limiter = EffortKnobLimiter(stepCooldownMs: 140)
        XCTAssertTrue(limiter.accept(now: 0))
        XCTAssertFalse(limiter.accept(now: 50))
        XCTAssertFalse(limiter.accept(now: 139))
        XCTAssertTrue(limiter.accept(now: 140))
    }

    func testNewDefaults() {
        let keys = Profile.cursorDefault(name: "p").keys
        XCTAssertEqual(keys[6].action, .modeNext)
        XCTAssertEqual(keys[8].action, .closeOrEscape)
        XCTAssertEqual(keys[9].action, .sideChat)
        XCTAssertEqual(keys[12].action, .enterOrAddToChat)
    }

    func testVersion4DefaultsMigrateAndCustomKeysStay() throws {
        var old = ProfileSet.default
        for i in 0..<3 {
            old.profiles[i].keys[6] = KeyAssignment(.effort)
            old.profiles[i].keys[8] = KeyAssignment(.reject)
            old.profiles[i].keys[9] = KeyAssignment(.modeNext)
            old.profiles[i].keys[12] = KeyAssignment(.cmdEnter)
        }
        old.profiles[1].keys[8] = KeyAssignment(.dictate)
        old.version = 4
        let loaded = ProfileStore.load(try ProfileStore.encode(old))
        XCTAssertTrue(loaded.migrated)
        XCTAssertEqual(loaded.set.profiles[0].keys[6].action, .modeNext)
        XCTAssertEqual(loaded.set.profiles[0].keys[8].action, .closeOrEscape)
        XCTAssertEqual(loaded.set.profiles[0].keys[9].action, .sideChat)
        XCTAssertEqual(loaded.set.profiles[0].keys[12].action, .enterOrAddToChat)
        XCTAssertEqual(loaded.set.profiles[1].keys[8].action, .dictate)
    }

    func testCloseAndEnterResolveToTheirOwnCommands() {
        XCTAssertEqual(Profile.command(for: KeyAssignment(.closeOrEscape)), .closeOrEscape)
        XCTAssertEqual(Profile.command(for: KeyAssignment(.enterOrAddToChat)), .enterOrAddToChat)
    }
}
