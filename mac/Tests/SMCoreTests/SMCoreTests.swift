import XCTest
@testable import SMCore

final class FramingTests: XCTestCase {
    func testRoundTripLongMessage() {
        let json = String(repeating: "{\"a\":\"0123456789\"}", count: 1).replacingOccurrences(of: "0123456789", with: String(repeating: "x", count: 200))
        let reports = Wire.fragments(json)
        XCTAssertEqual(reports.count, 4)  // 222 bytes + "\n" em pedaços de 61
        XCTAssertTrue(reports.allSatisfy { $0.count == 63 && $0[0] == 2 })
        var d = Deframer()
        var out: [String] = []
        for r in reports { out += d.feed(r) }
        XCTAssertEqual(out, [json])
    }
    func testAcceptsReportIDPrefixAndRejectsGarbage() {
        var d = Deframer()
        let r = Wire.fragments("{\"x\":1}")[0]
        XCTAssertEqual(d.feed([6] + r), ["{\"x\":1}"])
        XCTAssertEqual(d.feed([9, 9, 9]), [])
        XCTAssertEqual(d.errors, 1)
    }
}

final class CodecTests: XCTestCase {
    func testDecodeInputs() {
        XCTAssertEqual(DeviceCodec.decode(#"{"method":"sm.in","params":{"t":"key","i":3,"d":1}}"#), .input(.key(index: 3, down: true)))
        XCTAssertEqual(DeviceCodec.decode(#"{"method":"sm.in","params":{"t":"enc","v":-2}}"#), .input(.encoder(clockwiseSteps: -2)))
        XCTAssertEqual(DeviceCodec.decode(#"{"method":"sm.in","params":{"t":"joy","dir":"left","d":0}}"#), .input(.joystick(.left, down: false)))
        if case .reply(let id, let result, nil) = DeviceCodec.decode(#"{"id":7,"result":{"firmware":"0.1","battery":80}}"#) {
            XCTAssertEqual(id, 7)
            XCTAssertEqual(result?["firmware"]?.string, "0.1")
            XCTAssertEqual(result?["battery"]?.number, 80)
        } else { XCTFail() }
    }
    func testEncodeLights() {
        let s = DeviceCodec.lights(agents: [LightSpec(rgb: 0xFF0000), nil])
        XCTAssertTrue(s.contains("\"method\":\"sm.lights\""))
        XCTAssertTrue(s.contains("16711680"))
        XCTAssertTrue(s.contains("null"))
    }
}

final class ConfigTests: XCTestCase {
    func testShortcutParsing() {
        let s = Shortcut("cmd+opt+/")!
        XCTAssertEqual(s.modifiers, [.cmd, .opt]); XCTAssertEqual(s.key, "/")
        XCTAssertEqual(Shortcut("Shift+Tab")?.key, "tab")
        XCTAssertEqual(Shortcut("cmd++")?.key, "+")
        XCTAssertNil(Shortcut("cmd+"))
    }
    func testRoundTripAndPartialConfig() throws {
        let data = try JSONEncoder().encode(SMConfig.default)
        XCTAssertEqual(try JSONDecoder().decode(SMConfig.self, from: data), .default)
        let partial = try JSONDecoder().decode(SMConfig.self, from: Data(#"{"longPressMs":800,"knobPress":{"shortcut":"cmd+return"}}"#.utf8))
        XCTAssertEqual(partial.longPressMs, 800)
        XCTAssertEqual(partial.knobPress, .shortcut("cmd+return"))
        XCTAssertEqual(partial.models, SMConfig.default.models)
    }
}

final class InterpreterTests: XCTestCase {
    func testTapVsLongPress() {
        var it = InputInterpreter(longPressMs: 600)
        XCTAssertEqual(it.handle(.key(index: 2, down: true), now: 0), [])
        XCTAssertEqual(it.handle(.key(index: 2, down: false), now: 200), [.focusSlot(2)])
        _ = it.handle(.key(index: 2, down: true), now: 1000)
        XCTAssertEqual(it.tick(now: 1300), [])
        XCTAssertEqual(it.tick(now: 1650), [.longPressArmed(2)])
        XCTAssertEqual(it.tick(now: 1700), [])
        XCTAssertEqual(it.handle(.key(index: 2, down: false), now: 1700), [.bindSlot(2)])
    }
    func testCommandsKnobAndJoystick() {
        var it = InputInterpreter(invertEncoder: true)
        XCTAssertEqual(it.handle(.key(index: 7, down: true), now: 0), [.command(1)])
        XCTAssertEqual(it.handle(.encoder(clockwiseSteps: 1), now: 0), [.modelStep(-1)])
        XCTAssertEqual(it.handle(.knob(down: true), now: 0), [.knobPress])
        XCTAssertEqual(it.handle(.joystick(.up, down: true), now: 0), [.joystick(.up)])
        XCTAssertEqual(it.handle(.joystick(.center, down: false), now: 0), [.joystickReleased])
    }
    func testModelSelectorDebounce() {
        var m = ModelSelector(count: 3, delayMs: 400)
        XCTAssertEqual(m.step(1, now: 0), 1)
        XCTAssertEqual(m.step(5, now: 100), 2)  // para no fim
        XCTAssertNil(m.due(now: 300))
        XCTAssertEqual(m.due(now: 600), 2)
        XCTAssertNil(m.due(now: 2000))
    }
    func testJoystickRepeat() {
        var r = JoystickRepeater(repeatMs: 100)
        XCTAssertEqual(r.press(.down, now: 0), .down)
        XCTAssertNil(r.tick(now: 200))
        XCTAssertEqual(r.tick(now: 360), .down)
        XCTAssertNil(r.tick(now: 400))
        XCTAssertEqual(r.tick(now: 470), .down)
        r.release()
        XCTAssertNil(r.tick(now: 1000))
    }
}
