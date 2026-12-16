import XCTest
@testable import SMCore

final class PickerRouteTests: XCTestCase {
    private let effort = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"],
                                         labels: ["Low", "Medium", "High", "Extra High"], title: "Effort")

    func testTheRouteRestsAfterThreeFailuresInARowAndASuccessResetsTheCount() {
        var h = PickerRouteHealth()
        XCTAssertFalse(h.recordFailure(now: 0))
        h.recordSuccess()
        XCTAssertFalse(h.recordFailure(now: 10))
        XCTAssertFalse(h.recordFailure(now: 20))
        XCTAssertTrue(h.recordFailure(now: 30))
        XCTAssertTrue(h.isDisabled(now: 31))
        XCTAssertFalse(h.recordFailure(now: 40), "only the failure that starts the cooldown reports it")
    }

    func testTheCooldownEnds() {
        var h = PickerRouteHealth()
        for i in 0..<PickerRouteHealth.maxConsecutiveFailures { h.recordFailure(now: Int64(i)) }
        XCTAssertTrue(h.isDisabled(now: 100))
        XCTAssertFalse(h.isDisabled(now: 2 + PickerRouteHealth.cooldownMs))
        XCTAssertFalse(h.recordFailure(now: 3 + PickerRouteHealth.cooldownMs), "a fresh count after the cooldown")
        XCTAssertEqual(h.consecutiveFailures, 1)
    }

    func testPickerExclusionReasons() {
        XCTAssertNil(EffortRoutePlan.pickerExclusion(directEnabled: true, axReachable: true, axPickerDisabled: false, cursorFrontLongEnough: true))
        XCTAssertEqual(EffortRoutePlan.pickerExclusion(directEnabled: false, axReachable: true, axPickerDisabled: false, cursorFrontLongEnough: true), .directDisabled)
        XCTAssertEqual(EffortRoutePlan.pickerExclusion(directEnabled: true, axReachable: false, axPickerDisabled: false, cursorFrontLongEnough: true), .axUnreachable)
        XCTAssertEqual(EffortRoutePlan.pickerExclusion(directEnabled: true, axReachable: true, axPickerDisabled: true, cursorFrontLongEnough: true), .routeCoolingDown)
        XCTAssertEqual(EffortRoutePlan.pickerExclusion(directEnabled: true, axReachable: true, axPickerDisabled: false, cursorFrontLongEnough: false), .focusTooRecent)
        XCTAssertEqual(DirectFailReason.rootMenuMissing.rawValue, "root-menu-missing")
    }

    func testADisabledPickerRouteIsLeftOutOfThePlanAndSoIsAnImmatureFocus() {
        XCTAssertEqual(EffortRoutePlan.routes(directEnabled: true, bridgeSupportsSetParams: false, setParamsRefused: false,
                                              hasSelectedChat: true, axReachable: true, axPickerDisabled: true), [.step])
        XCTAssertEqual(EffortRoutePlan.routes(directEnabled: true, bridgeSupportsSetParams: false, setParamsRefused: false,
                                              hasSelectedChat: true, axReachable: true, cursorFrontLongEnough: false), [.step])
        XCTAssertEqual(EffortRoutePlan.routes(directEnabled: true, bridgeSupportsSetParams: false, setParamsRefused: false,
                                              hasSelectedChat: true, axReachable: true), [.axPicker, .step])
    }

    func testMenuRecognition() {
        XCTAssertTrue(PickerMenuMatch.isRootMenu(description: "Claude Sonnet 5.5 parameters"))
        XCTAssertFalse(PickerMenuMatch.isRootMenu(description: "Effort options"))
        XCTAssertTrue(PickerMenuMatch.isOptionsMenu(description: "Effort options", parameter: effort))
        XCTAssertFalse(PickerMenuMatch.isOptionsMenu(description: "Context options", parameter: effort))
        XCTAssertTrue(PickerMenuMatch.isParameterRow("Effort High", parameter: effort))
        XCTAssertFalse(PickerMenuMatch.isParameterRow("Context 200k", parameter: effort))
        XCTAssertTrue(PickerMenuMatch.isValueRow("Extra High", parameter: effort, index: 3))
        XCTAssertFalse(PickerMenuMatch.isValueRow("High", parameter: effort, index: 3))
    }
}
