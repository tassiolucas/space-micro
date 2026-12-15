import XCTest
@testable import SMCore

final class StatusColorsTests: XCTestCase {
    private func manager(_ status: AgentStatus, id: String = "c1") -> SlotManager {
        var s = SlotManager()
        s.toggle(0, with: ResolvedConversation(id: id, title: "t", source: .selectedAgent))
        if status == .planReady { s.applyPlansReady([id]) }
        return s
    }

    func testCalibrationDropsTheWeakChannelsOfGreenAndKeepsPureYellowWithoutBlue() {
        let green = LEDColor.calibrate(0x22C55E)
        XCTAssertLessThan(green & 0xFF, 0x22C55E & 0xFF)
        XCTAssertEqual(LEDColor.calibrate(0xFFFFFF), 0xFFFFFF)
        XCTAssertEqual(LEDColor.calibrate(0x000000), 0)
        XCTAssertEqual(LEDColor.calibrate(AgentStatusColors.yellow) & 0xFF, 0)
        XCTAssertEqual(LEDColor.calibrate(AgentStatusColors.yellow) >> 16, 0xFF)
    }

    func testLightJSONCarriesTheCalibratedColour() {
        let json = DeviceCodec.lights(agents: [LightSpec(rgb: 0x22C55E)])
        XCTAssertFalse(json.contains("\(0x22C55E)"))
    }

    func testRunningIsBlueAndBlinksFast() {
        var s = manager(.idle)
        s.applyPendingQuestions([])
        _ = s.apply(HookEvent(event: "beforeSubmitPrompt", conversationID: "c1", status: nil), focusedID: nil)
        let light = s.lights()[0]
        XCTAssertEqual(light.rgb, 0x3B82F6)
        XCTAssertEqual(light.effect, 4)
        XCTAssertEqual(light.speed, 0.6)
    }

    func testQuestionBlinksYellowAndPlanReadyIsSteadyYellow() {
        var q = manager(.idle)
        q.applyPendingQuestions(["c1"])
        XCTAssertEqual(q.lights()[0].rgb, AgentStatusColors.yellow)
        XCTAssertEqual(q.lights()[0].effect, 4)
        let p = manager(.planReady)
        XCTAssertEqual(p.slots[0].status, .planReady)
        XCTAssertEqual(p.lights()[0].rgb, AgentStatusColors.yellow)
        XCTAssertEqual(p.lights()[0].effect, 1)
    }

    func testPlanReadyClearsWhenThePlanIsGoneAndNeverOverridesARunningAgent() {
        var p = manager(.planReady)
        p.applyPlansReady([])
        XCTAssertEqual(p.slots[0].status, .idle)
        var r = manager(.idle)
        _ = r.apply(HookEvent(event: "beforeSubmitPrompt", conversationID: "c1", status: nil), focusedID: nil)
        r.applyPlansReady(["c1"])
        XCTAssertEqual(r.slots[0].status, .running)
    }

    func testStatusColorsPersistAndOldConfigGetsDefaults() throws {
        var config = SMConfig.default
        config.statusColors[.running] = 0x112233
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(SMConfig.self, from: data).statusColors.running, 0x112233)
        let old = try JSONDecoder().decode(SMConfig.self, from: Data("{}".utf8))
        XCTAssertEqual(old.statusColors, .default)
    }

    func testSeenSlotUsesStatusColorNotPerKeyColor() {
        var profile = Profile.cursorDefault(name: "p")
        profile.keys[0].rgb = 0x06B6D4
        var s = manager(.idle)
        s.focused(0)
        _ = s.apply(HookEvent(event: "stop", conversationID: "c1", status: "completed"), focusedID: "c1")
        XCTAssertEqual(s.slots[0].status, .seen)
        XCTAssertEqual(KeyLights.agentLights(profile: profile, slots: s)[0].rgb, AgentStatusColors.default.seen)
    }
}

final class DoneToSeenTests: XCTestCase {
    func testDoneBlinksSlowlyGreenAndFocusingMakesItSteady() {
        var s = SlotManager()
        s.toggle(0, with: ResolvedConversation(id: "c1", title: "t", source: .selectedAgent))
        _ = s.apply(HookEvent(event: "stop", conversationID: "c1", status: "completed"), focusedID: nil)
        XCTAssertEqual(s.lights()[0].rgb, 0x22C55E)
        XCTAssertEqual(s.lights()[0].effect, 4)
        XCTAssertEqual(s.lights()[0].speed, 0.08)
        s.focused(0)
        XCTAssertEqual(s.lights()[0].rgb, 0x22C55E)
        XCTAssertEqual(s.lights()[0].effect, 1)
    }
}

