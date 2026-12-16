import XCTest
@testable import SMCore

final class LiveMirrorTests: XCTestCase {
    private let four = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"],
                                       labels: ["Low", "Medium", "High", "Extra High"])
    private lazy var catalog = [
        CursorModel(id: "sonnet", displayName: "Claude Sonnet 5.5", effort: four),
        CursorModel(id: "opus", displayName: "Claude Opus 5.5", effort: four),
        CursorModel(id: "gemini", displayName: "Gemini 4 Neon", effort: nil),
    ]

    private func bar(_ label: String, siblings: [String] = []) -> ComposerBarReading {
        ComposerBarParser.parse(ComposerBarRaw(classList: ["vscode-model-picker__trigger"], description: label,
                                               siblingTexts: siblings), catalog: catalog)
    }

    func testABarReadingIsAdoptedAtOnceWithNoIdleGate() {
        var m = LiveMirror()
        let change = m.apply(bar: bar("Claude Sonnet 5.5 High", siblings: ["Plan"]), catalog: catalog, now: 10)
        XCTAssertTrue(change.contains([.model, .mode, .effort, .windowKind]))
        XCTAssertEqual(m.modelID, "sonnet")
        XCTAssertEqual(m.modeID, "plan")
        XCTAssertEqual(m.effortLevel, 2)
        XCTAssertEqual(m.windowKind, .agents)
        XCTAssertEqual(m.source(now: 20), .bar)
        let again = m.apply(bar: bar("Claude Sonnet 5.5 Low", siblings: ["Plan"]), catalog: catalog, now: 30)
        XCTAssertEqual(again, .effort)
    }

    func testSelectedAgentChangeKeepsTheOldValuesUntilTheNewReadingArrivesInTheSamePass() {
        var m = LiveMirror()
        _ = m.agentChanged("a", now: 0)
        _ = m.apply(bar: bar("Claude Sonnet 5.5 High"), catalog: catalog, now: 5)
        XCTAssertEqual(m.agentChanged("b", now: 100), .agent)
        XCTAssertEqual(m.modelID, "sonnet", "no blank flash")
        XCTAssertEqual(m.expireStale(now: 150), [])
        let change = m.apply(bar: bar("Claude Opus 5.5 Low", siblings: ["Debug"]), catalog: catalog, now: 150)
        XCTAssertTrue(change.contains([.model, .mode, .effort]))
        XCTAssertEqual(m.modelID, "opus")
        XCTAssertEqual(m.modeID, "debug")
        XCTAssertEqual(m.effortLevel, 0)
        XCTAssertEqual(m.expireStale(now: 10_000), [], "the reading cleared the pending expiry")
    }

    func testWithoutANewReadingTheOldAgentsValuesAreDroppedAfterTheGracePeriod() {
        var m = LiveMirror()
        _ = m.apply(bar: bar("Claude Sonnet 5.5 High"), catalog: catalog, now: 5)
        _ = m.agentChanged("b", now: 100)
        XCTAssertEqual(m.expireStale(now: 100 + LiveMirror.staleClearMs - 1), [])
        XCTAssertTrue(m.expireStale(now: 100 + LiveMirror.staleClearMs).contains([.model, .mode, .effort]))
        XCTAssertNil(m.modelID)
        XCTAssertNil(m.effort)
    }

    func testTheSameAgentTwiceIsNotAChange() {
        var m = LiveMirror()
        XCTAssertEqual(m.agentChanged("a", now: 0), .agent)
        XCTAssertEqual(m.agentChanged("a", now: 5), [])
    }

    func testTheDatabaseNeverOverridesAFreshBarAndIsAdoptedWhenTheBarIsStale() {
        var m = LiveMirror()
        _ = m.apply(bar: bar("Claude Sonnet 5.5 High"), catalog: catalog, now: 0)
        XCTAssertEqual(m.apply(database: DatabaseMirrorReading(modelID: "opus", modeID: "plan", effort: .level(0)), now: 500), [])
        XCTAssertEqual(m.modelID, "sonnet")
        let late = LiveMirror.barFreshMs + 10
        let change = m.apply(database: DatabaseMirrorReading(modelID: "opus", modeID: "plan", effort: .level(0)), now: late)
        XCTAssertTrue(change.contains([.model, .mode, .effort]))
        XCTAssertEqual(m.source(now: late), .database)
    }

    func testCompactVariantKeepsTheKnownModelAndResolvesItsLevel() {
        var m = LiveMirror()
        _ = m.apply(bar: bar("Claude Opus 5.5 High"), catalog: catalog, now: 0)
        _ = m.apply(bar: bar("Low"), catalog: catalog, now: 10)
        XCTAssertEqual(m.modelID, "opus")
        XCTAssertEqual(m.effortLevel, 0)
    }

    func testUnknownModelClearsTheModelButStillTracksTheMode() {
        var m = LiveMirror()
        _ = m.apply(bar: bar("Claude Sonnet 5.5 High"), catalog: catalog, now: 0)
        let change = m.apply(bar: bar("Mystery 9", siblings: ["Ask"]), catalog: catalog, now: 10)
        XCTAssertNil(m.modelID)
        XCTAssertNil(m.effort)
        XCTAssertEqual(m.modeID, "chat")
        XCTAssertTrue(change.contains([.model, .mode]))
    }

    func testAnUnreadableEffortKeepsThePreviousLevelOfTheSameModelOnly() {
        var m = LiveMirror()
        _ = m.apply(bar: bar("Claude Sonnet 5.5 High"), catalog: catalog, now: 0)
        _ = m.apply(bar: bar("Claude Sonnet 5.5 Hi…"), catalog: catalog, now: 10)
        XCTAssertEqual(m.effortLevel, 2)
        _ = m.apply(bar: bar("Claude Opus 5.5 Hi…"), catalog: catalog, now: 20)
        XCTAssertNil(m.effort, "never carry a level across models")
    }

    func testAutoMapsToTheAutoModelWithoutEffort() {
        var m = LiveMirror()
        _ = m.apply(bar: bar("Auto"), catalog: catalog, now: 0)
        XCTAssertEqual(m.modelID, "auto-smart")
        XCTAssertEqual(m.effort, .notApplicable)
    }
}

