import XCTest
@testable import SMCore

/// A fake Cursor: pressing cycles the level forward (wrapping), with scripted per-press effects:
/// 1 = normal, 0 = lost, 2 = took effect twice.
private final class FakeCursor {
    var level: Int
    let levels: Int
    var effects: [Int]
    private(set) var presses = 0

    init(level: Int, levels: Int, effects: [Int] = []) {
        self.level = level; self.levels = levels; self.effects = effects
    }

    func press() {
        presses += 1
        let effect = effects.isEmpty ? 1 : effects.removeFirst()
        level = (level + effect) % levels
    }
}

private struct Run {
    var controller: EffortController
    let cursor: FakeCursor
    var source = ObservationSource.accessibility
    var now: Int64 = 1000
    var pressTimes: [Int64] = []
    var directCalls: [Int] = []
    /// What a direct selection does: nil = the route fails, else the level Cursor lands on.
    var directResult: (Int) -> Int? = { _ in nil }

    init(levels: Int, at level: Int, effects: [Int] = [], source: ObservationSource = .accessibility) {
        controller = EffortController(levels: levels)
        cursor = FakeCursor(level: level, levels: levels, effects: effects)
        self.source = source
        _ = controller.observe(level, now: now, source: source)
    }

    mutating func turn(_ delta: Int) {
        _ = controller.detent(delta, now: now)
    }

    /// Polls like the app (every 25 ms) until the loop ends or `ms` passed.
    mutating func run(for ms: Int64 = 20_000) {
        let end = now + ms
        while now < end {
            now += 25
            _ = controller.observe(cursor.level, now: now, source: source)
            switch controller.next(now: now) {
            case .none, .read:
                break
            case .press:
                controller.pressSent(now: now)
                pressTimes.append(now)
                cursor.press()
            case .direct(let level):
                directCalls.append(level)
                if let landed = directResult(level) {
                    cursor.level = landed
                    controller.directSent(now: now)
                } else {
                    controller.directFailed()
                }
            case .blind(let count):
                for _ in 0..<count { cursor.press() }
                controller.blindSent(now: now)
            case .finished, .gaveUp, .blindStop:
                return
            }
        }
    }
}

final class EffortControllerTests: XCTestCase {
    func testReachesTheTargetOnePressAtATime() {
        var r = Run(levels: 4, at: 0)
        r.turn(1); r.turn(1)
        r.run()
        XCTAssertEqual(r.cursor.level, 2)
        XCTAssertEqual(r.cursor.presses, 2)
        XCTAssertNil(r.controller.target)
        XCTAssertEqual(r.controller.shownIndex, 2)
    }

    func testPressesAreSerialisedEachWaitsForAnObservedChange() {
        var r = Run(levels: 5, at: 0)
        for _ in 0..<3 { r.turn(1) }
        r.run()
        XCTAssertEqual(r.cursor.level, 3)
        XCTAssertEqual(r.pressTimes.count, 3)
        XCTAssertTrue(zip(r.pressTimes, r.pressTimes.dropFirst()).allSatisfy { $1 > $0 })
    }

    func testALostPressIsRetriedAndNeverLeavesTheAppOffset() {
        var r = Run(levels: 4, at: 0, effects: [0, 1])
        r.turn(1)
        r.run()
        XCTAssertEqual(r.cursor.level, 1)
        XCTAssertEqual(r.cursor.presses, 2)
        XCTAssertEqual(r.controller.observed, 1)
        XCTAssertGreaterThanOrEqual(r.pressTimes[1] - r.pressTimes[0], EffortController.axChangeTimeoutMs)
    }

    func testADoubleEffectPressIsCorrected() {
        // Down one level from 3 of 4 = three forward presses; the first one counts twice.
        var r = Run(levels: 4, at: 3, effects: [2])
        r.turn(-1)
        r.run()
        XCTAssertEqual(r.cursor.level, 2)
        XCTAssertEqual(r.controller.observed, 2)
        XCTAssertNil(r.controller.target)
        XCTAssertEqual(r.cursor.presses, 2)   // fewer than planned: the observation said so
    }

    func testTheOnlyOneOfThreeBurstPressesTookEffectScenarioNeverStaysOffByTwo() {
        // The field failure: a "down one" burst where two of three presses were swallowed.
        var r = Run(levels: 4, at: 0, effects: [1, 0, 1, 1])
        r.turn(1); r.turn(1); r.turn(1)   // up to level 3
        r.run()
        XCTAssertEqual(r.cursor.level, 3)
        XCTAssertEqual(r.controller.shownIndex, 3)
    }

