import XCTest
@testable import SMCore

final class RingTransitionTests: XCTestCase {
    private let blue = LightSpec(rgb: 0x0000FF, brightness: 0.75)
    private let red = LightSpec(rgb: 0xFF0000, brightness: 0.75)

    func testMixIsChannelWise() {
        XCTAssertEqual(ColorBlend.mix(0x000000, 0xFFFFFF, t: 0), 0x000000)
        XCTAssertEqual(ColorBlend.mix(0x000000, 0xFFFFFF, t: 1), 0xFFFFFF)
        XCTAssertEqual(ColorBlend.mix(0x0000FF, 0xFF0000, t: 0.5), 0x800080)
        XCTAssertEqual(ColorBlend.mix(0x102030, 0x102030, t: 0.3), 0x102030)
        XCTAssertEqual(ColorBlend.mix(0x000000, 0xFFFFFF, t: 7), 0xFFFFFF, "clamped")
    }

    func testEaseIsMonotonicAndPinnedAtTheEnds() {
        XCTAssertEqual(ColorBlend.ease(0), 0)
        XCTAssertEqual(ColorBlend.ease(1), 1)
        XCTAssertEqual(ColorBlend.ease(0.5), 0.5, accuracy: 1e-9)
        var last = -1.0
        for i in 0...20 {
            let v = ColorBlend.ease(Double(i) / 20)
            XCTAssertGreaterThanOrEqual(v, last)
            last = v
        }
    }

    func testFadingFromOffKeepsTheTargetColourAndRaisesTheBrightness() {
        let half = ColorBlend.mix(.off, blue, t: 0.5)
        XCTAssertEqual(half.rgb, 0x0000FF)
        XCTAssertEqual(half.brightness, 0.375, accuracy: 1e-9)
        let out = ColorBlend.mix(blue, .off, t: 0.5)
        XCTAssertEqual(out.rgb, 0x0000FF)
        XCTAssertEqual(out.brightness, 0.375, accuracy: 1e-9)
        XCTAssertEqual(ColorBlend.mix(blue, .off, t: 1), .off)
    }

    func testNonSolidEffectsSwitchAtTheEnd() {
        let breathing = LightSpec(rgb: 0xFFFFFF, brightness: 1, effect: 4)
        XCTAssertEqual(ColorBlend.mix(blue, breathing, t: 0.5), blue)
        XCTAssertEqual(ColorBlend.mix(blue, breathing, t: 1), breathing)
    }

    func testTransitionRunsForItsDurationAndEndsOnTheTarget() {
        var r = RingTransition(blue)
        XCTAssertEqual(r.light(at: 0), blue)
        r.retarget(red, now: 1000)
        XCTAssertEqual(r.light(at: 1000), blue)
        XCTAssertTrue(r.isAnimating(at: 1100))
        let mid = r.light(at: 1000 + RingTransition.durationMs / 2)
        XCTAssertNotEqual(mid.rgb, blue.rgb)
        XCTAssertNotEqual(mid.rgb, red.rgb)
        XCTAssertEqual(r.light(at: 1000 + RingTransition.durationMs), red)
        XCTAssertFalse(r.isAnimating(at: 1000 + RingTransition.durationMs))
    }

    func testFramesAreQuantisedToAtMostThirtyPerSecond() {
        var r = RingTransition(blue)
        r.retarget(red, now: 0)
        var distinct = Set<UInt32>()
        var last: LightSpec?
        var changes = 0
        for t in stride(from: Int64(0), through: RingTransition.durationMs, by: 1) {
            let l = r.light(at: t)
            if l != last { changes += 1; last = l }
            distinct.insert(l.rgb)
        }
        let maxFrames = Int(RingTransition.durationMs / RingTransition.frameMs) + 2
        XCTAssertLessThanOrEqual(changes, maxFrames)
        XCTAssertGreaterThan(distinct.count, 3, "it is a gradual change, not a jump")
        XCTAssertLessThanOrEqual(RingTransition.frameMs, 34, "≤ 30 fps")
    }

    func testARetargetMidTransitionStartsFromTheShownColour() {
        var r = RingTransition(blue)
        r.retarget(red, now: 0)
        let shown = r.light(at: 150)
        let green = LightSpec(rgb: 0x00FF00, brightness: 0.75)
        r.retarget(green, now: 150)
        XCTAssertEqual(r.light(at: 150), shown, "no jump at the retarget")
        XCTAssertEqual(r.from, shown)
        XCTAssertEqual(r.light(at: 150 + RingTransition.durationMs), green)
    }

    func testTheSameTargetDoesNotRestart() {
        var r = RingTransition(blue)
        r.retarget(red, now: 0)
        r.retarget(red, now: 200)
        XCTAssertEqual(r.startedAt, 0)
    }

    func testSnapSkipsTheTransition() {
        var r = RingTransition(blue)
        r.retarget(red, now: 0)
        r.snap(blue)
        XCTAssertEqual(r.light(at: 10), blue)
        XCTAssertFalse(r.isAnimating(at: 10))
    }
}
