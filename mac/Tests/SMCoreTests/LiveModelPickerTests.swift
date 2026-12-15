import XCTest
@testable import SMCore

final class LiveModelPickerTests: XCTestCase {
    func testFirstMoveOpensThenArrows() {
        var p = LiveModelPicker()
        XCTAssertEqual(p.step(direction: .down, now: 0), [.open, .arrow(.down)])
        XCTAssertTrue(p.isOpen)
    }

    func testNextMovesOnlyPressArrows() {
        var p = LiveModelPicker()
        _ = p.step(direction: .down, now: 0)
        XCTAssertEqual(p.step(direction: .up, now: 300), [.arrow(.up)])
    }

    func testSidewaysMovesAreIgnored() {
        var p = LiveModelPicker()
        XCTAssertEqual(p.step(direction: .left, now: 0), [])
        XCTAssertFalse(p.isOpen)
    }

    func testAutoConfirmsOnlyAfterThePauseAndOnlyOnce() {
        var p = LiveModelPicker()
        _ = p.step(direction: .down, now: 0)
        XCTAssertFalse(p.confirm(now: p.autoConfirmMs - 1))
        XCTAssertTrue(p.confirm(now: p.autoConfirmMs))
        XCTAssertFalse(p.isOpen)
        XCTAssertFalse(p.confirm(now: p.autoConfirmMs * 3))
    }

    func testEachMoveRestartsThePause() {
        var p = LiveModelPicker()
        _ = p.step(direction: .down, now: 0)
        _ = p.step(direction: .down, now: 1000)
        XCTAssertFalse(p.confirm(now: 1000 + p.autoConfirmMs - 1))
        XCTAssertTrue(p.confirm(now: 1000 + p.autoConfirmMs))
    }

    func testKnobClickConfirmsAtOnceWhenOpenAndDoesNothingWhenClosed() {
        var p = LiveModelPicker()
        XCTAssertFalse(p.confirm(now: 0, force: true))
        _ = p.step(direction: .up, now: 0)
        XCTAssertTrue(p.confirm(now: 10, force: true))
        XCTAssertEqual(p.step(direction: .up, now: 20), [.open, .arrow(.up)])
    }

    func testCancelClosesWithoutConfirming() {
        var p = LiveModelPicker()
        _ = p.step(direction: .up, now: 0)
        p.cancel()
        XCTAssertFalse(p.isOpen)
        XCTAssertFalse(p.confirm(now: 5000))
    }
}
