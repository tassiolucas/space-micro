import XCTest
@testable import SMCore

final class ModelMatchingTests: XCTestCase {
    private let ids = ["default", "claude-sonnet-5", "claude-sonnet-5-5", "grok-4.7", "claude-opus-5-5"]

    func testExactMatchWins() {
        XCTAssertEqual(ModelIDMatcher.index(of: "claude-sonnet-5-5", in: ids), 2)
        XCTAssertEqual(ModelIDMatcher.index(of: "Claude-Sonnet-5", in: ids), 1)
    }

    func testVariantSuffixesMatchTheBaseModel() {
        XCTAssertEqual(ModelIDMatcher.index(of: "grok-4.7-low", in: ids), 3)
        XCTAssertEqual(ModelIDMatcher.index(of: "claude-opus-5-5-thinking", in: ids), 4)
        XCTAssertEqual(ModelIDMatcher.index(of: "claude-opus-5-5-max-thinking", in: ids), 4)
        XCTAssertEqual(ModelIDMatcher.index(of: "grok-4.7-xhigh-fast", in: ids), 3)
    }

    func testLongestBaseWinsAndDifferentVersionsNeverMatch() {
        XCTAssertEqual(ModelIDMatcher.index(of: "claude-sonnet-5-5-thinking", in: ids), 2)
        XCTAssertNil(ModelIDMatcher.index(of: "claude-opus-5", in: ids))
        XCTAssertNil(ModelIDMatcher.index(of: "claude-sonnet-5-6", in: ids))
        XCTAssertNil(ModelIDMatcher.index(of: "grok-4.7x", in: ids))
    }

    func testEmptyAndMissingIds() {
        XCTAssertNil(ModelIDMatcher.index(of: nil, in: ids))
        XCTAssertNil(ModelIDMatcher.index(of: "", in: ids))
        XCTAssertNil(ModelIDMatcher.index(of: "grok-4.7", in: []))
        XCTAssertNil(ModelIDMatcher.index(of: "anything", in: ["", "x"]))
    }
}

final class PacedQueueTests: XCTestCase {
    func testPopsAreSpacedByTheGap() {
        var q = PacedQueue<Int>(minGapMs: 150)
        q.push(1); q.push(2); q.push(3)
        XCTAssertEqual(q.pop(now: 1000), 1)
        XCTAssertNil(q.pop(now: 1100))
        XCTAssertEqual(q.pop(now: 1150), 2)
        XCTAssertNil(q.pop(now: 1200))
        XCTAssertEqual(q.pop(now: 1400), 3)
        XCTAssertNil(q.pop(now: 5000))
    }

    func testExtraPressesAreKeptNotDropped() {
        var q = PacedQueue<String>(minGapMs: 150)
        for _ in 0..<4 { q.push("mode") }
        var sent = 0
        var t: Int64 = 0
        while t < 2000 { if q.pop(now: t) != nil { sent += 1 }; t += 20 }
        XCTAssertEqual(sent, 4)
    }

    func testFirstItemIsImmediate() {
        var q = PacedQueue<Int>(minGapMs: 150)
        q.push(1)
        XCTAssertEqual(q.pop(now: 0), 1)
    }

    func testRunawayBacklogDropsTheOldest() {
        var q = PacedQueue<Int>(minGapMs: 0, capacity: 3)
        for i in 1...5 { q.push(i) }
        XCTAssertEqual(q.pending, [3, 4, 5])
        q.clear()
        XCTAssertTrue(q.isEmpty)
    }
}
