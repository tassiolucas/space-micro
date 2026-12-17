import XCTest
@testable import SMCore

/// Field bug (16/12/2026): the ring stayed on one colour while the effort changed. The ring must show the
/// colour of the current level for every level, from the default palette, a per-model palette and after
/// loading an old profiles.json.
final class RingEffortColourTests: XCTestCase {
    private let param = EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"])

    private func tracker(observed level: Int) -> EffortTracker {
        var t = EffortTracker()
        t.setSupport(.known(param))
        _ = t.controller.observe(level, now: 1000)
        return t
    }

    private func ring(_ tracker: EffortTracker, colors: RingColors = .default, model: String? = nil,
                      profile: Profile = .cursorDefault(name: "p")) -> UInt32? {
        let rgb = colors.effortRGB(of: tracker, model: model)
        return LightFrameBuilder.frame(LightState(profile: profile, slots: SlotManager(), effortRGB: rgb)).ringRGB
    }

    func testEveryObservedLevelShowsItsDefaultColour() {
        for (i, value) in param.values.enumerated() {
            XCTAssertEqual(ring(tracker(observed: i)), RingColors.defaultEfforts[value], value)
        }
        let colours = Set((0..<param.values.count).compactMap { ring(tracker(observed: $0)) })
        XCTAssertEqual(colours.count, param.values.count, "each level has its own colour")
    }

    func testKnobTargetWinsDuringASession() {
        var t = tracker(observed: 0)
        t.authority.knobTick(target: 3, now: 2000)
        XCTAssertEqual(ring(t), RingColors.defaultEfforts["xhigh"])
        t.authority.cancel()
        XCTAssertEqual(ring(t), RingColors.defaultEfforts["low"], "after the session: the observed level")
    }

    func testPerModelColoursApplyOnlyToThatModel() {
        var colors = RingColors.default
        colors.setEffort(0x123456, for: "medium", model: "opus")
        XCTAssertEqual(ring(tracker(observed: 1), colors: colors, model: "opus"), 0x123456)
        XCTAssertEqual(ring(tracker(observed: 2), colors: colors, model: "opus"), RingColors.defaultEfforts["high"])
        XCTAssertEqual(ring(tracker(observed: 1), colors: colors, model: "sonnet"), RingColors.defaultEfforts["medium"])
    }

    func testUnknownValueFallsBackToTheRamp() {
        var t = EffortTracker()
        t.setSupport(.known(EffortParameter(id: "effort", values: ["tiny", "huge"])))
        _ = t.controller.observe(1, now: 1000)
        XCTAssertEqual(ring(t), EffortRamp.color(index: 1, count: 2))
    }

    func testMigratedProfilesFileWithAWhiteRingStillShowsEveryEffortColour() {
        let profile = #"{"name":"A","keys":[],"knobPress":{"action":"enter"},"ringRGB":16777215}"#
        let json = #"{"version":5,"profiles":[\#(profile),\#(profile),\#(profile)]}"#
        let loaded = ProfileStore.load(Data(json.utf8)).set
        for p in loaded.profiles {
            for (i, value) in param.values.enumerated() {
                XCTAssertEqual(ring(tracker(observed: i), profile: p), RingColors.defaultEfforts[value], "\(p.name) \(value)")
            }
        }
    }
}
