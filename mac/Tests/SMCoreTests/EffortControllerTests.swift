import XCTest
@testable import SMCore

final class EffortControllerTests: XCTestCase {
    private let rest = EffortController.coalesceMs
    private let settle = EffortController.settleMs

    /// Controller with `levels` levels and Cursor known to hold `level`.
    private func controller(levels: Int = 5, at level: Int) -> EffortController {
        var c = EffortController(levels: levels)
        XCTAssertEqual(c.observe(level, now: 1000), .adopted(level))
        return c
    }

    func testSingleDetentUpPlansOnePress() {
        var c = controller(at: 1)
        XCTAssertEqual(c.detent(1, now: 2000), .moved(2))
        XCTAssertEqual(c.shownIndex, 2)
        XCTAssertEqual(c.plan(now: 2000 + rest), 1)
    }

    func testSingleDetentDownPlansCountMinusOnePressesOnce() {
        var c = controller(at: 3)
        XCTAssertEqual(c.detent(-1, now: 2000), .moved(2))
        XCTAssertEqual(c.plan(now: 2000 + rest), 4)
        XCTAssertEqual(c.plan(now: 2000 + rest + 10), 0, "what is in flight is never planned twice")
    }

    func testNothingIsPlannedWhileTheKnobIsStillTurning() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        XCTAssertEqual(c.plan(now: 2000 + rest - 1), 0)
        _ = c.detent(1, now: 2100)
        XCTAssertEqual(c.plan(now: 2100 + rest - 1), 0)
    }

    func testQuickTurnCoalescesIntoOneBurstToTheFinalTarget() {
        var c = controller(at: 0)
        for i in 0..<3 { XCTAssertEqual(c.detent(1, now: 2000 + Int64(i) * 40), .moved(i + 1)) }
        XCTAssertEqual(c.plan(now: 2080 + rest), 3)
        XCTAssertEqual(c.target, 3)
    }

    func testTurningUpThenBackDownCancelsOut() {
        var c = controller(at: 2)
        _ = c.detent(1, now: 2000)
        _ = c.detent(-1, now: 2050)
        XCTAssertEqual(c.plan(now: 2050 + rest), 0)
        XCTAssertNil(c.target)
        XCTAssertEqual(c.shownIndex, 2)
    }

    func testClampsAtBothEndsWithoutWrapping() {
        var c = controller(at: 4)
        XCTAssertEqual(c.detent(1, now: 2000), .atEdge)
        XCTAssertNil(c.target)
        var d = controller(at: 0)
        XCTAssertEqual(d.detent(-1, now: 2000), .atEdge)
        XCTAssertEqual(d.plan(now: 2000 + rest), 0)
    }

    func testClampsWhileTheTargetIsAlreadyAtTheEnd() {
        var c = controller(at: 3)
        XCTAssertEqual(c.detent(1, now: 2000), .moved(4))
        XCTAssertEqual(c.detent(1, now: 2040), .atEdge)
        XCTAssertEqual(c.target, 4)
    }

    func testTargetMovedMidBurstReplansFromTheAppliedLevelAfterTheAck() {
        var c = controller(at: 0)
        _ = c.detent(1, now: 2000)
        _ = c.detent(1, now: 2040)
        let t = 2040 + rest
        XCTAssertEqual(c.plan(now: t), 2)
        // the knob keeps turning while the two presses are in flight
        XCTAssertEqual(c.detent(1, now: t + 50), .moved(3))
        XCTAssertEqual(c.plan(now: t + 50 + rest), 0, "still in flight")
        c.delivered(succeeded: 2, now: t + 100)
        XCTAssertEqual(c.applied, 2)
        XCTAssertEqual(c.plan(now: t + 100 + rest), 1, "only the missing level is sent")
    }

    func testPartialAckAdvancesOnlyWhatLanded() {
        var c = controller(at: 0)
        _ = c.detent(1, now: 2000)
        _ = c.detent(1, now: 2010)
        _ = c.detent(1, now: 2020)
        XCTAssertEqual(c.plan(now: 2020 + rest), 3)
        c.delivered(succeeded: 1, now: 2500)
        XCTAssertEqual(c.applied, 1)
        XCTAssertEqual(c.plan(now: 2500 + rest), 2)
    }

    func testDownwardBurstWrapsAppliedLikeCursor() {
        var c = controller(at: 3)
        _ = c.detent(-1, now: 2000)
        XCTAssertEqual(c.plan(now: 2000 + rest), 4)
        c.delivered(succeeded: 4, now: 2300)
        XCTAssertEqual(c.applied, 2)
    }

    func testStaleReadingIsIgnoredWhilePressesAreInFlightAndWhileSettling() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        XCTAssertEqual(c.plan(now: 2000 + rest), 1)
        XCTAssertEqual(c.observe(1, now: 2000 + rest + 20), .ignored, "in flight")
        c.delivered(succeeded: 1, now: 2300)
        XCTAssertEqual(c.observe(1, now: 2300 + settle - 1), .ignored, "settling")
        XCTAssertEqual(c.shownIndex, 2)
        XCTAssertEqual(c.observe(2, now: 2300 + settle), .confirmed)
        XCTAssertNil(c.target)
        XCTAssertEqual(c.shownIndex, 2)
    }

    func testReadingWhileTheKnobRestsBeforeSendingIsIgnored() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        XCTAssertEqual(c.observe(1, now: 2000 + rest + 5), .ignored, "burst still planned")
        XCTAssertEqual(c.target, 2)
    }

    func testMismatchAfterSettleRetriesTwiceThenAdoptsTheReading() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        var t: Int64 = 2000 + rest
        XCTAssertEqual(c.plan(now: t), 1)
        for attempt in 1...EffortController.maxRetries {
            c.delivered(succeeded: 1, now: t)
            t += settle
            XCTAssertEqual(c.observe(1, now: t), .retry, "attempt \(attempt)")
            XCTAssertEqual(c.shownIndex, 2, "the ring keeps showing the target")
            XCTAssertEqual(c.applied, 1, "applied follows Cursor's real value")
            t += rest
            XCTAssertEqual(c.plan(now: t), 1)
        }
        c.delivered(succeeded: 1, now: t)
        t += settle
        XCTAssertEqual(c.observe(1, now: t), .gaveUp(1))
        XCTAssertNil(c.target)
        XCTAssertEqual(c.shownIndex, 1)
    }

    func testRetryThatLandsOnTheTargetIsConfirmed() {
        var c = controller(at: 0)
        _ = c.detent(1, now: 2000)
        _ = c.plan(now: 2000 + rest)
        c.delivered(succeeded: 1, now: 2300)
        XCTAssertEqual(c.observe(0, now: 2300 + settle), .retry)
        _ = c.plan(now: 2300 + settle + rest)
        c.delivered(succeeded: 1, now: 3500)
        XCTAssertEqual(c.observe(1, now: 3500 + settle), .confirmed)
        XCTAssertNil(c.target)
    }

    func testReadingDifferentFromTheTargetButNotFromAppliedIsAReadingOfTheLastBurst() {
        // the knob moved on while the previous burst settled: verify against what was sent
        var c = controller(at: 0)
        _ = c.detent(1, now: 2000)
        _ = c.plan(now: 2000 + rest)
        c.delivered(succeeded: 1, now: 2300)
        _ = c.detent(1, now: 2400)
        XCTAssertEqual(c.observe(1, now: 2300 + settle + 200), .confirmed)
        XCTAssertEqual(c.target, 2, "the new target survives")
        XCTAssertEqual(c.plan(now: 2400 + rest + settle), 1)
    }

    func testExternalChangeIsAdoptedWhenIdle() {
        var c = controller(at: 1)
        XCTAssertEqual(c.observe(3, now: 5000), .adopted(3))
        XCTAssertEqual(c.shownIndex, 3)
        XCTAssertEqual(c.observe(3, now: 5500), .unchanged)
    }

    func testUnknownLevelWaitsForAReadingThenAppliesTheTurn() {
        var c = EffortController(levels: 5)
        XCTAssertEqual(c.detent(-1, now: 2000), .needsReading)
        XCTAssertEqual(c.plan(now: 2000 + rest), 0, "never a blind press")
        XCTAssertTrue(c.wantsReading(now: 2100))
        XCTAssertEqual(c.observe(3, now: 2000 + rest), .adopted(3))
        XCTAssertEqual(c.target, 2)
        XCTAssertEqual(c.plan(now: 2000 + rest), 4)
    }

    func testUnknownLevelGivesUpWhenNothingCanBeRead() {
        var c = EffortController(levels: 5)
        _ = c.detent(1, now: 2000)
        XCTAssertEqual(c.tick(now: 2000 + EffortController.unknownTimeoutMs), .unknownGaveUp)
        XCTAssertFalse(c.wantsReading(now: 9000))
        XCTAssertEqual(c.plan(now: 9000), 0)
    }

    func testNoStoredValueMeansTheFirstPressLandsOnTheFirstLevel() {
        var c = EffortController(levels: 5)
        XCTAssertEqual(c.observe(EffortController.unset, now: 1000), .adopted(EffortController.unset))
        XCTAssertNil(c.shownIndex)
        XCTAssertEqual(c.detent(-1, now: 2000), .atEdge)
        XCTAssertEqual(c.detent(1, now: 2000), .moved(0))
        XCTAssertEqual(c.plan(now: 2000 + rest), 1)
        c.delivered(succeeded: 1, now: 2300)
        XCTAssertEqual(c.applied, 0)
        var d = EffortController(levels: 5)
        _ = d.observe(EffortController.unset, now: 1000)
        _ = d.detent(1, now: 2000)
        _ = d.detent(1, now: 2010)
        _ = d.detent(1, now: 2020)
        XCTAssertEqual(d.plan(now: 2020 + rest), 3)
    }

    func testTurnRememberedWhileUnknownIsAppliedFromTheFirstReading() {
        var c = EffortController(levels: 5)
        _ = c.detent(1, now: 2000)
        _ = c.detent(1, now: 2010)
        XCTAssertEqual(c.observe(EffortController.unset, now: 2010 + rest), .adopted(EffortController.unset))
        XCTAssertEqual(c.target, 0)
    }

    func testAbandonedBurstDoesNotMoveTheTracker() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        XCTAssertEqual(c.plan(now: 2000 + rest), 1)
        c.abandon()
        XCTAssertEqual(c.applied, 1)
        XCTAssertNil(c.target)
        XCTAssertEqual(c.shownIndex, 1)
        XCTAssertEqual(c.inFlight, 0)
    }

    func testVerificationTimeoutTrustsTheAckedPresses() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        _ = c.plan(now: 2000 + rest)
        c.delivered(succeeded: 1, now: 2300)
        XCTAssertTrue(c.wantsReading(now: 2300 + settle))
        XCTAssertEqual(c.tick(now: 2300 + EffortController.verifyTimeoutMs), .verificationTimedOut)
        XCTAssertEqual(c.shownIndex, 2)
        XCTAssertFalse(c.isBusy)
    }

    func testUnreadableReadingsAreIgnored() {
        var c = controller(at: 1)
        XCTAssertEqual(c.observe(nil, now: 5000), .ignored)
        XCTAssertEqual(c.observe(9, now: 5000), .ignored)
    }

    func testModelWithoutAParameterNeverMoves() {
        var none = EffortController(levels: 0)
        XCTAssertEqual(none.detent(1, now: 0), .unsupported)
        var one = EffortController(levels: 1)
        XCTAssertEqual(one.detent(-1, now: 0), .unsupported)
        XCTAssertEqual(one.plan(now: 1000), 0)
    }

    func testResetForgetsEverything() {
        var c = controller(at: 2)
        _ = c.detent(1, now: 2000)
        c.reset(levels: 3)
        XCTAssertEqual(c.levels, 3)
        XCTAssertNil(c.applied)
        XCTAssertNil(c.target)
        XCTAssertFalse(c.isBusy)
    }

    func testThreeLevelModelGoesDownWithTwoPresses() {
        var c = controller(levels: 3, at: 2)
        _ = c.detent(-1, now: 2000)
        XCTAssertEqual(c.plan(now: 2000 + rest), 2)
    }

    func testBurstsThatNeverLandStopAfterTheRetries() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        var t: Int64 = 2000 + rest
        for _ in 0...EffortController.maxRetries {
            XCTAssertEqual(c.plan(now: t), 1)
            c.delivered(succeeded: 0, now: t)
            t += settle
            XCTAssertEqual(c.observe(1, now: t), .confirmed)   // Cursor still holds the old level
            t += rest
        }
        XCTAssertEqual(c.plan(now: t), 0)
        XCTAssertNil(c.target)
        XCTAssertEqual(c.shownIndex, 1)
    }
}
