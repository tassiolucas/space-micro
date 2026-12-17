import Foundation

/// Kinds of entries in the sync panel's rolling event list.
public enum SyncEventKind: String, Equatable, Sendable {
    case tick = "TICK"
    case target = "TARGET"
    case commit = "COMMIT"
    case action = "ACTION"
    case read = "READ"
    case echoIgnored = "ECHO-IGNORED"
    case confirm = "CONFIRM"
    case timeout = "TIMEOUT"
    case relocate = "RELOCATE"
    case directFail = "DIRECT-FAIL"
    case agent = "AGENT"
    case ide = "IDE"
    case pickerDump = "PICKER-DUMP"
    case stale = "STALE-BAR"
}

public struct SyncEvent: Equatable, Sendable {
    /// Monotonic time (ms since boot), the same clock the app uses everywhere.
    public var atMs: Int64
    public var kind: SyncEventKind
    public var detail: String

    public init(atMs: Int64, kind: SyncEventKind, detail: String) {
        self.atMs = atMs; self.kind = kind; self.detail = detail
    }
}

/// The last `capacity` events, oldest first.
public struct SyncEventLog: Equatable, Sendable {
    public static let defaultCapacity = 25
    public let capacity: Int
    public private(set) var events: [SyncEvent] = []

    public init(capacity: Int = SyncEventLog.defaultCapacity) { self.capacity = max(1, capacity) }

    public mutating func append(_ event: SyncEvent) {
        events.append(event)
        if events.count > capacity { events.removeFirst(events.count - capacity) }
    }
}

/// Everything the live sync panel shows (and "Copiar log de sincronia" copies), as plain values.
/// The app fills it; rendering is pure so the panel and the copied log always carry the same fields.
public struct SyncDiagnostics: Equatable, Sendable {
    // IDE resolved
    public var ideName: String?
    public var ideBundleID: String?
    public var idePID: Int32?
    public var ideReason: String?
    public var dbPath: String?
    public var dbFound = false
    public var extensionConnected = false
    public var extensionWindowID: String?
    // Live source
    public var axAttached = false
    public var axNotifications = 0
    public var lastNotificationAtMs: Int64?
    public var pollHz: Double = 0
    /// Composer bar searches (full Accessibility walks) in the last minute.
    public var relocationsPerMin = 0
    /// Worst lateness of the app's main loop in the last seconds (a stalled main thread delays the knob).
    public var mainLagMs: Int64 = 0
    /// Worst time per main-thread subsystem in the last seconds ("hid 312 · log 4"), from `SectionTimings`.
    public var mainSections = "-"
    /// Worst time per background subsystem (AX reads, searches, database, keyboard link).
    public var offMainSections = "-"
    /// Keyboard messages waiting to be sent, and how many were replaced by newer ones.
    public var outboxPending = 0
    public var outboxCoalesced = 0
    public var barText: String?
    public var barModel: String?
    public var barEffort: String?
    public var barMode: String?
    public var selectedAgentID: String?
    // Knob session
    public var sessionActive = false
    public var ticks = 0
    public var targetLevel: String?
    /// The knob is turning (detents arriving, not rested yet).
    public var knobTurning = false
    /// From the knob resting to the first action sent (direct selection or press), last session.
    public var restToActionMs: Int64?
    public var authority = EffortAuthority.Owner.ide.rawValue
    public var route = "-"
    public var presses = 0
    public var pickerOpen = false
    /// Forward presses still needed when cycling (nil = not cycling or unknown).
    public var plannedPresses: Int?
    /// The wait for a press's label change right now (adapts to the latencies seen).
    public var pressTimeoutMs: Int64?
    /// The last picker the direct route could not use, node by node (`PickerDump`); empty = none.
    public var pickerDump: [String] = []
    // Readings
    public var ideEffort: String?
    public var ideEffortAtMs: Int64?
    public var dbEffort: String?
    public var dbEffortAtMs: Int64?
    public var ignoredEchoes = 0
    // Last frame sent to the keyboard
    public var ringRGB: UInt32?
    public var frameSentAtMs: Int64?
    // Events
    public var log = SyncEventLog()

    public init() {}

    static func age(_ at: Int64?, now: Int64) -> String {
        guard let at else { return "-" }
        return "\(max(0, now - at)) ms"
    }

    static func leftPad(_ text: String, _ width: Int) -> String {
        text.count >= width ? text : String(repeating: " ", count: width - text.count) + text
    }

    static func yesNo(_ value: Bool) -> String { value ? SyncDiagnosticsStrings.yes : SyncDiagnosticsStrings.no }

    static func value(_ text: String?) -> String {
        guard let text, !text.isEmpty else { return "-" }
        return text
    }

