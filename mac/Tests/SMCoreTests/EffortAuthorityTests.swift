import XCTest
@testable import SMCore

final class EffortAuthorityTests: XCTestCase {
    func testOutsideASessionTheIDEIsFollowed() {
        var a = EffortAuthority()
        XCTAssertEqual(a.reading(3, now: 0), .follow)
        XCTAssertEqual(a.owner, .ide)
        XCTAssertEqual(a.displayLevel(ideLevel: 3), 3)
        XCTAssertEqual(a.reading(nil, now: 0), .follow)
    }

    func testEchoesAreIgnoredWhileTurning() {
        var a = EffortAuthority()
        a.knobTick(target: 2, now: 0)
        a.knobTick(target: 3, now: 40)
        XCTAssertEqual(a.owner, .app)
        // Cursor reports the intermediate levels (and even the target) while the knob still turns.
        XCTAssertEqual(a.reading(1, now: 50), .ignoredEcho)
        XCTAssertEqual(a.reading(2, now: 60), .ignoredEcho)
        XCTAssertEqual(a.reading(3, now: 70), .ignoredEcho)
        XCTAssertEqual(a.ignoredEchoes, 3)
        XCTAssertEqual(a.reading(3, now: 75), .ignoredEcho)   // the same value read again is not another echo
        XCTAssertEqual(a.ignoredEchoes, 3)
        XCTAssertEqual(a.displayLevel(ideLevel: 1), 3)
        XCTAssertEqual(a.reading(nil, now: 80), .ignoredEcho)
    }

    func testAfterTheCommitOnlyTheTargetConfirms() {
        var a = EffortAuthority()
        a.knobTick(target: 4, now: 0)
        a.commit(now: 80)
        XCTAssertEqual(a.reading(2, now: 100), .ignoredEcho)
        XCTAssertEqual(a.reading(3, now: 200), .ignoredEcho)
        XCTAssertEqual(a.displayLevel(ideLevel: 3), 4)
        XCTAssertEqual(a.reading(4, now: 300), .confirmed)
        XCTAssertEqual(a.owner, .ide)
        XCTAssertEqual(a.displayLevel(ideLevel: 4), 4)
        // Back to following the IDE: a change made by hand shows at once.
        XCTAssertEqual(a.reading(1, now: 5000), .follow)
        XCTAssertEqual(a.displayLevel(ideLevel: 1), 1)
    }

    func testTimeoutKeepsTheAppsValueUntilTheIDEReallyChanges() {
        var a = EffortAuthority()
        a.knobTick(target: 4, now: 0)
        a.commit(now: 80)
        _ = a.reading(2, now: 100)
        XCTAssertNil(a.tick(now: 80 + EffortAuthority.confirmTimeoutMs - 1))
        XCTAssertEqual(a.tick(now: 80 + EffortAuthority.confirmTimeoutMs), .timedOut(level: 4))
        XCTAssertEqual(a.owner, .ide)
        XCTAssertEqual(a.pinnedLevel, 4)
        XCTAssertEqual(a.displayLevel(ideLevel: 2), 4)
        // The IDE keeps saying what it said at the timeout: still an echo.
        XCTAssertEqual(a.reading(2, now: 5000), .ignoredEcho)
        XCTAssertEqual(a.displayLevel(ideLevel: 2), 4)
        // A different value is a real change made elsewhere: followed.
        XCTAssertEqual(a.reading(0, now: 6000), .follow)
        XCTAssertNil(a.pinnedLevel)
        XCTAssertEqual(a.displayLevel(ideLevel: 0), 0)
    }

    func testThePinEndsWhenTheIDECatchesUp() {
        var a = EffortAuthority()
        a.knobTick(target: 3, now: 0)
        a.commit(now: 80)
        _ = a.reading(1, now: 90)
        _ = a.giveUp()
        XCTAssertEqual(a.reading(3, now: 100), .follow)
        XCTAssertNil(a.pinnedLevel)
    }

