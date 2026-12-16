import XCTest
@testable import SMCore

final class PickerRouteTests: XCTestCase {
    private let effort = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"],
                                         labels: ["Low", "Medium", "High", "Extra High"], title: "Effort")

    func testTheRouteIsDisabledAfterTwoFailuresInARowAndASuccessResetsTheCount() {
        var h = PickerRouteHealth()
        XCTAssertFalse(h.recordFailure())
        h.recordSuccess()
        XCTAssertFalse(h.recordFailure())
        XCTAssertTrue(h.recordFailure())
        XCTAssertTrue(h.disabled)
        XCTAssertFalse(h.recordFailure(), "only the failure that disables reports it")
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
