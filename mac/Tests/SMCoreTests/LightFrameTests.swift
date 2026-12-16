import XCTest
@testable import SMCore

final class LightFrameTests: XCTestCase {
    private let profile = Profile.cursorDefault(name: "p")
    private let conv = ResolvedConversation(id: "c1", title: "t", source: .selectedAgent)

    private func state(slots: SlotManager = SlotManager(), binding: Int? = nil, flash: UInt32? = nil,
                       effort: UInt32? = nil, mode: UInt32? = nil) -> LightState {
        LightState(profile: profile, slots: slots, effortRGB: effort, modeRGB: mode, bindingSlot: binding, ringFlashRGB: flash)
    }

    func testFrameEqualsWhatIsSent() {
        var slots = SlotManager()
        _ = slots.toggle(2, with: conv)
        let s = state(slots: slots, binding: 4, flash: 0x3B82F6, effort: 0xEF4444, mode: 0x22C55E)
        let frame = LightFrameBuilder.frame(s)
        let sent = DeviceCodec.lights(agents: frame.agents, ambient: frame.ring, commands: .off,
                                      keys: frame.commands.map { Optional($0) })
        XCTAssertEqual(DeviceCodec.lights(frame: frame), sent)
        XCTAssertEqual(frame.agents.count, 6)
        XCTAssertEqual(frame.commands.count, 7)
    }

    func testFrameIsPure() {
        XCTAssertEqual(LightFrameBuilder.frame(state()), LightFrameBuilder.frame(state()))
    }

    func testBindChangesThatKeyImmediately() {
        var slots = SlotManager()
        let before = LightFrameBuilder.frame(state(slots: slots))
        XCTAssertNil(before.keyRGB(1))
        _ = slots.toggle(1, with: conv)
        let after = LightFrameBuilder.frame(state(slots: slots))
        XCTAssertEqual(after.keyRGB(1), AgentStatusColors.default.idle)
        XCTAssertEqual(after.agents[1], slots.lights()[1])
        XCTAssertEqual(after.agents[0], before.agents[0])
    }

    func testUnbindTurnsTheKeyOff() {
        var slots = SlotManager()
        _ = slots.toggle(3, with: conv)
        slots.unbind(3)
        let frame = LightFrameBuilder.frame(state(slots: slots))
        XCTAssertEqual(frame.agents[3], .off)
        XCTAssertNil(frame.keyRGB(3))
    }

    func testBindArmedBlinksWhiteOverTheStatusColour() {
        var slots = SlotManager()
        _ = slots.toggle(0, with: conv)
        _ = slots.apply(HookEvent(event: "stop", conversationID: "c1", status: nil), focusedID: nil)   // done: green
        XCTAssertEqual(LightFrameBuilder.frame(state(slots: slots)).keyRGB(0), AgentStatusColors.default.done)
        let armed = LightFrameBuilder.frame(state(slots: slots, binding: 0))
        XCTAssertEqual(armed.agents[0], LightFrameBuilder.bindArmed)
        XCTAssertTrue(armed.agents[0].pulses)
        XCTAssertEqual(armed.keyRGB(0), 0xFFFFFF)
    }

    func testHookStatusChangeUpdatesFrame() {
        var slots = SlotManager()
        _ = slots.toggle(0, with: conv)
        _ = slots.apply(HookEvent(event: "beforeSubmitPrompt", conversationID: "c1", status: nil), focusedID: nil)
        XCTAssertEqual(LightFrameBuilder.frame(state(slots: slots)).keyRGB(0), AgentStatusColors.default.running)
    }

    func testCustomStatusColoursReachTheFrame() {
        var colors = AgentStatusColors.default
        colors.idle = 0x123456
        var slots = SlotManager()
        _ = slots.toggle(0, with: conv)
        let frame = LightFrameBuilder.frame(LightState(profile: profile, slots: slots, statusColors: colors))
        XCTAssertEqual(frame.keyRGB(0), 0x123456)
    }

