import XCTest
@testable import SMCore

final class SyncDiagnosticsTests: XCTestCase {
    func testTheEventLogKeepsTheLast25() {
        var log = SyncEventLog()
        for i in 0..<40 { log.append(SyncEvent(atMs: Int64(i), kind: .tick, detail: "\(i)")) }
        XCTAssertEqual(log.events.count, 25)
        XCTAssertEqual(log.events.first?.detail, "15")
        XCTAssertEqual(log.events.last?.detail, "39")
    }

    private func sample() -> SyncDiagnostics {
        var d = SyncDiagnostics()
        d.ideName = "Grok Build"
        d.ideBundleID = "ai.x.grokbuild"
        d.idePID = 42
        d.ideReason = "profile"
        d.dbPath = "/Users/me/Library/Application Support/Grok Build/User/globalStorage/state.vscdb"
        d.dbFound = true
        d.extensionConnected = true
        d.extensionWindowID = "7"
        d.axAttached = true
        d.axNotifications = 12
        d.lastNotificationAtMs = 900
        d.pollHz = 30
        d.barText = "Claude Sonnet 5.5 High"
        d.barModel = "claude-sonnet-5.5"
        d.barEffort = "high"
        d.barMode = "agent"
        d.selectedAgentID = "c1"
        d.sessionActive = true
        d.ticks = 3
        d.targetLevel = "3(xhigh)"
        d.knobTurning = true
        d.restToActionMs = 12
        d.relocationsPerMin = 2
        d.mainLagMs = 7
        d.authority = "APP"
        d.route = "direct"
        d.presses = 0
        d.ideEffort = "2(high)"
        d.ideEffortAtMs = 950
        d.dbEffort = "1(medium)"
        d.dbEffortAtMs = 100
        d.ignoredEchoes = 2
        d.ringRGB = 0xEF4444
        d.frameSentAtMs = 990
        d.log.append(SyncEvent(atMs: 950, kind: .echoIgnored, detail: "2(high)"))
        d.log.append(SyncEvent(atMs: 980, kind: .tick, detail: "+1 -> 3"))
        return d
    }

    func testEveryFieldIsShown() {
        let text = sample().lines(now: 1000).joined(separator: "\n")
        for needle in ["Grok Build", "ai.x.grokbuild", "pid=42", "banco encontrado: sim", "Grok Build/User/globalStorage",
                       "extensão ponte: sim", "janela=7", "observador AX: sim", "notificações=12", "última=100 ms",
                       "poll=30.0 Hz", "'Claude Sonnet 5.5 High'", "model=claude-sonnet-5.5", "effort=high", "mode=agent",
                       "agente: c1", "ativa: sim", "ticks=3", "alvo=3(xhigh)", "girando=sim", "knob parado → 1ª ação: 12 ms",
                       "buscas da barra: 2/min", "atraso do laço principal=7 ms", "autoridade: APP",
                       "rota=direct", "toques=0", "seletor aberto=não", "esforço lido da IDE: 2(high)  (50 ms)",
                       "esforço no banco: 1(medium)  (900 ms)", "ecos ignorados: 2", "anel: #EF4444", "enviado há=10 ms"] {
            XCTAssertTrue(text.contains(needle), "missing \(needle) in\n\(text)")
        }
    }

    func testEventsAreNewestFirstWithTimestampsAndAges() {
        let lines = sample().lines(now: 1000)
        let events = lines.drop { $0 != SyncDiagnosticsStrings.sectionEvents }.dropFirst()
        XCTAssertEqual(events.count, 2)
        XCTAssertTrue(events.first!.contains("980 ms"))
        XCTAssertTrue(events.first!.contains("-    20 ms"))
        XCTAssertTrue(events.first!.contains("TICK"))
        XCTAssertTrue(events.last!.contains("ECHO-IGNORED"))
        XCTAssertEqual(SyncEventKind.directFail.rawValue, "DIRECT-FAIL")
    }

    func testEmptyValuesShowADash() {
        let text = SyncDiagnostics().lines(now: 0).joined(separator: "\n")
        XCTAssertTrue(text.contains("nome: -"))
        XCTAssertTrue(text.contains("anel: apagado"))
        XCTAssertTrue(text.contains("autoridade: IDE"))
        XCTAssertFalse(text.contains("K1-K6"), "the effort bar is gone")
    }

    func testTheCopiedLogHasThePanelAndTheTrace() {
        let d = sample()
        let log = d.logText(now: 1000, traceTail: "line A\nline B")
        XCTAssertTrue(log.hasPrefix(d.lines(now: 1000).joined(separator: "\n")))
        XCTAssertTrue(log.hasSuffix(SyncDiagnosticsStrings.sectionTrace + "\nline A\nline B"))
        XCTAssertEqual(d.logText(now: 1000, traceTail: ""), d.lines(now: 1000).joined(separator: "\n"))
    }
}