    /// The panel's lines (also the body of the copied log). `now` is the monotonic clock in ms.
    public func lines(now: Int64) -> [String] {
        typealias S = SyncDiagnosticsStrings
        var out: [String] = []
        out.append(S.sectionIDE)
        out.append("  \(S.ideName): \(Self.value(ideName))  bundle=\(Self.value(ideBundleID))  pid=\(idePID.map { String($0) } ?? "-")  (\(Self.value(ideReason)))")
        out.append("  \(S.database): \(Self.yesNo(dbFound))  \(Self.value(dbPath))")
        out.append("  \(S.extensionLink): \(Self.yesNo(extensionConnected))  \(S.window)=\(Self.value(extensionWindowID))")
        out.append(S.sectionLive)
        out.append("  \(S.axObserver): \(Self.yesNo(axAttached))  \(S.notifications)=\(axNotifications)  \(S.lastNotification)=\(Self.age(lastNotificationAtMs, now: now))  poll=\(String(format: "%.1f", pollHz)) Hz")
        out.append("  \(S.relocations): \(relocationsPerMin)/min  \(S.mainLag)=\(mainLagMs) ms")
        out.append("  \(S.mainSections): \(mainSections)")
        out.append("  \(S.offMainSections): \(offMainSections)")
        out.append("  \(S.outbox): \(outboxPending)  \(S.coalesced)=\(outboxCoalesced)")
        out.append("  \(S.bar): '\(Self.value(barText))'")
        out.append("  \(S.parsed): model=\(Self.value(barModel))  effort=\(Self.value(barEffort))  mode=\(Self.value(barMode))")
        out.append("  \(S.agent): \(Self.value(selectedAgentID))")
        out.append(S.sectionKnob)
        out.append("  \(S.session): \(Self.yesNo(sessionActive))  ticks=\(ticks)  \(S.target)=\(Self.value(targetLevel))  \(S.knobTurning)=\(Self.yesNo(knobTurning))")
        out.append("  \(S.authority): \(authority)  \(S.route)=\(route)  \(S.presses)=\(presses)  \(S.pickerOpen)=\(Self.yesNo(pickerOpen))")
        out.append("  \(S.restToAction): \(restToActionMs.map { "\($0) ms" } ?? "-")  \(S.plannedPresses)=\(plannedPresses.map { String($0) } ?? "-")  \(S.pressTimeout)=\(pressTimeoutMs.map { "\($0) ms" } ?? "-")")
        out.append(S.sectionReadings)
        out.append("  \(S.ideRead): \(Self.value(ideEffort))  (\(Self.age(ideEffortAtMs, now: now)))")
        out.append("  \(S.dbRead): \(Self.value(dbEffort))  (\(Self.age(dbEffortAtMs, now: now)))")
        out.append("  \(S.echoes): \(ignoredEchoes)")
        out.append(S.sectionFrame)
        out.append("  \(S.ring): \(ringRGB.map { "#" + EffortTrace.hex6($0) } ?? S.off)  \(S.sent)=\(Self.age(frameSentAtMs, now: now))")
        out.append(S.sectionEvents)
        for event in log.events.reversed() {
            out.append("  " + Self.leftPad("\(event.atMs)", 10) + " ms  -" + Self.leftPad("\(max(0, now - event.atMs))", 6)
                       + " ms  " + event.kind.rawValue.padding(toLength: 12, withPad: " ", startingAt: 0) + " " + event.detail)
        }
        if !pickerDump.isEmpty {
            out.append(S.sectionPickerDump)
            out.append(contentsOf: pickerDump.map { "  " + $0 })
        }
        return out
    }

    /// Text copied by "Copiar log de sincronia": the panel's fields, then the tail of the trace file.
    public func logText(now: Int64, traceTail: String) -> String {
        var text = lines(now: now).joined(separator: "\n")
        if !traceTail.isEmpty { text += "\n\n" + SyncDiagnosticsStrings.sectionTrace + "\n" + traceTail }
        return text
    }
}

/// pt-BR labels of the sync panel.
public enum SyncDiagnosticsStrings {
    public static let panelTitle = "Painel de sincronia"
    public static let floating = "Sempre na frente"
    public static let copy = "Copiar"
    public static let yes = "sim"
    public static let no = "não"
    public static let off = "apagado"
    public static let sectionIDE = "IDE"
    public static let ideName = "nome"
    public static let database = "banco encontrado"
    public static let extensionLink = "extensão ponte"
    public static let window = "janela"
    public static let sectionLive = "FONTE AO VIVO"
    public static let axObserver = "observador AX"
    public static let notifications = "notificações"
    public static let lastNotification = "última"
    public static let bar = "barra"
    public static let parsed = "leitura"
    public static let agent = "agente"
    public static let sectionKnob = "SESSÃO DO KNOB"
    public static let session = "ativa"
    public static let target = "alvo"
    public static let knobTurning = "girando"
    public static let restToAction = "knob parado → 1ª ação"
    public static let relocations = "buscas da barra"
    public static let mainLag = "atraso do laço principal"
    public static let mainSections = "tempo no principal (pior em 5 s, ms)"
    public static let offMainSections = "fora do principal (pior em 5 s, ms)"
    public static let outbox = "fila do teclado"
    public static let coalesced = "substituídas"
    public static let plannedPresses = "toques previstos"
    public static let pressTimeout = "espera por toque"
    public static let sectionPickerDump = "PICKER-DUMP (último seletor que a rota direta não conseguiu usar)"
    public static let authority = "autoridade"
    public static let route = "rota"
    public static let presses = "toques"
    public static let pickerOpen = "seletor aberto"
    public static let sectionReadings = "LEITURAS"
    public static let ideRead = "esforço lido da IDE"
    public static let dbRead = "esforço no banco"
    public static let echoes = "ecos ignorados"
    public static let sectionFrame = "TECLADO (último quadro enviado)"
    public static let ring = "anel"
    public static let sent = "enviado há"
    public static let sectionEvents = "EVENTOS (mais recente primeiro)"
    public static let sectionTrace = "LOG DO ESFORÇO"
}
