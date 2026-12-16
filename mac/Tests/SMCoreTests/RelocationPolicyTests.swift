import XCTest
@testable import SMCore

final class RelocationPolicyTests: XCTestCase {
    typealias Policy = RelocationPolicy<String>

    /// The field bug: the bar lives in window B while window A stays focused. The old watchdog compared the
    /// focused window with the bar's window every second and re-walked both windows each time.
    func testABarInAnotherWindowThanTheFocusedOneIsNotSearchedAgainEverySecond() {
        var p = Policy()
        XCTAssertEqual(p.focused("A", located: "B", now: 0), .searchWindow("A"), "first sight of A: look once")
        p.noBar(in: "A", now: 0)
        var searches = 0
        for second in 1...60 {
            let now = Int64(second) * 1000
            if case .searchWindow = p.focused("A", located: "B", now: now) {
                searches += 1
                p.noBar(in: "A", now: now)
            }
        }
        XCTAssertLessThanOrEqual(searches, Int(60_000 / Policy.barlessTTLms), "at most once per barless TTL, not every second")
    }

    /// A chat opened in the focused window after it was found without a bar, while the bar in the other
    /// window stays alive: the focused window is looked at again after the TTL even with no focus change.
    func testAFocusedWindowThatStaysFocusedIsLookedAtAgainAfterTheTTL() {
        var p = Policy()
        XCTAssertEqual(p.focused("A", located: "B", now: 0), .searchWindow("A"))
        p.noBar(in: "A", now: 0)
        XCTAssertEqual(p.focused("A", located: "B", now: Policy.barlessTTLms - 1), .keep)
        XCTAssertEqual(p.focused("A", located: "B", now: Policy.barlessTTLms), .searchWindow("A"))
        p.found(in: "A")
        XCTAssertEqual(p.focused("A", located: "A", now: Policy.barlessTTLms + 1000), .keep)
    }

    func testFocusOnTheBarsWindowNeverSearches() {
        var p = Policy()
        XCTAssertEqual(p.focused("B", located: "B", now: 0), .keep)
        XCTAssertEqual(p.focused("B", located: "B", now: 1000), .keep)
    }

    func testARealSwitchToAnotherWindowSearchesOnlyThatWindow() {
        var p = Policy()
        _ = p.focused("B", located: "B", now: 0)
        XCTAssertEqual(p.focused("C", located: "B", now: 100), .searchWindow("C"))
        p.found(in: "C")
        XCTAssertEqual(p.focused("C", located: "C", now: 200), .keep)
    }

    func testABarlessWindowIsLookedAtAgainAfterItsTTL() {
        var p = Policy()
        _ = p.focused("A", located: "B", now: 0)
        p.noBar(in: "A", now: 0)
        _ = p.focused("B", located: "B", now: 1000)
        XCTAssertEqual(p.focused("A", located: "B", now: 2000), .keep, "known barless")
        _ = p.focused("B", located: "B", now: 3000)
        XCTAssertEqual(p.focused("A", located: "B", now: Policy.barlessTTLms + 1), .searchWindow("A"), "the chat may have opened since")
        XCTAssertFalse(p.isKnownBarless("A", now: Policy.barlessTTLms + 1))
    }

    func testNilFocusKeepsAndResetForgets() {
        var p = Policy()
        XCTAssertEqual(p.focused(nil, located: "B", now: 0), .keep)
        _ = p.focused("A", located: nil, now: 0)
        p.noBar(in: "A", now: 0)
        p.reset()
        XCTAssertNil(p.lastFocused)
        XCTAssertEqual(p.focused("A", located: nil, now: 10), .searchWindow("A"))
    }

    func testTheBarlessListIsBounded() {
        var p = Policy()
        for i in 0..<(Policy.barlessCapacity + 5) { p.noBar(in: "W\(i)", now: 0) }
        XCTAssertFalse(p.isKnownBarless("W0", now: 1), "the oldest entries are dropped")
        XCTAssertTrue(p.isKnownBarless("W\(Policy.barlessCapacity + 4)", now: 1))
    }
}

final class EffortReadGateTests: XCTestCase {
    func testTheFirstReadingAndRepeatsPassAtOnce() {
        var g = EffortReadGate()
        XCTAssertEqual(g.filter(.level(1), expanded: false, now: 0), .pass(.level(1)))
        XCTAssertEqual(g.filter(.level(1), expanded: false, now: 30), .pass(.level(1)))
    }

    func testAChangeNeedsTwoConsecutiveReads() {
        var g = EffortReadGate()
        _ = g.filter(.level(1), expanded: false, now: 0)
        XCTAssertEqual(g.filter(.level(3), expanded: false, now: 1000), .hold(stable: .level(1), confirmSoon: true))
        XCTAssertEqual(g.filter(.level(3), expanded: false, now: 1030), .pass(.level(3)))
        XCTAssertEqual(g.stable, .level(3))
    }