    func testANewDetentDuringTheLoopOnlyMovesTheTarget() {
        var r = Run(levels: 6, at: 0)
        for _ in 0..<4 { r.turn(1) }
        r.run(for: 120)   // loop under way (first presses sent), not finished
        XCTAssertEqual(r.controller.target, 4)
        r.turn(1)         // knob again while the loop works
        XCTAssertEqual(r.controller.target, 5)
        r.run()
        XCTAssertEqual(r.cursor.level, 5)
        XCTAssertNil(r.controller.target)
    }

    func testTurningBackToWhereCursorIsEndsWithoutAPress() {
        var r = Run(levels: 4, at: 1)
        r.turn(1)
        r.turn(-1)
        r.run()
        XCTAssertEqual(r.cursor.presses, 0)
        XCTAssertEqual(r.controller.shownIndex, 1)
    }

    func testTheTargetClampsAtBothEnds() {
        var r = Run(levels: 3, at: 2)
        XCTAssertEqual(r.controller.detent(1, now: r.now), .atEdge)
        var low = Run(levels: 3, at: 0)
        XCTAssertEqual(low.controller.detent(-1, now: low.now), .atEdge)
        XCTAssertNil(low.controller.target)
        r.turn(-1)
        XCTAssertEqual(r.controller.target, 1)
    }

    func testStopsBlindAfterTwoPressesWithNoObservedChangeAndAdoptsWhatCursorShows() {
        var r = Run(levels: 3, at: 0, effects: Array(repeating: 0, count: 40))
        r.turn(1)
        var stopped: EffortController.Action?
        let end = r.now + 60_000
        while r.now < end, stopped == nil {
            r.now += 25
            _ = r.controller.observe(r.cursor.level, now: r.now)
            switch r.controller.next(now: r.now) {
            case .press: r.controller.pressSent(now: r.now); r.cursor.press()
            case .blindStop(let level): stopped = .blindStop(level: level)
            default: break
            }
        }
        XCTAssertEqual(stopped, .blindStop(level: 0))
        XCTAssertEqual(r.cursor.presses, EffortController.blindStopPresses)
        XCTAssertNil(r.controller.target)
        XCTAssertEqual(r.controller.shownIndex, 0)   // the UI snaps to the observed value
    }

    func testAnUnreadableBarNeverMakesTheControllerKeepPressing() {
        // The recorded failure: the label cannot be matched, so no change is ever observed.
        var c = EffortController(levels: 4)
        _ = c.observe(0, now: 0)
        _ = c.detent(1, now: 0); _ = c.detent(1, now: 0); _ = c.detent(1, now: 0)
        var sent = 0
        var now: Int64 = 0
        var ended = false
        while now < 30_000, !ended {
            now += 25
            _ = c.observe(nil, now: now)   // nothing readable
            switch c.next(now: now) {
            case .press: c.pressSent(now: now); sent += 1
            case .blindStop, .gaveUp: ended = true
            default: break
            }
        }
        XCTAssertTrue(ended)
        XCTAssertEqual(sent, 2)
        XCTAssertLessThanOrEqual(now, 2 * EffortController.axChangeTimeoutMs + 400)
    }

    func testLostPressesThatAreNotConsecutiveDoNotTriggerTheBlindStop() {
        var r = Run(levels: 6, at: 0, effects: [0, 1, 0, 1, 1])
        for _ in 0..<3 { r.turn(1) }
        r.run()
        XCTAssertEqual(r.cursor.level, 3)
        XCTAssertNil(r.controller.target)
    }

    func testCoalescesTheKnobBeforeActing() {
        var c = EffortController(levels: 4)
        _ = c.observe(0, now: 0)
        _ = c.detent(1, now: 1000)
        XCTAssertEqual(c.next(now: 1000 + EffortController.coalesceMs - 1), .none)
        XCTAssertEqual(c.next(now: 1000 + EffortController.coalesceMs), .press)
    }

    func testUnknownLevelAsksForAReadingAndKeepsTheTurn() {
        var c = EffortController(levels: 4)
        XCTAssertEqual(c.detent(1, now: 0), .needsReading)
        XCTAssertEqual(c.observe(1, now: 100), .adopted(1))
        XCTAssertEqual(c.target, 2)
        XCTAssertEqual(c.next(now: 400), .press)
    }

    func testUnreadableAndOutOfRangeReadingsAreIgnored() {
        var c = EffortController(levels: 4)
        XCTAssertEqual(c.observe(nil, now: 0), .unreadable)
        XCTAssertEqual(c.observe(9, now: 0), .unreadable)
        XCTAssertNil(c.observed)
    }

    func testHandChangesWhenIdleAreAdopted() {
        var c = EffortController(levels: 4)
        _ = c.observe(1, now: 0)
        XCTAssertEqual(c.observe(3, now: 10_000), .adopted(3))
        XCTAssertEqual(c.shownIndex, 3)
        XCTAssertEqual(c.observe(3, now: 10_500), .unchanged)
    }

