import XCTest
@testable import SMCore

final class ComposerBarReadingTests: XCTestCase {
    private let four = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"],
                                       labels: ["Low", "Medium", "High", "Extra High"])
    private let withMax = EffortParameter(id: "effort", values: ["low", "high", "max"], labels: ["Low", "High", "Max"])
    private lazy var catalog: [CursorModel] = [
        CursorModel(id: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", effort: four),
        CursorModel(id: "claude-sonnet-5", displayName: "Claude Sonnet 5", effort: four),
        CursorModel(id: "claude-opus-5-5", displayName: "Claude Opus 5.5", effort: withMax),
        CursorModel(id: "gemini-4-neon", displayName: "Gemini 4 Neon", effort: nil),
    ]
    private let glassClasses = ["vscode-model-picker__trigger", "other"]

    private func read(_ label: String, classes: [String]? = nil, siblings: [String] = []) -> ComposerBarReading {
        ComposerBarParser.parse(ComposerBarRaw(classList: classes ?? glassClasses, description: label, siblingTexts: siblings),
                                catalog: catalog)
    }

    func testGlassLabelWithModelAndEffort() {
        let r = read("Claude Sonnet 5.5 High")
        XCTAssertEqual(r.model, .known(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"))
        XCTAssertEqual(r.effort, .level(2))
        XCTAssertEqual(r.windowKind, .agents)
        XCTAssertEqual(r.modeID, "agent")
    }

    func testExtraHighIsNotHighAndTheLongestModelNameWins() {
        XCTAssertEqual(read("Claude Sonnet 5.5 Extra High").effort, .level(3))
        // "Claude Sonnet 5" is a prefix of the text, but "Claude Sonnet 5.5" is the model.
        XCTAssertEqual(read("Claude Sonnet 5.5 Low").model, .known(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"))
        XCTAssertEqual(read("Claude Sonnet 5 Low").model, .known(id: "claude-sonnet-5", name: "Claude Sonnet 5"))
    }

    func testUILibraryVariantWithSelectModelSuffix() {
        let r = read("Claude Sonnet 5.5 Medium, select model", classes: ["ui-model-picker__trigger"])
        XCTAssertEqual(r.model, .known(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"))
        XCTAssertEqual(r.effort, .level(1))
        XCTAssertEqual(r.windowKind, .classic)
    }

    func testTheMaxSuffixIsNotALevelButAMaxLevelIsStillRead() {
        let r = read("Claude Sonnet 5.5 High MAX")
        XCTAssertEqual(r.effort, .level(2))
        XCTAssertTrue(r.maxSuffix)
        // A model that really has a "Max" level.
        XCTAssertEqual(read("Claude Opus 5.5 Max").effort, .level(2))
        XCTAssertEqual(read("Claude Opus 5.5 High MAX").effort, .level(1))
    }

    func testPlusNSuffixIsDropped() {
        let r = read("Claude Sonnet 5.5 High + 2")
        XCTAssertEqual(r.model, .known(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"))
        XCTAssertEqual(r.effort, .level(2))
    }

    func testTruncatedLabelResolvesTheModelByUniquePrefixButNotTheLevel() {
        let r = read("Claude Opu…")
        XCTAssertEqual(r.model, .known(id: "claude-opus-5-5", name: "Claude Opus 5.5"))
        XCTAssertEqual(r.effort, .unreadable)
        XCTAssertTrue(r.truncated)
        let ambiguous = read("Claude Son…")
        XCTAssertEqual(ambiguous.model, .unknown)
        let cutLevel = read("Claude Sonnet 5.5 Hi…")
        XCTAssertEqual(cutLevel.model, .known(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"))
        XCTAssertEqual(cutLevel.effort, .unreadable)
    }

    func testCompactVariantShowsOnlyTheEffort() {
        let r = read("High")
        XCTAssertEqual(r.model, .compact)
        XCTAssertEqual(r.compactEffortText, "high")
        XCTAssertEqual(ComposerBarParser.compactLevel(r.compactEffortText, model: catalog[0]), .level(2))
        XCTAssertEqual(ComposerBarParser.compactLevel(r.compactEffortText, model: catalog[3]), .unreadable)
    }

    func testAutoLoadingAndSelectModelStates() {
        XCTAssertEqual(read("Auto").model, .auto)
        XCTAssertEqual(read("Loading models").model, .loading)
        XCTAssertEqual(read("Select model").model, .none)
    }

    func testUnknownModelNamesAreReportedUnknownAndNeverGetLevelsFromAnotherModel() {
        let r = read("Mystery Model 9 High")
        XCTAssertEqual(r.model, .unknown)
        XCTAssertEqual(r.effort, .unreadable)
    }

    func testModelWithoutAnEffortParameterIsNotApplicable() {
        XCTAssertEqual(read("Gemini 4 Neon").effort, .notApplicable)
    }

    func testModelNameWithNoLevelIsUnsetNotGuessed() {
        XCTAssertEqual(read("Claude Sonnet 5.5").effort, .unset)
    }

    func testTextsFromChildSpansAndTitleAreUsedWhenTheLabelIsEmpty() {
        let raw = ComposerBarRaw(classList: glassClasses, staticTexts: ["Claude Sonnet 5.5", "High"])
        let r = ComposerBarParser.parse(raw, catalog: catalog)
        XCTAssertEqual(r.model, .known(id: "claude-sonnet-5-5", name: "Claude Sonnet 5.5"))
        XCTAssertEqual(r.effort, .level(2))
    }

    func testModeChipPresentAndAbsent() {
        XCTAssertEqual(read("Claude Sonnet 5.5 High", siblings: ["Plan"]).modeID, "plan")
        XCTAssertEqual(read("Claude Sonnet 5.5 High", siblings: ["Ask"]).modeID, "chat")
        XCTAssertEqual(read("Claude Sonnet 5.5 High", siblings: ["Debug"]).modeID, "debug")
        XCTAssertEqual(read("Claude Sonnet 5.5 High", siblings: ["Multitask"]).modeID, "multitask")
        XCTAssertEqual(read("Claude Sonnet 5.5 High", siblings: ["Add agents, context, tools"]).modeID, "agent")
        XCTAssertEqual(read("Claude Sonnet 5.5 High", siblings: []).modeID, "agent")
        // The nearest known chip wins, other siblings are ignored.
        XCTAssertEqual(read("Claude Sonnet 5.5 High", siblings: ["something", "Plan", "Debug"]).modeID, "plan")
    }

    func testModeIsReadEvenWhenTheModelIsUnknown() {
        let r = read("Mystery Model", siblings: ["Debug"])
        XCTAssertEqual(r.model, .unknown)
        XCTAssertEqual(r.modeID, "debug")
    }

    func testTriggerClassDetectionAndExpandedState() {
        XCTAssertTrue(ComposerBarParser.hasTriggerClass(["x", "ui-model-picker__trigger"]))
        XCTAssertFalse(ComposerBarParser.hasTriggerClass(["model-picker"]))
        let r = ComposerBarParser.parse(ComposerBarRaw(classList: glassClasses, description: "Auto", expanded: true), catalog: catalog)
        XCTAssertTrue(r.expanded)
    }

    func testStructuralFallbackRecognisesTriggerTexts() {
        XCTAssertTrue(ComposerBarParser.looksLikeModelTrigger("Claude Opus 5.5 High", catalog: catalog))
        XCTAssertTrue(ComposerBarParser.looksLikeModelTrigger("Auto", catalog: catalog))
        XCTAssertFalse(ComposerBarParser.looksLikeModelTrigger("Send message", catalog: catalog))
    }
}
