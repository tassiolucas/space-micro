import XCTest
@testable import SMCore

final class IDETargetTests: XCTestCase {
    func testDriverFollowsTheBundleID() {
        XCTAssertEqual(IDETarget.detect(bundleID: IDETarget.cursorBundleID, name: "Cursor").driver, .cursor)
        XCTAssertEqual(IDETarget.detect(bundleID: "com.microsoft.VSCode", name: "Code").driver, .vscodeFamily)
        XCTAssertEqual(IDETarget.detect(bundleID: "com.exafunction.windsurf", name: "Windsurf").driver, .vscodeFamily)
        XCTAssertEqual(IDETarget.detect(bundleID: "dev.zed.Zed", name: "Zed").driver, .zed)
        XCTAssertEqual(IDETarget.detect(bundleID: "com.apple.dt.Xcode", name: "Xcode").driver, .generic)
    }

    func testProfilesDefaultToCursor() {
        XCTAssertEqual(ProfileSet.default.profiles.map(\.ide), [.cursor, .cursor, .cursor])
    }

    func testEditorSetsTheIDEOfTheEditedProfileOnly() {
        var e = ProfileEditor(set: .default, editing: 2)
        let zed = IDETarget.detect(bundleID: "dev.zed.Zed", name: "Zed")
        e.setIDE(zed)
        XCTAssertEqual(e.set.profile(number: 2).ide, zed)
        XCTAssertEqual(e.set.profile(number: 1).ide, .cursor)
    }

    func testIDESurvivesSaveAndLoad() throws {
        var set = ProfileSet.default
        let zed = IDETarget.detect(bundleID: "dev.zed.Zed", name: "Zed")
        var p = set.profiles[1]; p.ide = zed; set.profiles[1] = p
        let loaded = ProfileStore.load(try ProfileStore.encode(set))
        XCTAssertEqual(loaded.set.profile(number: 2).ide, zed)
        XCTAssertFalse(loaded.migrated)
    }

    func testOlderFilesGetCursorAndJoystickDefaultsAndAreMarkedMigrated() {
        let old = """
        {"version":2,"profiles":[{"name":"A","keys":[],"knobPress":{"action":"enter"}}]}
        """
        let loaded = ProfileStore.load(Data(old.utf8))
        XCTAssertTrue(loaded.migrated)
        XCTAssertEqual(loaded.set.profile(number: 1).ide, .cursor)
        XCTAssertEqual(loaded.set.profile(number: 1).joystick, .factory)
    }
}

final class JoystickBindTests: XCTestCase {
    func testFactoryMatchesTheOldFixedBehaviour() {
        let p = Profile.cursorDefault(name: "p")
        XCTAssertEqual(p.joystickCommand(.left), .panel(.left))
        XCTAssertEqual(p.joystickCommand(.right), .panel(.right))
        XCTAssertEqual(p.joystickCommand(.up), .model(.up))
        XCTAssertEqual(p.joystickCommand(.down), .model(.down))
        XCTAssertEqual(p.joystickCommand(.center), .none)
    }

    func testEditorRebindsOneDirection() {
        var e = ProfileEditor(set: .default, editing: 1)
        e.setJoystick(.writeFocusChat, direction: .up)
        XCTAssertEqual(e.profile.joystickCommand(.up), .writeChat)
        XCTAssertEqual(e.profile.joystickCommand(.down), .model(.down))
        XCTAssertTrue(e.isCustomized(.joystick))
        e.reset(.joystick)
        XCTAssertFalse(e.isCustomized(.joystick))
    }

    func testCustomShortcutAndRefusedActions() {
        var e = ProfileEditor(set: .default, editing: 1)
        e.setJoystick(.customShortcut, direction: .left)
        e.setJoystickShortcut("cmd+shift+k", direction: .left)
        XCTAssertEqual(e.profile.joystickCommand(.left), .shortcut("cmd+shift+k"))
        e.setJoystick(.effort, direction: .right)
        XCTAssertEqual(e.profile.joystickCommand(.right), .panel(.right))
    }

    func testJoystickOnlyActionsAreNotOfferedToKeys() {
        let keyActions = FunctionCatalogue.groups(for: .key(7)).flatMap(\.actions)
        XCTAssertTrue(Set(keyActions).isDisjoint(with: ActionID.joystickOnly))
        let joyActions = FunctionCatalogue.groups(for: .joystick).flatMap(\.actions)
        XCTAssertTrue(joyActions.contains(.modelNext))
        XCTAssertFalse(joyActions.contains(.effort))
    }
}

final class DesiredValueTests: XCTestCase {
    func testWaitsForTheKeystrokesBeforeJudging() {
        var d = DesiredValue()
        d.request("high", now: 0)
        XCTAssertEqual(d.verdict(reading: "low", now: 500), .wait)
        XCTAssertEqual(d.verdict(reading: "low", now: DesiredValue.settleMs), .retry)
    }

    func testMatchClearsTheTarget() {
        var d = DesiredValue()
        d.request("high", now: 0)
        XCTAssertEqual(d.verdict(reading: "high", now: 1000), .matched)
        XCTAssertEqual(d.verdict(reading: "low", now: 5000), .idle)
    }

    func testGivesUpAfterTheRetries() {
        var d = DesiredValue()
        d.request("high", now: 0)
        var t: Int64 = 0
        for _ in 0..<DesiredValue.maxRetries {
            t += DesiredValue.settleMs
            XCTAssertEqual(d.verdict(reading: "low", now: t), .retry)
        }
        t += DesiredValue.settleMs
        XCTAssertEqual(d.verdict(reading: "low", now: t), .gaveUp)
        XCTAssertNil(d.target)
    }

    func testMissingReadingKeepsWaiting() {
        var d = DesiredValue()
        d.request("high", now: 0)
        XCTAssertEqual(d.verdict(reading: nil, now: 5000), .wait)
    }

    func testPressesWrapForwardLikeCursor() {
        let p = EffortParameter(id: "e", values: ["low", "medium", "high", "xhigh"])
        XCTAssertEqual(p.presses(from: "low", to: "high"), 2)
        XCTAssertEqual(p.presses(from: "xhigh", to: "medium"), 2)
        XCTAssertEqual(p.presses(from: "high", to: "high"), 0)
        XCTAssertEqual(p.presses(from: nil, to: "medium"), 2)
    }
}
