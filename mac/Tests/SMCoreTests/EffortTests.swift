import XCTest
@testable import SMCore

final class EffortParameterTests: XCTestCase {
    private let five = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh", "max"])

    func testNextWrapsLikeCursor() {
        XCTAssertEqual(five.next(after: "low"), "medium")
        XCTAssertEqual(five.next(after: "max"), "low")
    }

    func testNextFromUnknownGoesToTheFirstValue() {
        XCTAssertEqual(five.next(after: nil), "low")
        XCTAssertEqual(five.next(after: "weird"), "low")
    }

    func testParseTakesTheHotkeyCycleableEnum() throws {
        let json = """
        {"name":"grok-4.7","parameterDefinitions":[
          {"id":"context","parameterType":{"enumParameter":{"values":[{"value":"256k"},{"value":"500k"}]}}},
          {"id":"reasoning_effort","isCycleableByHotkey":true,
           "parameterType":{"enumParameter":{"values":[{"value":"low"},{"value":"medium"},{"value":"high"},{"value":"xhigh"}]}}},
          {"id":"fast","parameterType":{"booleanParameter":{"values":[{"value":"false"},{"value":"true"}]}}}]}
        """
        let entry = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(EffortParameter.parse(modelEntry: entry),
                       EffortParameter(id: "reasoning_effort", values: ["low", "medium", "high", "xhigh"]))
    }

    func testParseIgnoresValuesBlockedByTheAdminAllowlist() throws {
        let json = """
        {"parameterDefinitions":[{"id":"effort","isCycleableByHotkey":true,
          "parameterType":{"enumParameter":{"values":[{"value":"low"},{"value":"medium"},{"value":"high"},
            {"value":"xhigh","blockedByAdminAllowlist":true},{"value":"max","blockedByAdminAllowlist":true}]}}}]}
        """
        let entry = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(EffortParameter.parse(modelEntry: entry), EffortParameter(id: "effort", values: ["low", "medium", "high"]))
    }

    func testParseBooleanCycleableAndSingleValueIgnored() throws {
        let boolean = """
        {"parameterDefinitions":[{"id":"thinking","isCycleableByHotkey":true,
          "parameterType":{"booleanParameter":{"values":[{"value":"false"},{"value":"true"}]}}}]}
        """
        let single = """
        {"parameterDefinitions":[{"id":"context","isCycleableByHotkey":true,
          "parameterType":{"enumParameter":{"values":[{"value":"200k"}]}}}]}
        """
        let b = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(boolean.utf8)) as? [String: Any])
        let s = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(single.utf8)) as? [String: Any])
        XCTAssertEqual(EffortParameter.parse(modelEntry: b), EffortParameter(id: "thinking", values: ["false", "true"]))
        XCTAssertNil(EffortParameter.parse(modelEntry: s))
        XCTAssertNil(EffortParameter.parse(modelEntry: ["name": "auto"]))
    }

    func testCatalogCarriesTheEffortParameter() throws {
        let json = """
        {"aiSettings":{"modelOverrideEnabled":["m"]},
         "availableDefaultModels2":[{"name":"m","clientDisplayName":"M","parameterDefinitions":[
           {"id":"effort","isCycleableByHotkey":true,
            "parameterType":{"enumParameter":{"values":[{"value":"low"},{"value":"high"}]}}}]}]}
        """
        let settings = try XCTUnwrap(CursorModelSettings.parse(Data(json.utf8)))
        XCTAssertEqual(settings.catalog.first?.effort, EffortParameter(id: "effort", values: ["low", "high"]))
        XCTAssertEqual(settings.model(matching: "m-thinking")?.id, "m")
    }

    func testLabelsArePortuguese() {
        XCTAssertEqual(EffortParameter.label(for: "xhigh"), "Extra alto")
        XCTAssertEqual(EffortParameter.label(for: "low"), "Baixo")
        XCTAssertEqual(EffortParameter.label(for: "turbo"), "Turbo")
    }

    func testParameterValuesParse() {
        let values = ModelParameterValues.parse(#"[{"id":"context","value":"256k"},{"id":"reasoning_effort","value":"high"}]"#)
        XCTAssertEqual(values, ["context": "256k", "reasoning_effort": "high"])
        XCTAssertTrue(ModelParameterValues.parse(nil).isEmpty)
        XCTAssertTrue(ModelParameterValues.parse("not json").isEmpty)
    }
}

final class EffortRampTests: XCTestCase {
    func testEndpointsAreBlueAndRed() {
        XCTAssertEqual(EffortRamp.color(index: 0, count: 5), 0x3B82F6)
        XCTAssertEqual(EffortRamp.color(index: 4, count: 5), 0xEF4444)
    }

    func testFiveLevelsHitEveryStop() {
        let colors = (0..<5).map { EffortRamp.color(index: $0, count: 5) }
        XCTAssertEqual(colors, EffortRamp.stops)
    }

    func testTwoLevelsAreBlueThenRed() {
        XCTAssertEqual(EffortRamp.color(index: 0, count: 2), 0x3B82F6)
        XCTAssertEqual(EffortRamp.color(index: 1, count: 2), 0xEF4444)
    }

