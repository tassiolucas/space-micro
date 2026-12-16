import XCTest
@testable import SMCore

final class EffortLabelTests: XCTestCase {
    private let four = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"],
                                       labels: ["Low", "Medium", "High", "Extra High"])
    private let sonnet = "Claude Sonnet 5.5"

    func testReadsTheLevelFromTheModelButtonText() {
        XCTAssertEqual(EffortLabel.level(in: "Claude Sonnet 5.5 Low", modelName: sonnet, parameter: four), 0)
        XCTAssertEqual(EffortLabel.level(in: "Claude Sonnet 5.5 Medium", modelName: sonnet, parameter: four), 1)
        XCTAssertEqual(EffortLabel.level(in: "Claude Sonnet 5.5 High", modelName: sonnet, parameter: four), 2)
    }

    func testExtraHighIsNotHigh() {
        XCTAssertEqual(EffortLabel.level(in: "Claude Sonnet 5.5 Extra High", modelName: sonnet, parameter: four), 3)
        XCTAssertEqual(EffortLabel.level(in: "claude sonnet 5.5 extra-high", modelName: sonnet, parameter: four), 3)
        XCTAssertEqual(EffortLabel.level(in: "Extra High", parameter: four), 3)
    }

    func testCaseSymbolsAndSeparatorsAreIgnored() {
        XCTAssertEqual(EffortLabel.level(in: "  CLAUDE SONNET 5.5  ·  HIGH ⌄ ", modelName: sonnet, parameter: four), 2)
        XCTAssertEqual(EffortLabel.level(in: "Sonnet 5.5 (High)", modelName: "Sonnet 5.5", parameter: four), 2)
    }

    func testTheValueNameWorksWhenTheCatalogHasNoLabel() {
        let plain = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"])
        XCTAssertEqual(plain.labels, ["Low", "Medium", "High", "Extra High"])
        XCTAssertEqual(EffortLabel.level(in: "Opus 5 Extra High", modelName: "Opus 5", parameter: plain), 3)
    }

    func testNoLevelInTheTextIsNil() {
        XCTAssertNil(EffortLabel.level(in: "Claude Sonnet 5.5", modelName: sonnet, parameter: four))
        XCTAssertNil(EffortLabel.level(in: "", modelName: sonnet, parameter: four))
        XCTAssertNil(EffortLabel.level(in: "Claude Sonnet 5.5 Turbo", modelName: sonnet, parameter: four))
    }

    func testTheLevelMayComeBeforeTheModelNameOrWithoutIt() {
        XCTAssertEqual(EffortLabel.level(in: "High Claude Sonnet 5.5", modelName: sonnet, parameter: four), 2)
        XCTAssertEqual(EffortLabel.level(in: "Agent High", parameter: four), 2)
    }

    func testFiveLevelsWithMaxAndMinimal() {
        let five = EffortParameter(id: "effort", values: ["minimal", "low", "medium", "high", "max"])
        XCTAssertEqual(EffortLabel.level(in: "GPT 6 Max", modelName: "GPT 6", parameter: five), 4)
        XCTAssertEqual(EffortLabel.level(in: "GPT 6 Minimal", modelName: "GPT 6", parameter: five), 0)
    }

    func testCatalogDisplayLabelsAreReadFromTheFirstKnownKey() throws {
        let json = """
        {"parameterDefinitions":[{"id":"effort","displayName":"Effort","isCycleableByHotkey":true,
          "parameterType":{"enumParameter":{"values":[
            {"value":"low","displayName":"Low"},{"value":"xhigh","label":"Extra High"},{"value":"high","name":"High"}]}}}]}
        """
        let entry = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let parameter = try XCTUnwrap(EffortParameter.parse(modelEntry: entry))
        XCTAssertEqual(parameter.labels, ["Low", "Extra High", "High"])
        XCTAssertEqual(parameter.title, "Effort")
        XCTAssertEqual(EffortLabel.level(in: "M Extra High", modelName: "M", parameter: parameter), 1)
    }

    func testParameterSurvivesACodableRoundTripAndOldDataWithoutLabels() throws {
        let data = try JSONEncoder().encode(four)
        XCTAssertEqual(try JSONDecoder().decode(EffortParameter.self, from: data), four)
        let old = try JSONDecoder().decode(EffortParameter.self, from: Data(#"{"id":"e","values":["low","high"]}"#.utf8))
        XCTAssertEqual(old.labels, ["Low", "High"])
    }
}

final class EffortPickerMatchTests: XCTestCase {
    private let four = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"],
                                       labels: ["Low", "Medium", "High", "Extra High"], title: "Effort")

    func testValueItemsMatchExactlyTheWantedLevel() {
        XCTAssertTrue(EffortPickerMatch.isValueItem("Medium", parameter: four, index: 1))
        XCTAssertTrue(EffortPickerMatch.isValueItem(" extra high ", parameter: four, index: 3))
        XCTAssertFalse(EffortPickerMatch.isValueItem("Extra High", parameter: four, index: 2))
        XCTAssertFalse(EffortPickerMatch.isValueItem("High effort mode", parameter: four, index: 2))
        XCTAssertFalse(EffortPickerMatch.isValueItem("", parameter: four, index: 0))
        XCTAssertFalse(EffortPickerMatch.isValueItem("Low", parameter: four, index: 9))
    }

    func testTheParameterEntryOpensTheSubmenu() {
        XCTAssertTrue(EffortPickerMatch.isParameterEntry("Effort", parameter: four))
        XCTAssertTrue(EffortPickerMatch.isParameterEntry("Effort  ›", parameter: four))
        XCTAssertTrue(EffortPickerMatch.isParameterEntry("Effort High", parameter: four))
        XCTAssertTrue(EffortPickerMatch.isParameterEntry("Reasoning", parameter: four))
        XCTAssertFalse(EffortPickerMatch.isParameterEntry("Efforts of the team", parameter: four))
        XCTAssertFalse(EffortPickerMatch.isParameterEntry("Claude Sonnet 5.5", parameter: four))
    }
}

