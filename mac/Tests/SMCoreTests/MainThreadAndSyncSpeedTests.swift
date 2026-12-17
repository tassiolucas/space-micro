import XCTest
@testable import SMCore

final class DeviceOutboxTests: XCTestCase {
    private let full1 = DeviceCodec.lights(agents: [nil], ambient: LightSpec(rgb: 0x111111), commands: .off)
    private let full2 = DeviceCodec.lights(agents: [nil], ambient: LightSpec(rgb: 0x222222), commands: .off)
    private let ring1 = DeviceCodec.ringLights(LightSpec(rgb: 0x0000FF))
    private let ring2 = DeviceCodec.ringLights(LightSpec(rgb: 0x00FF00))
    private let hello = DeviceCodec.hello(id: 1, appVersion: "0.1.0")
    private let beep = DeviceCodec.beep(hz: 400, ms: 60)

    func testKindsAreRecognised() {
        XCTAssertEqual(OutboundKind.of(full1), .fullLights)
        XCTAssertEqual(OutboundKind.of(ring1), .ringLights)
        XCTAssertEqual(OutboundKind.of(hello), .ordered)
        XCTAssertEqual(OutboundKind.of("not json"), .ordered)
        XCTAssertEqual(OutboundKind.of(#"{"method":"sm.lights"}"#), .ordered)
    }

    func testANewerRingStepReplacesThePendingOne() {
        var box = DeviceOutbox()
        box.enqueue(ring1)
        box.enqueue(ring2)
        XCTAssertEqual(box.count, 1)
        XCTAssertEqual(box.pop(), ring2)
        XCTAssertEqual(box.coalesced, 1)
    }

    func testAFullFrameMakesEveryPendingLightMessageObsoleteButKeepsOrderedOnes() {
        var box = DeviceOutbox()
        box.enqueue(full1)
        box.enqueue(hello)
        box.enqueue(ring1)
        box.enqueue(full2)
        XCTAssertEqual(box.pending.map(\.json), [hello, full2])
        XCTAssertEqual(box.coalesced, 2)
    }

    func testARingStepAfterAFullFrameKeepsTheFrame() {
        var box = DeviceOutbox()
        box.enqueue(full1)
        box.enqueue(ring1)
        box.enqueue(ring2)
        XCTAssertEqual(box.pending.map(\.json), [full1, ring2])
    }

    func testOrderedMessagesAreNeverCoalescedAndKeepTheirOrder() {
        var box = DeviceOutbox()
        box.enqueue(hello)
        box.enqueue(beep)
        box.enqueue(hello)
        XCTAssertEqual(box.pending.map(\.json), [hello, beep, hello])
        XCTAssertEqual(box.coalesced, 0)
    }

    func testTheQueueIsBounded() {
        var box = DeviceOutbox(capacity: 3)
        for _ in 0..<5 { box.enqueue(beep) }
        XCTAssertEqual(box.count, 3)
        XCTAssertEqual(box.coalesced, 2)
        box.removeAll()
        XCTAssertTrue(box.isEmpty)
        XCTAssertNil(box.pop())
    }
}

final class SectionTimingsTests: XCTestCase {
    func testTheWorstDurationInTheWindowIsKept() {
        var t = SectionTimings(windowMs: 1000)
        t.record("hid", ms: 300, now: 0)
        t.record("hid", ms: 2, now: 500)
        XCTAssertEqual(t.maxMs("hid", now: 900), 300)
        XCTAssertEqual(t.maxMs("hid", now: 1200), 2, "the 300 ms sample left the window")
        XCTAssertEqual(t.totalMs("hid", now: 900), 302)
        XCTAssertEqual(t.maxMs("missing", now: 0), 0)
    }

    func testTheSummaryListsTheSlowestFirstAndSkipsTrivialOnes() {
        var t = SectionTimings()
        t.record("log", ms: 4, now: 10)
        t.record("hid", ms: 312.4, now: 10)
        t.record("ide", ms: 0.1, now: 10)
        t.record("panel", ms: 12.6, now: 10)
        XCTAssertEqual(t.summary(now: 20), "hid 312 · panel 13 · log 4.0")
        XCTAssertEqual(t.summary(now: 20, limit: 1), "hid 312")
        XCTAssertEqual(SectionTimings().summary(now: 0), "-")
    }

    func testSamplesPerSectionAreBounded() {
        var t = SectionTimings(windowMs: 1_000_000)
        for i in 0..<200 { t.record("x", ms: Double(i), now: Int64(i)) }
        XCTAssertEqual(t.samples["x"]?.count, SectionTimings.maxSamplesPerSection)
        XCTAssertEqual(t.maxMs("x", now: 200), 199)
    }

    func testNegativeDurationsAreClampedToZero() {
        var t = SectionTimings()
        t.record("x", ms: -5, now: 0)
        XCTAssertEqual(t.maxMs("x", now: 1), 0)
    }
}

final class PickerRowMatchTests: XCTestCase {
    private let effort = EffortParameter(id: "reasoning_effort", values: ["low", "medium", "high", "xhigh"], title: "Effort")

    func testValueRowsAreFoundInAnyFieldAndNestedInGroups() {
        let nodes = [
            PickerNode(role: "AXMenu", description: "Claude Sonnet 5.5 parameters"),
            PickerNode(role: "AXGroup", depth: 1, parent: 0),
            PickerNode(role: "AXMenuItem", subrole: "AXMenuItemRadio", title: "Low", depth: 2, parent: 1),
            PickerNode(role: "AXMenuItem", description: "Medium", depth: 2, parent: 1),
            PickerNode(role: "AXMenuItem", texts: ["Extra", "High"], depth: 2, parent: 1),
            PickerNode(role: "AXRadioButton", value: "High", depth: 2, parent: 1),
        ]
        XCTAssertEqual(PickerRowMatch.valueRow(in: nodes, parameter: effort, index: 0), 2)
        XCTAssertEqual(PickerRowMatch.valueRow(in: nodes, parameter: effort, index: 1), 3)
        XCTAssertEqual(PickerRowMatch.valueRow(in: nodes, parameter: effort, index: 2), 5)
        XCTAssertEqual(PickerRowMatch.valueRow(in: nodes, parameter: effort, index: 3), 4)
    }

    func testHighNeverMatchesExtraHighAndViceVersa() {
        let nodes = [PickerNode(role: "AXMenuItem", title: "Extra High")]
        XCTAssertNil(PickerRowMatch.valueRow(in: nodes, parameter: effort, index: 2))
        XCTAssertEqual(PickerRowMatch.valueRow(in: nodes, parameter: effort, index: 3), 0)
    }

    func testTheParameterRowShowingTheCurrentLevelIsNotAValueRow() {
        let nodes = [
            PickerNode(role: "AXMenu", description: "GPT parameters"),
            PickerNode(role: "AXMenuItem", texts: ["Effort", "High"], depth: 1, parent: 0),
            PickerNode(role: "AXStaticText", value: "High", depth: 2, parent: 1),
        ]
        XCTAssertNil(PickerRowMatch.valueRow(in: nodes, parameter: effort, index: 2))
        XCTAssertEqual(PickerRowMatch.parameterRow(in: nodes, parameter: effort), 1)
    }

    func testTheParameterRowIsFoundByTitleIdentifierOrLocalizedName() {
        XCTAssertEqual(PickerRowMatch.parameterRow(in: [PickerNode(role: "AXMenuItem", title: "Effort ›")], parameter: effort), 0)
        XCTAssertEqual(PickerRowMatch.parameterRow(in: [PickerNode(role: "AXGroup", identifier: "model-picker-effort-row")],
                                                   parameter: effort), 0)
        XCTAssertEqual(PickerRowMatch.parameterRow(in: [PickerNode(role: "AXMenuItem", description: "Esforço")], parameter: effort), 0)
        XCTAssertNil(PickerRowMatch.parameterRow(in: [PickerNode(role: "AXMenu", description: "Effort options")], parameter: effort))
        XCTAssertNil(PickerRowMatch.parameterRow(in: [PickerNode(role: "AXMenuItem", title: "Max Mode")], parameter: effort))
    }

    func testTheCatalogNamesWinOverLocalizedOnes() {
        let nodes = [
            PickerNode(role: "AXMenuItem", title: "Raciocínio"),
            PickerNode(role: "AXMenuItem", title: "Reasoning"),
        ]
        XCTAssertEqual(PickerRowMatch.parameterRow(in: nodes, parameter: effort), 1)
    }

    func testPressableRolesWinOverTheirStaticTexts() {
        let nodes = [
            PickerNode(role: "AXMenu", description: "Effort options"),
            PickerNode(role: "AXStaticText", value: "Low", depth: 2, parent: 2),
            PickerNode(role: "AXMenuItem", title: "Low", depth: 1, parent: 0),
        ]
        XCTAssertEqual(PickerRowMatch.valueRow(in: nodes, parameter: effort, index: 0), 2)
    }

    func testLocalizedLevelNamesAndValueIdentifiers() {
        XCTAssertEqual(PickerRowMatch.valueRow(in: [PickerNode(role: "AXMenuItem", title: "Médio")], parameter: effort, index: 1), 0)
        XCTAssertEqual(PickerRowMatch.valueRow(in: [PickerNode(role: "AXMenuItem", title: "Extra alto")], parameter: effort, index: 3), 0)
        XCTAssertEqual(PickerRowMatch.valueRow(in: [PickerNode(role: "AXMenuItem", identifier: "effort-option-low")],
                                               parameter: effort, index: 0), 0)
        XCTAssertNil(PickerRowMatch.parameterRow(in: [PickerNode(role: "AXMenuItem", identifier: "effort-option-low")], parameter: effort))
        XCTAssertNil(PickerRowMatch.valueRow(in: [PickerNode(role: "AXMenuItem", title: "Low")], parameter: effort, index: 9))
    }

    func testValuesInsideASubmenuNestedInTheParameterRowAreAllowed() {
        let nodes = [
            PickerNode(role: "AXMenu", description: "Claude parameters"),
            PickerNode(role: "AXMenuItem", title: "Effort", depth: 1, parent: 0),
            PickerNode(role: "AXMenu", description: "Effort options", depth: 2, parent: 1),
            PickerNode(role: "AXMenuItem", title: "Medium", depth: 3, parent: 2),
        ]
        XCTAssertEqual(PickerRowMatch.valueRow(in: nodes, parameter: effort, index: 1), 3)
    }

    func testTheDumpIsCompactBoundedAndIndented() {
        var nodes = [PickerNode(role: "AXMenu", description: "Claude parameters")]
        nodes.append(PickerNode(role: "AXMenuItem", subrole: "AXMenuItemRadio", title: "Low", identifier: "opt-low",
                                texts: ["a", "b"], depth: 1, parent: 0))
        let lines = PickerDump.lines(nodes)
        XCTAssertEqual(lines[0], "AXMenu d='Claude parameters'")
        XCTAssertEqual(lines[1], "  AXMenuItem/AXMenuItemRadio t='Low' id='opt-low' x='a | b'")
        let many = (0..<100).map { PickerNode(role: "AXGroup", title: String(repeating: "z", count: 60), depth: $0 % 5) }
        let dumped = PickerDump.lines(many)
        XCTAssertEqual(dumped.count, PickerDump.maxNodes + 1)
        XCTAssertTrue(dumped.last?.hasPrefix("… +") == true)
        XCTAssertTrue(dumped[0].contains("…'"), "long fields are cut")
    }
}

final class BarFreshnessTests: XCTestCase {
    private let screen = ScreenRect(x: 0, y: 0, width: 1512, height: 982)
    private let window = ScreenRect(x: 100, y: 50, width: 1200, height: 900)

    func testAVisibleButtonInsideItsWindowIsFresh() {
        let frame = ScreenRect(x: 300, y: 900, width: 160, height: 22)
        XCTAssertEqual(BarFreshness.evaluate(frame: frame, window: window, screens: [screen]), .fresh)
        XCTAssertEqual(BarFreshness.evaluate(frame: nil, window: window, screens: [screen]), .fresh, "unknown is not stale")
        XCTAssertEqual(BarFreshness.evaluate(frame: frame, window: nil, screens: []), .fresh)
    }

    func testHiddenOffscreenOrForeignButtonsAreStale() {
        XCTAssertEqual(BarFreshness.evaluate(frame: ScreenRect(x: 300, y: 900, width: 0, height: 0), window: window, screens: [screen]),
                       .stale(reason: "empty-frame"))
        XCTAssertEqual(BarFreshness.evaluate(frame: ScreenRect(x: -5000, y: 900, width: 160, height: 22), window: nil, screens: [screen]),
                       .stale(reason: "offscreen"))
        XCTAssertEqual(BarFreshness.evaluate(frame: ScreenRect(x: 1400, y: 960, width: 60, height: 20), window: window, screens: [screen]),
                       .stale(reason: "outside-window"))
    }

    func testTheVisibleComposerNearFocusWinsOverTheLowestHiddenOne() {
        let hiddenLow = BarFreshness.Candidate(frame: ScreenRect(x: 300, y: 2000, width: 160, height: 22), window: window,
                                               inFocusedWindow: true)
        let visible = BarFreshness.Candidate(frame: ScreenRect(x: 300, y: 600, width: 160, height: 22), window: window,
                                             inFocusedWindow: true)
        let visibleOther = BarFreshness.Candidate(frame: ScreenRect(x: 300, y: 800, width: 160, height: 22), window: window,
                                                  inFocusedWindow: false)
        XCTAssertEqual(BarFreshness.best([hiddenLow, visibleOther, visible], screens: [screen]), 2)
        var near = visibleOther
        near.nearFocus = true
        XCTAssertEqual(BarFreshness.best([visible, near], screens: [screen]), 1)
        XCTAssertNil(BarFreshness.best([], screens: [screen]))
    }

    func testAmongEqualCandidatesTheLowestOnScreenWins() {
        let a = BarFreshness.Candidate(frame: ScreenRect(x: 0, y: 100, width: 10, height: 10))
        let b = BarFreshness.Candidate(frame: ScreenRect(x: 0, y: 700, width: 10, height: 10))
        XCTAssertEqual(BarFreshness.best([a, b], screens: [screen]), 1)
    }

    func testStaleSearchesAreThrottled() {
        var throttle = StaleRelocationThrottle()
        XCTAssertTrue(throttle.allow(now: 0))
        XCTAssertFalse(throttle.allow(now: StaleRelocationThrottle.minGapMs - 1))
        XCTAssertTrue(throttle.allow(now: StaleRelocationThrottle.minGapMs))
    }

    func testThePressReadBurstStartsAtOnceAndIsIncreasing() {
        XCTAssertEqual(PressReadBurst.offsetsMs.first, 0)
        XCTAssertEqual(PressReadBurst.offsetsMs, PressReadBurst.offsetsMs.sorted())
        XCTAssertLessThanOrEqual(PressReadBurst.offsetsMs.last ?? 0, Int(EffortController.axChangeTimeoutMs))
    }
}

final class PressPacingTests: XCTestCase {
    func testWithoutSamplesTheSafeTimeoutHolds() {
        XCTAssertEqual(PressPacing(ceilingMs: 400).timeoutMs, 400)
    }

    func testTheTimeoutFollowsTheWorstRecentLatencyWithinBounds() {
        var p = PressPacing(ceilingMs: 400)
        p.observed(latencyMs: 30)
        XCTAssertEqual(p.timeoutMs, PressPacing.floorMs, "never below the floor")
        p.observed(latencyMs: 100)
        XCTAssertEqual(p.timeoutMs, 360)
        p.observed(latencyMs: 300)
        XCTAssertEqual(p.timeoutMs, 400, "never above the safe timeout")
        p.observed(latencyMs: -1)
        XCTAssertEqual(p.latencies.count, 3, "negative latencies are ignored")
    }

    func testOnlyTheLastFewLatenciesCount() {
        var p = PressPacing(ceilingMs: 400)
        p.observed(latencyMs: 300)
        for _ in 0..<PressPacing.keep { p.observed(latencyMs: 40) }
        XCTAssertEqual(p.timeoutMs, PressPacing.floorMs)
    }

    func testTheControllerLearnsFromObservedPressesAndPlansTheForwardPresses() {
        var c = EffortController(levels: 4)
        _ = c.observe(3, now: 0)
        _ = c.detent(-1, now: 0)   // xhigh -> high: three forward presses (wrapping)
        XCTAssertEqual(c.plannedPresses, 3)
        XCTAssertEqual(c.next(now: 100), .press)
        c.pressSent(now: 100)
        XCTAssertEqual(c.observe(0, now: 150), .changed(from: 3, to: 0, latencyMs: 50))
        let learned = c.pacing.timeoutMs
        XCTAssertEqual(learned, 50 * PressPacing.factor + PressPacing.marginMs)
        XCTAssertLessThan(learned, EffortController.axChangeTimeoutMs)
        XCTAssertEqual(c.plannedPresses, 2)
        // The next press goes at once: the change was observed, nothing waits for a timeout.
        XCTAssertEqual(c.next(now: 150), .press)
        c.pressSent(now: 150)
        // A lost press is noticed after the learned timeout, not the 400 ms default.
        XCTAssertEqual(c.next(now: 150 + learned - 1), .none)
        XCTAssertEqual(c.next(now: 150 + learned), .press)
    }

    func testTheLearnedPacingSurvivesAModelChange() {
        var c = EffortController(levels: 4)
        _ = c.observe(0, now: 0)
        _ = c.detent(1, now: 0)
        _ = c.next(now: 100)
        c.pressSent(now: 100)
        _ = c.observe(1, now: 160)
        c.reset(levels: 3)
        XCTAssertEqual(c.pacing.latencies, [60])
        XCTAssertNil(c.plannedPresses)
    }
}

final class SyncPanelTimingLinesTests: XCTestCase {
    func testTheTimingQueueAndDumpLinesAreShown() {
        var d = SyncDiagnostics()
        d.mainSections = "hid 312 · log 4.0"
        d.offMainSections = "ax-read 3.1"
        d.outboxPending = 2
        d.outboxCoalesced = 9
        d.plannedPresses = 3
        d.pressTimeoutMs = 200
        d.pickerDump = ["AXMenu d='x parameters'", "  AXMenuItem t='Low'"]
        let text = d.lines(now: 0).joined(separator: "\n")
        for needle in ["tempo no principal (pior em 5 s, ms): hid 312 · log 4.0", "fora do principal (pior em 5 s, ms): ax-read 3.1",
                       "fila do teclado: 2  substituídas=9", "toques previstos=3", "espera por toque=200 ms",
                       "PICKER-DUMP", "    AXMenuItem t='Low'"] {
            XCTAssertTrue(text.contains(needle), "missing \(needle)")
        }
        XCTAssertFalse(SyncDiagnostics().lines(now: 0).joined().contains("PICKER-DUMP"))
    }
}
