import XCTest
@testable import SMCore

final class ClassicWindowBridgeTests: XCTestCase {
    func testAgentsWindowKeepsTheDefaultPath() {
        XCTAssertEqual(ClassicWindowBridge.outcome(handled: false, ok: true), .useDefaultPath)
        XCTAssertEqual(ClassicWindowBridge.outcome(handled: false, ok: false), .useDefaultPath)
    }

    func testClassicWindowSuccessAndFailure() {
        XCTAssertEqual(ClassicWindowBridge.outcome(handled: true, ok: true), .done)
        XCTAssertEqual(ClassicWindowBridge.outcome(handled: true, ok: false), .failed)
    }

    func testCapabilityName() {
        XCTAssertEqual(ClassicWindowBridge.capability, "classicWindow")
    }
}