    func testRingFlashAndCommandKeys() {
        let calm = LightFrameBuilder.frame(state(effort: 0xEF4444, mode: 0x22C55E))
        XCTAssertEqual(calm.ringRGB, 0xEF4444, "the ring always shows the effort colour")
        XCTAssertEqual(LightFrameBuilder.frame(state(mode: 0x22C55E)).ring, .off, "no effort: ring off")
        XCTAssertNotNil(calm.keyRGB(6) ?? calm.keyRGB(7) ?? calm.keyRGB(8) ?? calm.keyRGB(9) ?? calm.keyRGB(10) ?? calm.keyRGB(11) ?? calm.keyRGB(12))
        let flash = LightFrameBuilder.frame(state(flash: 0x3B82F6))
        XCTAssertEqual(flash.ringRGB, 0x3B82F6)
        XCTAssertEqual(flash.ring.brightness, 1.0)
    }

    /// Product rule: the ring shows the effort colour. Only a colour the user picked for the ring wins.
    func testShippedAndMigratedProfilesLetTheEffortColourShow() {
        let legacy = Data(#"{"version":1,"profiles":[{"name":"A","keys":[],"knobPress":{"action":"enter"}}]}"#.utf8)
        let sets = [ProfileSet.default, ProfileStore.load(nil).set, ProfileStore.load(legacy).set]
        for set in sets {
            for p in set.profiles {
                let ring = LightFrameBuilder.frame(LightState(profile: p, slots: SlotManager(), effortRGB: 0xEF4444)).ring
                XCTAssertEqual(ring.rgb, 0xEF4444, "\(p.name): no fixed ring colour unless the user chose one")
            }
        }
        var chosen = profile
        chosen.ringRGB = 0x8B5CF6
        XCTAssertEqual(LightFrameBuilder.frame(LightState(profile: chosen, slots: SlotManager(), effortRGB: 0xEF4444)).ringRGB, 0x8B5CF6)
    }

    func testAgentKeysAlwaysShowTheirStatus() {
        var slots = SlotManager()
        _ = slots.toggle(1, with: conv)
        let frame = LightFrameBuilder.frame(state(slots: slots, effort: 0xEF4444))
        XCTAssertEqual(frame.agents, KeyLights.agentLights(profile: profile, slots: slots))
    }

    func testRingOnlyDifferences() {
        let a = LightFrameBuilder.frame(state(effort: 0x3B82F6))
        let b = a.withRing(LightSpec(rgb: 0xEF4444, brightness: 0.5))
        XCTAssertTrue(b.differsOnlyInRing(from: a))
        XCTAssertFalse(a.differsOnlyInRing(from: a), "identical frames do not differ")
        var c = b
        c.agents[0] = LightSpec(rgb: 0x123456)
        XCTAssertFalse(c.differsOnlyInRing(from: a))
    }

    func testRingOnlyMessageCarriesOnlyTheAmbient() {
        let json = DeviceCodec.ringLights(LightSpec(rgb: 0xFFFFFF, brightness: 0.5))
        XCTAssertTrue(json.contains("\"method\":\"sm.lights\""))
        XCTAssertTrue(json.contains("\"ambient\""))
        XCTAssertFalse(json.contains("\"agents\""))
        XCTAssertFalse(json.contains("\"keys\""))
    }

    func testKeyAccessorBounds() {
        let frame = LightFrame.off
        XCTAssertEqual(frame.key(-1), .off)
        XCTAssertEqual(frame.key(99), .off)
    }

    func testIntensityModel() {
        XCTAssertEqual(LightSpec.off.intensity(at: 1), 0)
        let solid = LightSpec(rgb: 0xFFFFFF, brightness: 0.5, effect: 1)
        XCTAssertEqual(solid.intensity(at: 3.3), 0.5, accuracy: 1e-9)
        XCTAssertFalse(solid.pulses)
        let blink = LightSpec(rgb: 0xFFFFFF, brightness: 1.0, effect: 4, speed: 0.9)
        XCTAssertTrue(blink.pulses)
        XCTAssertEqual(blink.pulsePeriod, 0.6, accuracy: 1e-9)
        XCTAssertEqual(blink.intensity(at: 0), 0.15, accuracy: 1e-9)
        XCTAssertEqual(blink.intensity(at: blink.pulsePeriod / 2), 1.0, accuracy: 1e-9)
    }
}