    func testTheChangeAfterAPressReportsItsLatency() {
        var c = EffortController(levels: 4)
        _ = c.observe(0, now: 0)
        _ = c.detent(1, now: 0)
        XCTAssertEqual(c.next(now: 300), .press)
        c.pressSent(now: 300)
        XCTAssertEqual(c.observe(0, now: 400), .unchanged)
        XCTAssertEqual(c.observe(1, now: 450), .changed(from: 0, to: 1, latencyMs: 150))
        XCTAssertEqual(c.next(now: 500), .finished(level: 1, unverified: false))
    }

    func testALateChangeAfterTheTimeoutIsStillObservedAndNotReplayedBlindly() {
        var c = EffortController(levels: 4)
        _ = c.observe(0, now: 0)
        _ = c.detent(1, now: 0)
        _ = c.next(now: 300)
        c.pressSent(now: 300)
        XCTAssertEqual(c.next(now: 300 + EffortController.axChangeTimeoutMs - 1), .none)
        _ = c.observe(1, now: 300 + EffortController.axChangeTimeoutMs - 10)   // lands just before the timeout
        XCTAssertEqual(c.next(now: 300 + EffortController.axChangeTimeoutMs), .finished(level: 1, unverified: false))
    }

    // MARK: Direct selection

    func testDirectSelectionComesFirstAndIsConfirmedByTheObservedLevel() {
        var r = Run(levels: 4, at: 0)
        r.controller.directAllowed = true
        r.directResult = { $0 }
        r.turn(1); r.turn(1); r.turn(1)
        r.run()
        XCTAssertEqual(r.directCalls, [3])
        XCTAssertEqual(r.cursor.presses, 0)
        XCTAssertEqual(r.cursor.level, 3)
        XCTAssertNil(r.controller.target)
    }

    func testAFailedDirectRouteFallsBackToPressesAndIsNotRetried() {
        var r = Run(levels: 4, at: 0)
        r.controller.directAllowed = true
        r.turn(1); r.turn(1)
        r.run()
        XCTAssertEqual(r.directCalls, [2])   // once per run
        XCTAssertEqual(r.cursor.level, 2)
        XCTAssertEqual(r.cursor.presses, 2)
    }

    func testADirectSelectionThatLandsElsewhereIsFinishedWithPresses() {
        var r = Run(levels: 5, at: 0)
        r.controller.directAllowed = true
        r.directResult = { _ in 1 }   // lands on the wrong level
        r.turn(1); r.turn(1); r.turn(1)
        r.run()
        XCTAssertEqual(r.cursor.level, 3)
        XCTAssertEqual(r.cursor.presses, 2)
        XCTAssertEqual(r.directCalls.count, 1)
    }

    /// Field log: the knob moved again while a direct selection ran; the new target fell to the visible
    /// forward cycle. A new target now gets its own direct selection.
    func testANewTargetDuringADirectSelectionGetsItsOwnDirectSelection() {
        var c = EffortController(levels: 5)
        _ = c.observe(1, now: 0)
        c.directAllowed = true
        _ = c.detent(1, now: 0)
        XCTAssertEqual(c.next(now: 100), .direct(2))
        c.directSent(now: 100)
        _ = c.detent(1, now: 150)
        _ = c.detent(1, now: 160)
        _ = c.observe(2, now: 200)   // the first selection landed
        XCTAssertEqual(c.next(now: 260), .direct(4))
        c.directFailed()
        XCTAssertEqual(c.next(now: 300), .press, "the same target is not retried: presses are the last resort")
    }

    func testDirectAttemptsPerRunAreBounded() {
        var c = EffortController(levels: 6)
        _ = c.observe(0, now: 0)
        c.directAllowed = true
        _ = c.detent(1, now: 0)
        XCTAssertEqual(c.next(now: 100), .direct(1))
        c.directFailed()
        _ = c.detent(1, now: 110)
        XCTAssertEqual(c.next(now: 200), .direct(2))
        c.directFailed()
        _ = c.detent(1, now: 210)
        XCTAssertEqual(c.next(now: 300), .press, "at most \(EffortController.maxDirectAttempts) per run")
    }

    func testDirectIsOffWhenNotAllowed() {
        var r = Run(levels: 4, at: 0)
        r.turn(1)
        r.run()
        XCTAssertTrue(r.directCalls.isEmpty)
    }

    func testDirectWithOnlyTheDatabaseTrustsADeliveredSelectionAfterTheTimeout() {
        var c = EffortController(levels: 4)
        _ = c.observe(0, now: 0, source: .database)
        c.directAllowed = true
        _ = c.detent(1, now: 0)
        XCTAssertEqual(c.next(now: 300), .direct(1))
        c.directSent(now: 300)
        XCTAssertEqual(c.next(now: 300 + EffortController.dbDirectTimeoutMs - 1), .none)
        XCTAssertEqual(c.next(now: 300 + EffortController.dbDirectTimeoutMs), .finished(level: 1, unverified: true))
        XCTAssertEqual(c.observed, 1)
    }