final class DatabaseMirrorReadingTests: XCTestCase {
    private let four = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"])
    private lazy var catalog = [
        CursorModel(id: "claude-sonnet-5-5", displayName: "Claude Sonnet 5.5", effort: four),
        CursorModel(id: "gemini-4-neon", displayName: "Gemini 4 Neon", effort: nil),
    ]

    func testVariantModelIDsMapToTheCatalogAndTheLevelUsesThatModelsParameter() {
        let r = DatabaseMirrorReading.make(modeID: "plan", modelID: "claude-sonnet-5-5-thinking",
                                           parameters: ["effort": "high"], catalog: catalog)
        XCTAssertEqual(r.modelID, "claude-sonnet-5-5")
        XCTAssertEqual(r.effort, .level(2))
        XCTAssertEqual(r.modeID, "plan")
    }

    func testNoStoredValueIsUnsetAndModelsWithoutAParameterAreNotApplicable() {
        XCTAssertEqual(DatabaseMirrorReading.make(modeID: nil, modelID: "claude-sonnet-5-5", parameters: [:], catalog: catalog).effort, .unset)
        XCTAssertEqual(DatabaseMirrorReading.make(modeID: nil, modelID: "gemini-4-neon", parameters: ["effort": "high"], catalog: catalog).effort, .notApplicable)
    }

    func testAnUnknownModelHasNoEffortGuessedFromAnotherModel() {
        let r = DatabaseMirrorReading.make(modeID: nil, modelID: "mystery", parameters: ["effort": "high"], catalog: catalog)
        XCTAssertEqual(r.modelID, "mystery")
        XCTAssertNil(r.effort)
    }
}
