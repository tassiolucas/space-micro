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

    /// Feeds the same reading twice, `hold` ms apart, the way repeated database reads arrive.
    private func observeStable(_ c: inout EffortController, _ reading: Int, at t: Int64,
                               hold: Int64) -> (EffortController.Observation, Int64) {
        _ = c.observe(reading, now: t)
        let end = t + hold
        return (c.observe(reading, now: end), end)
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
            let (result, end) = observeStable(&c, 1, at: t, hold: EffortController.staleStableMs)
            XCTAssertEqual(result, .retry, "attempt \(attempt)")
            XCTAssertEqual(c.shownIndex, 2, "the ring keeps showing the target")
            XCTAssertEqual(c.applied, 1, "applied follows Cursor's real value")
            t = end + rest
            XCTAssertEqual(c.plan(now: t), 1)
        }
        c.delivered(succeeded: 1, now: t)
        t += settle
        XCTAssertEqual(observeStable(&c, 1, at: t, hold: EffortController.staleStableMs).0, .gaveUp(1))
        XCTAssertNil(c.target)
        XCTAssertEqual(c.shownIndex, 1)
    }

    func testRetryThatLandsOnTheTargetIsConfirmed() {
        var c = controller(at: 0)
        _ = c.detent(1, now: 2000)
        _ = c.plan(now: 2000 + rest)
        c.delivered(succeeded: 1, now: 2300)
        let (first, end) = observeStable(&c, 0, at: 2300 + settle, hold: EffortController.staleStableMs)
        XCTAssertEqual(first, .retry)
        let resend = end + rest
        XCTAssertEqual(c.plan(now: resend), 1)
        c.delivered(succeeded: 1, now: resend)
        XCTAssertEqual(c.observe(1, now: resend + settle), .confirmed)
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

    // MARK: - Stale readings and unknown deliveries (the "jumps of two levels" of the field video)

    /// Four levels, Cursor at Low, knob raised to High: one burst of two presses, acked.
    private let ack: Int64 = 2400

    private func ackedBurstLowToHigh() -> EffortController {
        var c = controller(levels: 4, at: 0)
        _ = c.detent(1, now: 2000)
        _ = c.detent(1, now: 2010)
        XCTAssertEqual(c.plan(now: 2010 + rest), 2)
        c.delivered(succeeded: 2, now: ack)
        return c
    }

    func testOneLaggingReadingNeverReplaysTheBurst() {
        var c = ackedBurstLowToHigh()
        // the database still says Low (it writes late): one sighting must not act
        XCTAssertEqual(c.observe(0, now: ack + settle), .ignored)
        XCTAssertFalse(c.lastNote.isEmpty)
        XCTAssertEqual(c.plan(now: ack + settle + rest), 0, "no second burst while the reading is doubtful")
        XCTAssertEqual(c.observe(2, now: ack + settle + 250), .confirmed, "the database caught up")
        XCTAssertNil(c.target)
        XCTAssertEqual(c.plan(now: ack + settle + 250 + rest), 0)
        XCTAssertEqual(c.shownIndex, 2)
    }

    func testDatabaseLaggingForAWhileStillDoesNotTriggerARetry() {
        var c = ackedBurstLowToHigh()
        XCTAssertEqual(c.observe(0, now: ack + settle), .ignored)
        XCTAssertEqual(c.observe(0, now: ack + settle + EffortController.staleStableMs - 1), .ignored,
                       "the old level stays suspicious until it was stable for a long time")
        XCTAssertEqual(c.observe(2, now: ack + settle + EffortController.staleStableMs), .confirmed)
        XCTAssertNil(c.target)
    }

    func testReadingThatStaysDifferentAndIsNotTheOldLevelRetriesAfterAShortHold() {
        var c = ackedBurstLowToHigh()
        let start = ack + settle
        XCTAssertEqual(c.observe(1, now: start), .ignored, "first sighting")
        XCTAssertEqual(c.observe(1, now: start + EffortController.stableMs - 1), .ignored)
        XCTAssertEqual(c.observe(1, now: start + EffortController.stableMs), .retry)
        XCTAssertEqual(c.applied, 1)
        XCTAssertEqual(c.plan(now: start + EffortController.stableMs + rest), 1)
    }

    func testReadingThatChangesBetweenSightingsRestartsTheHold() {
        var c = ackedBurstLowToHigh()
        let start = ack + settle
        XCTAssertEqual(c.observe(1, now: start), .ignored)
        XCTAssertEqual(c.observe(3, now: start + 400), .ignored, "another value: a new first sighting")
        XCTAssertEqual(c.observe(3, now: start + 400 + EffortController.stableMs - 1), .ignored)
        XCTAssertEqual(c.observe(3, now: start + 400 + EffortController.stableMs), .retry)
    }

    func testSampleTakenBeforeTheSettleWindowEndedIsIgnoredEvenIfHandledLater() {
        var c = ackedBurstLowToHigh()
        let late = ack + settle + 300
        XCTAssertEqual(c.observe(0, now: late, takenAt: ack + settle - 50), .ignored)
        XCTAssertTrue(c.lastNote.contains("sampled before"))
        XCTAssertEqual(c.observe(2, now: late, takenAt: ack + settle), .confirmed)
    }

    func testTimeoutNeverReplaysTheBurstAndRereadsTheLevel() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        XCTAssertEqual(c.plan(now: 2000 + rest), 1)
        let t: Int64 = 2000 + rest + 4000
        c.deliveryUnknown(now: t)
        XCTAssertNil(c.applied, "the presses may have landed")
        XCTAssertEqual(c.inFlight, 0)
        XCTAssertTrue(c.isBusy)
        XCTAssertEqual(c.shownIndex, 2, "the ring keeps showing the target")
        XCTAssertEqual(c.plan(now: t + rest), 0, "never planned from an unknown level")
        XCTAssertFalse(c.wantsReading(now: t + settle))
        let readAt = t + settle + EffortController.staleStableMs
        XCTAssertTrue(c.wantsReading(now: readAt))
        XCTAssertEqual(c.observe(2, now: readAt), .ignored, "first sighting")
        XCTAssertEqual(c.observe(2, now: readAt + EffortController.stableMs), .confirmed, "the burst had landed")
        XCTAssertNil(c.target)
        XCTAssertEqual(c.applied, 2)
        XCTAssertEqual(c.plan(now: readAt + 2000), 0)
    }

    func testTimeoutThatDidNotLandReplansFromTheRealLevel() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        XCTAssertEqual(c.plan(now: 2000 + rest), 1)
        let t: Int64 = 7000
        c.deliveryUnknown(now: t)
        let readAt = t + settle + EffortController.staleStableMs
        XCTAssertEqual(c.observe(1, now: readAt), .ignored)
        XCTAssertEqual(c.observe(1, now: readAt + EffortController.stableMs), .adopted(1))
        XCTAssertEqual(c.plan(now: readAt + EffortController.stableMs + rest), 1, "one press, from the level Cursor holds")
    }

    func testReadingSampledBeforeTheResyncWindowEndsIsIgnored() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        _ = c.plan(now: 2000 + rest)
        let t: Int64 = 7000
        c.deliveryUnknown(now: t)
        XCTAssertEqual(c.observe(1, now: t + 10_000, takenAt: t + 100), .ignored)
        XCTAssertNil(c.applied)
    }

    func testResyncThatNeverGetsAReadingEndsWithoutAGuess() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        _ = c.plan(now: 2000 + rest)
        let t: Int64 = 7000
        c.deliveryUnknown(now: t)
        XCTAssertEqual(c.tick(now: t + EffortController.verifyTimeoutMs), .verificationTimedOut)
        XCTAssertFalse(c.isBusy)
        XCTAssertNil(c.applied)
        XCTAssertNil(c.target)
        XCTAssertEqual(c.plan(now: t + 9000), 0)
    }

    func testRepeatedTimeoutsStopPressing() {
        var c = controller(at: 1)
        _ = c.detent(1, now: 2000)
        var t: Int64 = 2000 + rest
        for _ in 0...EffortController.maxRetries {
            XCTAssertEqual(c.plan(now: t), 1)
            c.deliveryUnknown(now: t)
            t += settle + EffortController.staleStableMs
            _ = c.observe(1, now: t)
            _ = c.observe(1, now: t + EffortController.stableMs)   // never landed
            t += EffortController.stableMs + rest
        }
        XCTAssertEqual(c.plan(now: t), 0)
        XCTAssertNil(c.target)
    }

    func testLevelsKeepWorkingAfterAResync() {
        var c = controller(levels: 4, at: 0)
        _ = c.detent(1, now: 2000)
        _ = c.plan(now: 2000 + rest)
        c.deliveryUnknown(now: 3000)
        let readAt: Int64 = 3000 + settle + EffortController.staleStableMs
        _ = c.observe(1, now: readAt)
        XCTAssertEqual(c.observe(1, now: readAt + EffortController.stableMs), .confirmed)
        XCTAssertEqual(c.detent(1, now: readAt + 1000), .moved(2))
        XCTAssertEqual(c.plan(now: readAt + 1000 + rest), 1)
    }
}