    // MARK: Database only (low confidence)

    func testTheDatabaseNeverDrivesPressesOneByOneItSendsOneBlindBurst() {
        var c = EffortController(levels: 4)
        _ = c.observe(0, now: 0, source: .database)
        _ = c.detent(1, now: 0); _ = c.detent(1, now: 0); _ = c.detent(1, now: 0)
        XCTAssertEqual(c.next(now: 300), .blind(count: 3))
        c.blindSent(now: 300)
        XCTAssertNil(c.target)
        XCTAssertEqual(c.shownIndex, 3)
        XCTAssertEqual(c.next(now: 2000), .none)   // no retries
    }

    func testTheBlindCountIsTheForwardDistanceFromTheLastKnownLevel() {
        var c = EffortController(levels: 4)
        _ = c.observe(3, now: 0, source: .database)
        _ = c.detent(-1, now: 0)   // 3 -> 2: three forward presses with wrapping
        XCTAssertEqual(c.next(now: 300), .blind(count: 3))
        var u = EffortController(levels: 4)
        _ = u.observe(EffortController.unset, now: 0, source: .database)
        _ = u.detent(1, now: 0)    // unset -> 0
        XCTAssertEqual(u.next(now: 300), .blind(count: 1))
    }

    func testABarThatGoesAwayDegradesToTheDatabaseAndTheNextRunIsBlind() {
        var c = EffortController(levels: 5)
        _ = c.observe(1, now: 0)
        c.degradeToDatabase()
        _ = c.detent(1, now: 10)
        XCTAssertEqual(c.next(now: 400), .blind(count: 1))
    }

    func testAStaleDatabaseReadingRightAfterARunDoesNotRevertTheDisplay() {
        var c = EffortController(levels: 4)
        _ = c.observe(0, now: 0)
        _ = c.detent(1, now: 0)
        XCTAssertEqual(c.next(now: 300), .press)
        c.pressSent(now: 300)
        _ = c.observe(1, now: 400)
        XCTAssertEqual(c.next(now: 500), .finished(level: 1, unverified: false))
        XCTAssertEqual(c.observe(0, now: 600, source: .database), .unchanged)   // lagging database
        XCTAssertEqual(c.shownIndex, 1)
        XCTAssertEqual(c.observe(0, now: 500 + EffortController.dbQuietMs + 1, source: .database), .adopted(0))
    }

    func testTheBarChangingTheModelMidRunCannotRunAway() {
        // Believed model has 4 levels; the bar then shows another model with 2 levels (reset), and the
        // old target must not survive into the new level space.
        var c = EffortController(levels: 4)
        _ = c.observe(0, now: 0)
        _ = c.detent(1, now: 0); _ = c.detent(1, now: 0); _ = c.detent(1, now: 0)
        c.reset(levels: 2)
        XCTAssertNil(c.target)
        XCTAssertEqual(c.next(now: 1000), .none)
        XCTAssertEqual(c.observe(1, now: 1010), .adopted(1))
        XCTAssertEqual(c.detent(1, now: 1020), .atEdge)
    }

    // MARK: No readings at all

    func testWithoutAnyReadingTheLocalCounterAdvances() {
        var c = EffortController(levels: 4)
        c.assumeUnset()
        XCTAssertEqual(c.detent(1, now: 0), .moved(0))
        XCTAssertEqual(c.next(now: 300), .press)
        c.pressSent(now: 300)
        XCTAssertEqual(c.observed, 0)
        XCTAssertEqual(c.next(now: 400), .finished(level: 0, unverified: false))
    }

    func testFromUnsetTheFirstPressLandsOnTheFirstLevelAndLowerTurnsStop() {
        var c = EffortController(levels: 3)
        _ = c.observe(EffortController.unset, now: 0)
        XCTAssertEqual(c.detent(-1, now: 0), .atEdge)
        XCTAssertEqual(c.detent(1, now: 0), .moved(0))
    }

    func testGivesUpWaitingForAFirstReading() {
        var c = EffortController(levels: 4)
        _ = c.detent(1, now: 0)
        XCTAssertEqual(c.tick(now: 1000), .none)
        XCTAssertEqual(c.tick(now: EffortController.unknownTimeoutMs), .unknownGaveUp)
    }

    func testUnsupportedModelsHaveNothingToTurn() {
        var c = EffortController(levels: 1)
        XCTAssertEqual(c.detent(1, now: 0), .unsupported)
    }
}