    func testSingleLevelAndOutOfRangeAreClamped() {
        XCTAssertEqual(EffortRamp.color(index: 0, count: 1), 0x3B82F6)
        XCTAssertEqual(EffortRamp.color(index: 9, count: 3), 0xEF4444)
        XCTAssertEqual(EffortRamp.color(index: -2, count: 3), 0x3B82F6)
    }

    func testMiddleOfThreeIsYellow() {
        XCTAssertEqual(EffortRamp.color(index: 1, count: 3), EffortRamp.stops[2])
    }
}

final class OptimisticValueTests: XCTestCase {
    func testDatabaseReadingMatchingThePreChangeValueIsIgnoredWithinTheHold() {
        var v = OptimisticValue<String>("medium")
        v.setLocal("high", now: 0)
        XCTAssertFalse(v.observe("medium", now: 1000))
        XCTAssertEqual(v.value, "high")
    }

    func testHoldExpires() {
        var v = OptimisticValue<String>("medium")
        v.setLocal("high", now: 0)
        XCTAssertTrue(v.observe("medium", now: OptimisticValue<String>.holdMs + 1))
        XCTAssertEqual(v.value, "medium")
    }

    func testReadingEqualToTheLocalValueClearsTheHold() {
        var v = OptimisticValue<String>("medium")
        v.setLocal("high", now: 0)
        XCTAssertFalse(v.observe("high", now: 100))
        XCTAssertTrue(v.observe("low", now: 200))   // a real external change is adopted at once
    }

    func testBurstOfLocalChangesIgnoresEveryIntermediateValue() {
        var v = OptimisticValue<String>("a")
        v.setLocal("b", now: 0)
        v.setLocal("c", now: 150)
        XCTAssertFalse(v.observe("a", now: 400))
        XCTAssertFalse(v.observe("b", now: 500))
        XCTAssertEqual(v.value, "c")
        XCTAssertFalse(v.observe("c", now: 600))
    }

    func testUnknownNextValueKeepsTheCurrentOneUntilTheDatabaseChanges() {
        var v = OptimisticValue<String>("agent")
        v.setLocal(nil, now: 0)
        XCTAssertFalse(v.observe("agent", now: 300))
        XCTAssertTrue(v.observe("plan", now: 700))
        XCTAssertEqual(v.value, "plan")
    }

    func testNilReadingIsIgnoredAndResetForgets() {
        var v = OptimisticValue<Int>(1)
        XCTAssertFalse(v.observe(nil, now: 0))
        XCTAssertEqual(v.value, 1)
        v.reset()
        XCTAssertNil(v.value)
        XCTAssertTrue(v.observe(4, now: 0))
    }
}

final class EffortTrackerTests: XCTestCase {
    private let param = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh", "max"])

    private func known(at index: Int) -> EffortTracker {
        var t = EffortTracker()
        t.setSupport(.known(param))
        _ = t.controller.observe(index, now: 1000)
        return t
    }

    func testKnownParameterShowsTheLevelAndColours() {
        var t = EffortTracker()
        t.setSupport(.known(param))
        XCTAssertNil(t.rgb)
        _ = t.controller.observe(1, now: 1000)
        XCTAssertEqual(t.levelIndex, 1)
        XCTAssertEqual(t.levelCount, 5)
        XCTAssertEqual(t.currentValue, "medium")
        XCTAssertEqual(t.rgb, EffortRamp.stops[1])
        XCTAssertEqual(t.summary, "Médio (2/5)")
    }

    func testTheKnobTargetIsWhatIsShownWhileTurning() {
        var t = known(at: 1)
        XCTAssertEqual(t.controller.detent(1, now: 2000), .moved(2))
        XCTAssertEqual(t.currentValue, "high")
        XCTAssertEqual(t.summary, "Alto (3/5)")
    }

    func testUnsupportedModelShowsNothing() {
        var t = EffortTracker()
        t.setSupport(.unsupported)
        XCTAssertNil(t.rgb)
        XCTAssertNil(t.levelCount)
        XCTAssertNil(t.summary)
        XCTAssertEqual(t.controller.detent(1, now: 0), .unsupported)
    }

    func testFallbackCounterStartsUnsetAndHasFourLevels() {
        var t = EffortTracker()
        XCTAssertEqual(t.support, .unknown)
        XCTAssertNil(t.levelIndex)
        XCTAssertEqual(t.levelCount, 4)
        XCTAssertEqual(t.controller.detent(1, now: 0), .moved(0))
        XCTAssertEqual(t.rgb, EffortRamp.color(index: 0, count: 4))
        XCTAssertEqual(t.summary, "Nível 1/4")
    }

    func testSwitchingToAnotherParameterDropsTheLevel() {
        var t = known(at: 4)
        t.setSupport(.known(EffortParameter(id: "reasoning", values: ["low", "high"])))
        XCTAssertNil(t.levelIndex)
        XCTAssertEqual(t.controller.levels, 2)
    }

    func testReSyncingTheSameParameterKeepsTheLevel() {
        var t = known(at: 4)
        t.setSupport(.known(param))
        XCTAssertEqual(t.levelIndex, 4)
    }

    func testForgetLevelKeepsTheLevelCount() {
        var t = known(at: 2)
        t.forgetLevel()
        XCTAssertNil(t.levelIndex)
        XCTAssertEqual(t.controller.levels, 5)
    }
}
