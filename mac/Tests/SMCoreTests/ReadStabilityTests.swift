import XCTest
@testable import SMCore

final class ReadStabilityTests: XCTestCase {
    func testBackoffGrowsOnMissesAndIsCapped() {
        var b = RelocateBackoff()
        XCTAssertEqual(b.intervalMs(base: 1000, capMs: 10_000), 1000)
        b.recordMiss()
        XCTAssertEqual(b.intervalMs(base: 1000, capMs: 10_000), 2000)
        b.recordMiss(); b.recordMiss()
        XCTAssertEqual(b.intervalMs(base: 1000, capMs: 10_000), 8000)
        for _ in 0..<20 { b.recordMiss() }
        XCTAssertEqual(b.intervalMs(base: 1000, capMs: 10_000), 8000, "the shift stops at 8x")
        XCTAssertEqual(b.intervalMs(base: 1000, capMs: 4000), 4000, "the cap wins")
    }

    func testBackoffResetsOnAHit() {
        var b = RelocateBackoff()
        b.recordMiss(); b.recordMiss()
        b.recordHit()
        XCTAssertEqual(b.intervalMs(base: 1000, capMs: 10_000), 1000)
    }

    func testModeFallbackToAgentNeedsTwoConsecutiveReads() {
        var d = ModeDebouncer()
        XCTAssertEqual(d.filter("plan"), "plan")
        XCTAssertEqual(d.filter("agent"), "plan", "a single 'no chip' read may be a failed read")
        XCTAssertEqual(d.filter("agent"), "agent")
        XCTAssertEqual(d.filter("agent"), "agent")
    }

    func testAFailedReadBlipDoesNotFlipThePlanMode() {
        var d = ModeDebouncer()
        _ = d.filter("plan")
        XCTAssertEqual(d.filter("agent"), "plan")
        XCTAssertEqual(d.filter("plan"), "plan")
        XCTAssertEqual(d.filter("agent"), "plan", "the doubt starts over after a different read")
    }

    func testOtherModeChangesPassAtOnce() {
        var d = ModeDebouncer()
        XCTAssertEqual(d.filter("agent"), "agent")
        XCTAssertEqual(d.filter("plan"), "plan")
        XCTAssertEqual(d.filter("debug"), "debug")
        d.reset()
        XCTAssertEqual(d.filter("agent"), "agent", "after a reset the first read is taken as is")
    }
}