final class EffortRoutePlanTests: XCTestCase {
    func testClassicWindowTriesSetParamsThenThePickerThenSteps() {
        XCTAssertEqual(EffortRoutePlan.routes(directEnabled: true, bridgeSupportsSetParams: true, setParamsRefused: false,
                                              hasSelectedChat: true, axReachable: true), [.setParams, .axPicker, .step])
    }

    func testAgentsWindowSkipsSetParamsOnceRefused() {
        XCTAssertEqual(EffortRoutePlan.routes(directEnabled: true, bridgeSupportsSetParams: true, setParamsRefused: true,
                                              hasSelectedChat: true, axReachable: true), [.axPicker, .step])
    }

    func testNoSelectedChatNeverCallsSetParams() {
        XCTAssertEqual(EffortRoutePlan.routes(directEnabled: true, bridgeSupportsSetParams: true, setParamsRefused: false,
                                              hasSelectedChat: false, axReachable: true), [.axPicker, .step])
    }

    func testNothingReachableOrDisabledMeansStepping() {
        XCTAssertEqual(EffortRoutePlan.routes(directEnabled: true, bridgeSupportsSetParams: false, setParamsRefused: false,
                                              hasSelectedChat: true, axReachable: false), [.step])
        XCTAssertEqual(EffortRoutePlan.routes(directEnabled: false, bridgeSupportsSetParams: true, setParamsRefused: false,
                                              hasSelectedChat: true, axReachable: true), [.step])
    }

    func testSetParamsKeepsEveryCurrentValueAndChangesOnlyEffort() {
        let params = ModelParams.list(current: ["effort": "low", "context": "200k", "thinking": "true"],
                                      effortID: "effort", value: "xhigh")
        XCTAssertEqual(params, [["id": "context", "value": "200k"], ["id": "effort", "value": "xhigh"],
                                ["id": "thinking", "value": "true"]])
        XCTAssertEqual(ModelParams.list(current: [:], effortID: "effort", value: "high"), [["id": "effort", "value": "high"]])
    }

    func testDirectSelectIsOnByDefaultAndOldConfigKeepsIt() throws {
        XCTAssertTrue(SMConfig.default.effortDirectSelect)
        XCTAssertTrue(try JSONDecoder().decode(SMConfig.self, from: Data("{}".utf8)).effortDirectSelect)
        let off = try JSONDecoder().decode(SMConfig.self, from: Data(#"{"effortDirectSelect":false}"#.utf8))
        XCTAssertFalse(off.effortDirectSelect)
    }
}