    func testNoTimeoutBeforeTheCommit() {
        var a = EffortAuthority()
        a.knobTick(target: 1, now: 0)
        XCTAssertNil(a.tick(now: 60_000))
        XCTAssertEqual(a.owner, .app)
    }

    func testGiveUpPinsAtOnce() {
        var a = EffortAuthority()
        XCTAssertNil(a.giveUp())
        a.knobTick(target: 2, now: 0)
        XCTAssertEqual(a.giveUp(), .gaveUp(level: 2))
        XCTAssertEqual(a.displayLevel(ideLevel: 0), 2)
    }

    func testControllerFinishedConfirmsOnlyTheTarget() {
        var a = EffortAuthority()
        a.knobTick(target: 2, now: 0)
        XCTAssertFalse(a.controllerFinished(level: 1))
        XCTAssertTrue(a.controllerFinished(level: 2))
        XCTAssertEqual(a.owner, .ide)
    }

    func testANewTickClearsThePinAndRestartsTheSession() {
        var a = EffortAuthority()
        a.knobTick(target: 2, now: 0)
        _ = a.giveUp()
        a.knobTick(target: 3, now: 100)
        XCTAssertNil(a.pinnedLevel)
        XCTAssertNil(a.committedAt)
        XCTAssertEqual(a.displayLevel(ideLevel: 0), 3)
    }

    func testCancelFollowsTheIDEAgain() {
        var a = EffortAuthority()
        a.knobTick(target: 2, now: 0)
        a.cancel()
        XCTAssertEqual(a.owner, .ide)
        XCTAssertEqual(a.displayLevel(ideLevel: 0), 0)
        XCTAssertEqual(a.reading(0, now: 10), .follow)
    }
}

/// The authority inside the tracker: what the keyboard and the app show.
final class EffortTrackerAuthorityTests: XCTestCase {
    private let param = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh", "max"])

    private func tracker(at level: Int) -> EffortTracker {
        var t = EffortTracker()
        t.setSupport(.known(param))
        _ = t.controller.observe(level, now: 0)
        return t
    }

    func testEchoesDuringTheSessionNeverChangeWhatIsShown() {
        var t = tracker(at: 1)
        guard case .moved(let target) = t.controller.detent(1, now: 1000) else { return XCTFail("not moved") }
        t.authority.knobTick(target: target, now: 1000)
        _ = t.controller.detent(1, now: 1030)
        t.authority.knobTick(target: 3, now: 1030)
        // The controller still sees Cursor's intermediate level (it needs it to step)...
        _ = t.controller.observe(2, now: 1200)
        XCTAssertEqual(t.authority.reading(2, now: 1200), .ignoredEcho)
        // ...but the keyboard keeps the knob's target.
        XCTAssertEqual(t.levelIndex, 3)
        XCTAssertEqual(t.currentValue, "xhigh")
    }

    func testAfterATimeoutTheKnobContinuesFromTheShownLevel() {
        var t = tracker(at: 1)
        _ = t.controller.detent(1, now: 0)
        _ = t.controller.detent(1, now: 0)
        t.authority.knobTick(target: 3, now: 0)
        t.authority.commit(now: 100)
        _ = t.authority.tick(now: 100 + EffortAuthority.confirmTimeoutMs)
        t.controller.abandon()
        XCTAssertEqual(t.levelIndex, 3)
        XCTAssertEqual(t.controller.detent(1, now: 9000, from: t.levelIndex), .moved(4))
    }

    func testForgetLevelCancelsTheSession() {
        var t = tracker(at: 1)
        t.authority.knobTick(target: 3, now: 0)
        t.forgetLevel()
        XCTAssertFalse(t.authority.isSessionActive)
        XCTAssertNil(t.levelIndex)
    }

    func testOutsideASessionAChangeMadeInTheIDEIsShown() {
        var t = tracker(at: 1)
        _ = t.controller.observe(4, now: 500)
        XCTAssertEqual(t.authority.reading(4, now: 500), .follow)
        XCTAssertEqual(t.levelIndex, 4)
    }
}
