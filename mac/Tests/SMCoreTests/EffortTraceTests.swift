import XCTest
@testable import SMCore

final class EffortTraceTests: XCTestCase {
    private let utc = TimeZone(secondsFromGMT: 0)!
    private let date = Date(timeIntervalSince1970: 86_400.5)
    private let stamp = "1970-01-02T00:00:00.500Z"

    private func state(applied: Int? = 1, target: Int? = 3, inFlight: Int = 0, retries: Int = 0) -> EffortTraceState {
        EffortTraceState(levelNames: ["low", "medium", "high", "xhigh"], applied: applied, target: target,
                         inFlight: inFlight, retries: retries)
    }

    private func line(_ event: EffortTraceEvent, _ s: EffortTraceState? = nil) -> String {
        EffortTrace.line(event, state: s ?? state(), at: date, timeZone: utc)
    }

    private let stateText = "levels=[low,medium,high,xhigh] applied=1(medium) target=3(xhigh) inFlight=0 retries=0"

    func testTimestampHasMillisecondsAndTheZone() {
        XCTAssertEqual(EffortTrace.timestamp(date, timeZone: utc), stamp)
        let saoPaulo = TimeZone(secondsFromGMT: -3 * 3600)!
        XCTAssertEqual(EffortTrace.timestamp(date, timeZone: saoPaulo), "1970-01-01T21:00:00.500-03:00")
    }

    func testDetentLine() {
        XCTAssertEqual(line(.detent(delta: 1, outcome: "moved-to=3")), "\(stamp) DETENT +1 moved-to=3 | \(stateText)")
        XCTAssertTrue(line(.detent(delta: -1, outcome: "at-edge")).contains("DETENT -1 at-edge"))
    }

    func testPlanLineShowsFromAndToWithNames() {
        XCTAssertEqual(line(.planned(presses: 2)),
                       "\(stamp) PLAN presses=2 from=1(medium) to=3(xhigh) | \(stateText)")
    }

    func testRouteAndAckLines() {
        XCTAssertTrue(line(.route("bridge cycleN", presses: 3)).contains("ROUTE bridge cycleN presses=3"))
        let ack = line(.ack(done: 2, planned: 3, command: "glass.cycleModelParameter", error: "boom", latencyMs: 41))
        XCTAssertTrue(ack.contains("ACK done=2/3 command=glass.cycleModelParameter latency=41ms error=boom"), ack)
        XCTAssertTrue(line(.ack(done: 3, planned: 3, command: nil, error: nil, latencyMs: nil)).contains("ACK done=3/3 |"))
    }

    func testReadingLineNamesTheLevelAndTheVerdict() {
        XCTAssertTrue(line(.reading(raw: 0, verdict: "ignored", note: "mismatch: first sighting"))
            .contains("DB value=0(low) ignored (mismatch: first sighting)"))
        XCTAssertTrue(line(.reading(raw: nil, verdict: "ignored", note: "")).contains("DB value=? ignored |"))
        XCTAssertTrue(line(.reading(raw: EffortController.unset, verdict: "adopted=-1", note: "")).contains("value=unset"))
        XCTAssertTrue(line(.reading(raw: 9, verdict: "ignored", note: "")).contains("value=#9"))
    }

    func testUnknownAppliedIsShownAsAQuestionMark() {
        XCTAssertTrue(line(.fallback("timeout"), state(applied: nil, target: nil)).contains("applied=? target=?"))
        XCTAssertTrue(line(.fallback("x"), state(applied: EffortController.unset)).contains("applied=unset"))
    }

    func testRingColourIsSixDigitHex() {
        XCTAssertTrue(line(.ring(rgb: 0x0000FF, reason: "effort")).contains("RING color=#0000FF effort"))
        XCTAssertTrue(line(.ring(rgb: 0xEF4444, reason: "")).contains("#EF4444"))
    }

    func testVerificationAndNoteLines() {
        XCTAssertTrue(line(.verification("confirmed")).contains("VERIFY confirmed"))
        XCTAssertTrue(line(.note("hello")).contains("NOTE hello"))
    }

    func testALineNeverContainsANewline() {
        let text = line(.note("a\nb\r\nc"))
        XCTAssertFalse(text.contains("\n"))
        XCTAssertFalse(text.contains("\r"))
    }