    /// Field log: right after xhigh was set, one read said low, then xhigh again.
    func testASingleBogusReadIsDropped() {
        var g = EffortReadGate()
        _ = g.filter(.level(3), expanded: false, now: 0)
        XCTAssertEqual(g.filter(.level(0), expanded: false, now: 1000), .hold(stable: .level(3), confirmSoon: true))
        XCTAssertEqual(g.filter(.level(3), expanded: false, now: 1030), .pass(.level(3)))
        XCTAssertEqual(g.filter(.level(0), expanded: false, now: 1060), .hold(stable: .level(3), confirmSoon: true),
                       "the doubt starts over")
    }

    func testATransientReadWhileThePickerIsOpenIsHeld() {
        var g = EffortReadGate()
        _ = g.filter(.level(1), expanded: false, now: 0)
        XCTAssertEqual(g.filter(.level(0), expanded: true, now: 100), .hold(stable: .level(1), confirmSoon: true))
        XCTAssertEqual(g.filter(.level(0), expanded: true, now: 130), .hold(stable: .level(1), confirmSoon: true))
        XCTAssertEqual(g.filter(.level(1), expanded: true, now: 160), .pass(.level(1)), "the flicker is gone")
        XCTAssertEqual(g.stable, .level(1))
    }

    /// Cursor keeps the picker open after the user chooses a level by hand: that change must still sync,
    /// without waiting for the menu to close.
    func testAChoiceMadeByHandSyncsWhileThePickerStaysOpen() {
        var g = EffortReadGate()
        _ = g.filter(.level(1), expanded: false, now: 0)
        XCTAssertEqual(g.filter(.level(3), expanded: true, now: 1000), .hold(stable: .level(1), confirmSoon: true))
        XCTAssertEqual(g.filter(.level(3), expanded: true, now: 1030), .hold(stable: .level(1), confirmSoon: true))
        XCTAssertEqual(g.filter(.level(3), expanded: true, now: 1000 + EffortReadGate.settleWhileOpenMs), .pass(.level(3)))
        XCTAssertEqual(g.stable, .level(3))
    }

    func testAValueThatKeepsChangingWhileOpenRestartsTheSettleClock() {
        var g = EffortReadGate()
        _ = g.filter(.level(1), expanded: false, now: 0)
        _ = g.filter(.level(2), expanded: true, now: 1000)
        _ = g.filter(.level(3), expanded: true, now: 1150)
        XCTAssertEqual(g.filter(.level(3), expanded: true, now: 1000 + EffortReadGate.settleWhileOpenMs),
                       .hold(stable: .level(1), confirmSoon: true), "level 3 has only held for 50 ms")
        XCTAssertEqual(g.filter(.level(3), expanded: true, now: 1150 + EffortReadGate.settleWhileOpenMs), .pass(.level(3)))
    }

    func testAfterThePickerClosesTheNewValueSettlesFirst() {
        var g = EffortReadGate()
        _ = g.filter(.level(1), expanded: false, now: 0)
        _ = g.filter(.level(1), expanded: true, now: 100)
        XCTAssertEqual(g.filter(.level(3), expanded: false, now: 200), .hold(stable: .level(1), confirmSoon: true))
        XCTAssertEqual(g.filter(.level(3), expanded: false, now: 230), .hold(stable: .level(1), confirmSoon: true),
                       "still inside the settle window")
        XCTAssertEqual(g.filter(.level(3), expanded: false, now: 200 + EffortReadGate.settleAfterCloseMs), .pass(.level(3)))
    }

    func testResetForgets() {
        var g = EffortReadGate()
        _ = g.filter(.level(1), expanded: false, now: 0)
        g.reset()
        XCTAssertEqual(g.filter(.level(4), expanded: false, now: 10), .pass(.level(4)))
    }
}

final class SyncMetricsTests: XCTestCase {
    func testRateCounterKeepsTheLastMinute() {
        var c = RateCounter()
        for s in 0..<90 { c.record(Int64(s) * 1000) }
        XCTAssertEqual(c.count(now: 89_000), 60)
        XCTAssertEqual(c.count(now: 200_000), 0)
    }

    func testLoopLagMeterReportsTheWorstStall() {
        var m = LoopLagMeter(periodMs: 20, windowMs: 1000)
        m.tick(0); m.tick(20); m.tick(40)
        XCTAssertEqual(m.maxLagMs(now: 40), 0)
        m.tick(540)
        XCTAssertEqual(m.maxLagMs(now: 540), 480)
        m.tick(560)
        XCTAssertEqual(m.maxLagMs(now: 1600), 0, "the stall left the window")
    }
}