final class MissedStopTests: XCTestCase {
    private func running() -> SlotManager {
        var s = SlotManager()
        s.toggle(0, with: ResolvedConversation(id: "c1", title: "t", source: .selectedAgent))
        _ = s.apply(HookEvent(event: "beforeSubmitPrompt", conversationID: "c1", status: nil), focusedID: nil)
        return s
    }

    func testCompletedConversationEndsGreenAfterQuietPeriod() {
        var s = running()
        XCTAssertFalse(s.applyCompleted(["c1"], focusedID: nil, now: Date().addingTimeInterval(5)))
        XCTAssertEqual(s.slots[0].status, .running)
        XCTAssertTrue(s.applyCompleted(["c1"], focusedID: nil, now: Date().addingTimeInterval(60)))
        XCTAssertEqual(s.slots[0].status, .done)
    }

    func testFocusedCompletedConversationBecomesSeen() {
        var s = running()
        s.applyCompleted(["c1"], focusedID: "c1", now: Date().addingTimeInterval(60))
        XCTAssertEqual(s.slots[0].status, .seen)
    }

    func testOtherConversationsAreUntouched() {
        var s = running()
        XCTAssertFalse(s.applyCompleted(["other"], focusedID: nil, now: Date().addingTimeInterval(60)))
    }
}

final class RingColorsTests: XCTestCase {
    func testDefaultsCoverModesAndEffortsByName() {
        let c = RingColors.default
        XCTAssertEqual(c.mode("plan"), 0x3B82F6)
        XCTAssertEqual(c.effort("high"), AgentStatusColors.yellow)
        XCTAssertEqual(c.effort("extra-high"), 0xF97316)
        XCTAssertNil(c.effort("turbo"))
    }

    func testPartialConfigKeepsTheOtherDefaults() throws {
        let json = #"{"ringColors":{"modes":{"plan":1},"efforts":{"max":2}}}"#
        let c = try JSONDecoder().decode(SMConfig.self, from: Data(json.utf8)).ringColors
        XCTAssertEqual(c.mode("plan"), 1)
        XCTAssertEqual(c.mode("debug"), 0xEF4444)
        XCTAssertEqual(c.effort("max"), 2)
        XCTAssertEqual(c.effort("low"), 0x3B82F6)
    }
}

final class PerModelEffortTests: XCTestCase {
    func testModelColourOverridesTheDefaultOnlyForThatModel() {
        var c = RingColors.default
        c.setEffort(0x112233, for: "high", model: "opus")
        XCTAssertEqual(c.effort("high", model: "opus"), 0x112233)
        XCTAssertEqual(c.effort("high", model: "gemini"), AgentStatusColors.yellow)
        XCTAssertEqual(c.effort("low", model: "opus"), 0x3B82F6)
        XCTAssertTrue(c.hasModelColors("opus"))
        c.clearEfforts(model: "opus")
        XCTAssertEqual(c.effort("high", model: "opus"), AgentStatusColors.yellow)
    }

    func testModelColoursSurviveARoundTripAndOldConfigHasNone() throws {
        var config = SMConfig.default
        config.ringColors.setEffort(7, for: "max", model: "m")
        let data = try JSONEncoder().encode(config)
        XCTAssertEqual(try JSONDecoder().decode(SMConfig.self, from: data).ringColors.effort("max", model: "m"), 7)
        XCTAssertTrue(try JSONDecoder().decode(SMConfig.self, from: Data("{}".utf8)).ringColors.modelEfforts.isEmpty)
    }

    func testTrackerResetsWhenTwoModelsShareTheParameterIdButNotTheLevels() {
        var t = EffortTracker()
        t.setSupport(.known(EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"])))
        t.observe(parameterValue: "xhigh", now: 0)
        XCTAssertEqual(t.currentValue, "xhigh")
        t.setSupport(.known(EffortParameter(id: "effort", values: ["low", "medium", "high"])))
        XCTAssertNil(t.currentValue)
    }
}