    func testLastLinesKeepsTheEndInOrderAndSkipsBlanks() {
        let text = "a\n\nb\r\nc\nd\n"
        XCTAssertEqual(EffortTrace.lastLines(of: text, count: 2), "c\nd")
        XCTAssertEqual(EffortTrace.lastLines(of: text, count: 10), "a\nb\nc\nd")
        XCTAssertEqual(EffortTrace.lastLines(of: text, count: 0), "")
        XCTAssertEqual(EffortTrace.lastLines(of: "", count: 5), "")
    }

    func testTrackerStateCarriesTheLevelList() {
        var tracker = EffortTracker()
        tracker.setSupport(.known(EffortParameter(id: "effort", values: ["low", "medium", "high", "xhigh"])))
        _ = tracker.controller.observe(2, now: 1000)
        let snapshot = tracker.traceState
        XCTAssertEqual(snapshot.levelNames, ["low", "medium", "high", "xhigh"])
        XCTAssertEqual(snapshot.applied, 2)
        XCTAssertNil(snapshot.target)
    }

    // MARK: - File

    private func makeLog(maxBytes: Int = EffortLogFile.defaultMaxBytes) -> (EffortLogFile, URL) {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("effort-trace-\(UUID().uuidString)", isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("Logs/SpaceMicro/effort.log")   // directories do not exist yet
        return (EffortLogFile(url: url, maxBytes: maxBytes), url)
    }

    func testAppendCreatesTheFileAndKeepsOrder() throws {
        let (log, url) = makeLog()
        XCTAssertEqual(log.tail(lines: 10), "")
        log.append("one")
        log.append("two")
        log.append("three")
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "one\ntwo\nthree\n")
        XCTAssertEqual(log.tail(lines: 2), "two\nthree")
    }

    func testTheLogRotatesPastTheLimitAndKeepsTheNewestLines() throws {
        let (log, url) = makeLog(maxBytes: 100)
        for i in 0..<30 { log.append("line number \(i) with some padding") }
        XCTAssertTrue(FileManager.default.fileExists(atPath: log.rotatedURL.path))
        let current = try String(contentsOf: url, encoding: .utf8)
        XCTAssertLessThan(current.utf8.count, 100 + 40, "the live file stays near the cap")
        XCTAssertTrue(log.tail(lines: 1).contains("line number 29"))
    }

    func testRotationReplacesThePreviousRotatedFile() throws {
        let (log, _) = makeLog(maxBytes: 50)
        for i in 0..<40 { log.append("entry \(i) .............................") }
        let rotated = try String(contentsOf: log.rotatedURL, encoding: .utf8)
        XCTAssertFalse(rotated.contains("entry 0 "), "only the last generation is kept")
    }

    func testTheMenuStringsAreInPortuguese() {
        XCTAssertEqual(EffortDiagnosticsStrings.copyLogMenu, "Copiar log de sincronia")
        XCTAssertEqual(EffortDiagnosticsStrings.source(.bar), "Fonte ao vivo: Barra do Cursor (Acessibilidade, por evento)")
        XCTAssertEqual(EffortDiagnosticsStrings.source(.database), "Fonte ao vivo: banco (lento)")
    }

    func testTheSyncEventsFormatOneLineEach() {
        let state = EffortTraceState(levelNames: ["low", "high"], applied: 1, target: nil, inFlight: 0, retries: 0)
        let at = Date(timeIntervalSince1970: 0)
        func line(_ e: EffortTraceEvent) -> String { EffortTrace.line(e, state: state, at: at, timeZone: TimeZone(identifier: "UTC")!) }
        XCTAssertTrue(line(.bar(trigger: "AXTitleChanged", detail: "model=x", readMs: 1.5)).contains("BAR trigger=AXTitleChanged read=1.5ms"))
        XCTAssertTrue(line(.relocate(reason: "agent-change", nodes: 812, ms: 40, matched: "class")).contains("RELOCATE reason=agent-change nodes=812 took=40ms matched=class"))
        XCTAssertTrue(line(.agentChange(from: "a", to: nil)).contains("AGENT a -> -"))
        XCTAssertTrue(line(.action(name: "mode", latencyMs: 90)).contains("ACTION mode screen-latency=90ms"))
        XCTAssertTrue(line(.blindStop("2 presses, no change")).contains("BLIND-STOP 2 presses, no change"))
        XCTAssertFalse(line(.blindStop("a\nb")).contains("\n"))
    }
}
