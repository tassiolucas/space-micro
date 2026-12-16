import XCTest
@testable import SMCore

final class EffortBarTests: XCTestCase {
    private func lit(_ lights: [LightSpec]) -> [UInt32?] { lights.map { $0.isLit ? $0.rgb : nil } }

    func testEveryLevelOfAFiveLevelModel() {
        let count = 5
        for level in 0..<count {
            let bar = EffortBar.lights(level: level, count: count)
            XCTAssertEqual(bar.count, 6)
            for k in 0..<6 {
                if k <= level {
                    XCTAssertEqual(bar[k].rgb, EffortRamp.color(index: k, count: count), "level \(level) key \(k)")
                    XCTAssertTrue(bar[k].isLit)
                } else {
                    XCTAssertEqual(bar[k], .off, "level \(level) key \(k)")
                }
            }
        }
    }

    func testFewerLevelsUseFewerKeys() {
        XCTAssertEqual(EffortBar.keysUsed(levelCount: 3), 3)
        let top = lit(EffortBar.lights(level: 2, count: 3))
        XCTAssertEqual(top, [EffortRamp.color(index: 0, count: 3), EffortRamp.color(index: 1, count: 3),
                             EffortRamp.color(index: 2, count: 3), nil, nil, nil])
    }

    func testSixLevelsFillTheRow() {
        XCTAssertEqual(lit(EffortBar.lights(level: 5, count: 6)).compactMap { $0 }.count, 6)
        XCTAssertEqual(EffortBar.lights(level: 5, count: 6)[5].rgb, EffortRamp.stops.last)
    }

    func testMoreThanSixLevelsAreScaledOntoTheSixKeys() {
        // 8 levels: 0->K1 ... 7->K6, linear and rounded.
        XCTAssertEqual((0..<8).map { EffortBar.key(forLevel: $0, count: 8) }, [0, 1, 1, 2, 3, 4, 4, 5])
        XCTAssertEqual(EffortBar.key(forLevel: 7, count: 8), 5)
        XCTAssertEqual((0..<6).map { EffortBar.level(forKey: $0, count: 8) }, [0, 1, 3, 4, 6, 7])
        let bar = EffortBar.lights(level: 7, count: 8)
        XCTAssertEqual(bar[5].rgb, EffortRamp.color(index: 7, count: 8))
        XCTAssertEqual(bar[2].rgb, EffortRamp.color(index: 3, count: 8))
        XCTAssertNil(EffortBar.key(forLevel: 8, count: 8))
    }

    func testConfiguredColoursWin() {
        let bar = EffortBar.lights(level: 1, count: 3, colors: [0x111111, 0x222222, 0x333333])
        XCTAssertEqual(lit(bar), [0x111111, 0x222222, nil, nil, nil, nil])
    }

    func testTheSelectedKeyBlinksOff() {
        let bar = EffortBar.lights(level: 2, count: 5, selectedOn: false)
        XCTAssertTrue(bar[1].isLit)
        XCTAssertEqual(bar[2], .off)
    }

    func testOutOfRangeLevelIsClamped() {
        XCTAssertEqual(EffortBar.lights(level: 9, count: 4), EffortBar.lights(level: 3, count: 4))
        XCTAssertEqual(EffortBar.lights(level: 0, count: 0), Array(repeating: .off, count: 6))
    }

    func testDescribe() {
        let text = EffortBar.describe(EffortBar.lights(level: 1, count: 4), selected: 1)
        XCTAssertTrue(text.hasPrefix(EffortTrace.hex6(EffortRamp.color(index: 0, count: 4)) + " *"))
        XCTAssertTrue(text.hasSuffix("------ ------ ------ ------"))
    }
}

final class EffortBarSessionTests: XCTestCase {
    func testSelectShowsTheBarAtOnceWithTheSelectedKeyLit() {
        var s = EffortBarSession()
        XCTAssertNil(s.lights(now: 0))
        s.select(level: 2, count: 5, now: 1000)
        XCTAssertEqual(s.phase, .selecting)
        XCTAssertEqual(s.lights(now: 1000), EffortBar.lights(level: 2, count: 5))
    }

    func testTheSelectedKeyBlinksAtAboutFourHertz() {
        var s = EffortBarSession()
        s.select(level: 1, count: 4, now: 0)
        XCTAssertTrue(s.selectedOn(now: 0))
        XCTAssertTrue(s.selectedOn(now: 124))
        XCTAssertFalse(s.selectedOn(now: 125))
        XCTAssertTrue(s.selectedOn(now: 250))
        // A new detent restarts the phase: the new key is lit at once.
        s.select(level: 2, count: 4, now: 130)
        XCTAssertTrue(s.selectedOn(now: 130))
    }

    func testCommitsWhenTheKnobRestsThenHoldsThenEnds() {
        var s = EffortBarSession()
        s.select(level: 3, count: 5, now: 0)
        XCTAssertNil(s.advance(now: EffortController.coalesceMs - 1))
        XCTAssertEqual(s.advance(now: EffortController.coalesceMs), .committed(level: 3))
        XCTAssertEqual(s.phase, .holding)
        XCTAssertTrue(s.selectedOn(now: EffortController.coalesceMs + 125))   // steady while holding
        XCTAssertNil(s.advance(now: EffortController.coalesceMs + EffortBar.holdMs - 1))
        XCTAssertEqual(s.advance(now: EffortController.coalesceMs + EffortBar.holdMs), .ended)
        XCTAssertEqual(s.phase, .idle)
        XCTAssertNil(s.lights(now: 5000))
    }

    func testADetentWhileHoldingSelectsAgain() {
        var s = EffortBarSession()
        s.select(level: 1, count: 5, now: 0)
        _ = s.advance(now: 100)
        s.select(level: 2, count: 5, now: 300)
        XCTAssertEqual(s.phase, .selecting)
        XCTAssertNil(s.advance(now: 310))
    }

    func testCancel() {
        var s = EffortBarSession()
        s.select(level: 1, count: 5, now: 0)
        s.cancel()
        XCTAssertFalse(s.isActive)
        XCTAssertNil(s.advance(now: 10_000))
    }

    func testTheFrameUsesTheBarInsteadOfTheAgentLights() {
        var slots = SlotManager()
        _ = slots.toggle(0, with: ResolvedConversation(id: "c1", title: "t", source: .selectedAgent))
        let bar = EffortBar.lights(level: 2, count: 5)
        let state = LightState(profile: .cursorDefault(name: "p"), slots: slots, effortBar: bar)
        XCTAssertEqual(LightFrameBuilder.frame(state).agents, bar)
        let normal = LightState(profile: .cursorDefault(name: "p"), slots: slots)
        XCTAssertEqual(LightFrameBuilder.frame(normal).agents, slots.lights())
    }

    func testTheSingleLightLookupShowsTheBar() {
        let bar = EffortBar.lights(level: 3, count: 6)
        let frame = LightFrameBuilder.frame(LightState(profile: .cursorDefault(name: "p"), slots: SlotManager(), effortBar: bar))
        for k in 0..<EffortBar.keyCount { XCTAssertEqual(frame.light(for: .key(k)), bar[k]) }
    }
}
