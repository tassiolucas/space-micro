import XCTest
@testable import SMCore

final class KnobRestTests: XCTestCase {
    func testCommitsAfterTheKnobRested() {
        var k = KnobRest()
        XCTAssertNil(k.advance(now: 1000))
        k.detent(level: 2, now: 0)
        XCTAssertTrue(k.isTurning)
        XCTAssertNil(k.advance(now: EffortController.coalesceMs - 1))
        XCTAssertEqual(k.advance(now: EffortController.coalesceMs), 2)
        XCTAssertFalse(k.isTurning)
        XCTAssertEqual(k.restedAt, EffortController.coalesceMs)
        XCTAssertNil(k.advance(now: 10_000), "one commit per turn")
    }

    func testEveryDetentRestartsTheRestClock() {
        var k = KnobRest()
        k.detent(level: 1, now: 0)
        k.detent(level: 2, now: 60)
        XCTAssertNil(k.advance(now: 100))
        XCTAssertEqual(k.advance(now: 140), 2)
    }

    func testCancelDropsTheTurn() {
        var k = KnobRest()
        k.detent(level: 1, now: 0)
        k.cancel()
        XCTAssertNil(k.advance(now: 1000))
    }
}
