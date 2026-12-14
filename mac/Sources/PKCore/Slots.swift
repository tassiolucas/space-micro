import Foundation

public enum AgentStatus: String, Codable, Sendable {
    case unbound    // tecla sem aba vinculada
    case idle       // vinculada, nada acontecendo
    case running    // o agente está trabalhando
    case done       // terminou e você ainda não olhou
    case seen       // terminou e você já focou a aba
    case error      // terminou com erro
}

public struct Slot: Codable, Equatable, Sendable {
    public var title: String?            // título da aba no Cursor (para focar via Acessibilidade)
    public var conversationID: String?   // conversation_id dos hooks (aprendido no 1º prompt)
    public var status: AgentStatus = .unbound
    public var updatedAt: Date = .distantPast
    public init() {}
}

/// Evento recebido de um hook do Cursor (~/.cursor/hooks.json -> pk-hook.sh -> socket).
public struct HookEvent: Equatable, Sendable {
    public var event: String               // beforeSubmitPrompt, stop, afterAgentResponse, ...
    public var conversationID: String?
    public var status: String?             // em "stop": completed | aborted | error
    public init(event: String, conversationID: String?, status: String?) {
        self.event = event; self.conversationID = conversationID; self.status = status
    }
    /// Aceita {"type":"hook","event":"stop","data":{...payload do Cursor...}}
    public static func parse(_ obj: [String: Any]) -> HookEvent? {
        guard let event = obj["event"] as? String else { return nil }
        let data = obj["data"] as? [String: Any] ?? [:]
        let conv = (data["conversation_id"] as? String) ?? (data["conversationId"] as? String)
        return HookEvent(event: event, conversationID: conv, status: data["status"] as? String)
    }
}

/// Os 6 slots de agente: vínculo com abas, status vindo dos hooks e cores dos LEDs.
public struct SlotManager: Codable, Equatable, Sendable {
    public private(set) var slots: [Slot] = Array(repeating: Slot(), count: 6)
    /// Último slot que o usuário focou ou vinculou pelo teclado.
    public private(set) var activeSlot: Int?
    public init() {}

    public mutating func bind(_ i: Int, title: String?) {
        guard slots.indices.contains(i) else { return }
        // A mesma aba não pode estar em dois slots.
        if let title { for j in slots.indices where j != i && slots[j].title == title { slots[j] = Slot() } }
        slots[i] = Slot()
        slots[i].title = title
        slots[i].status = .idle
        slots[i].updatedAt = Date()
        activeSlot = i
    }

    public mutating func unbind(_ i: Int) {
        guard slots.indices.contains(i) else { return }
        slots[i] = Slot()
        if activeSlot == i { activeSlot = nil }
    }

    /// Focou a aba do slot: "terminou" vira "visto".
    public mutating func focused(_ i: Int) {
        guard slots.indices.contains(i), slots[i].status != .unbound else { return }
        activeSlot = i
        if slots[i].status == .done || slots[i].status == .error { slots[i].status = .seen }
    }

    /// A aba selecionada no Cursor mudou (lida pela Acessibilidade).
    public mutating func selectedTabChanged(title: String?) {
        guard let title, let i = slots.firstIndex(where: { $0.title == title }) else { return }
        focused(i)
    }

    /// Renomeia o slot cuja conversa acabou de ter atividade (o Cursor renomeia "New Chat").
    public mutating func retitle(conversationID: String, to title: String) {
        guard let i = slots.firstIndex(where: { $0.conversationID == conversationID }), slots[i].title != title else { return }
        if slots.contains(where: { $0.title == title }) { return }
        slots[i].title = title
    }

    /// Aplica um evento de hook. `selectedTitle` é a aba em foco no Cursor naquele momento,
    /// usada para descobrir a qual slot pertence uma conversa ainda desconhecida.
    @discardableResult
    public mutating func apply(_ hook: HookEvent, selectedTitle: String?) -> Int? {
        guard let conv = hook.conversationID else { return nil }
        var index = slots.firstIndex(where: { $0.conversationID == conv })
        if index == nil, hook.event == "beforeSubmitPrompt" || hook.event == "sessionStart" {
            // Conversa nova: liga ao slot da aba em foco, ou ao slot ativo sem conversa.
            if let t = selectedTitle, let i = slots.firstIndex(where: { $0.title == t && $0.conversationID == nil }) {
                index = i
            } else if let a = activeSlot, slots[a].status != .unbound, slots[a].conversationID == nil {
                index = a
            }
            if let i = index { slots[i].conversationID = conv }
        }
        guard let i = index else { return nil }
        switch hook.event {
        case "beforeSubmitPrompt", "sessionStart", "preToolUse", "postToolUse", "afterAgentThought", "afterFileEdit":
            slots[i].status = .running
        case "stop":
            switch hook.status {
            case "error": slots[i].status = .error
            case "aborted": slots[i].status = .idle
            default: slots[i].status = (activeSlot == i && selectedTitle == slots[i].title) ? .seen : .done
            }
        case "sessionEnd":
            if slots[i].status == .running { slots[i].status = .idle }
        default:
            break
        }
        slots[i].updatedAt = Date()
        return i
    }

    /// Cores dos 6 LEDs de agente.
    public func lights() -> [LightSpec] {
        slots.enumerated().map { i, s in
            let focused = activeSlot == i
            switch s.status {
            case .unbound: return .off
            case .idle: return LightSpec(rgb: 0xFFFFFF, brightness: focused ? 0.18 : 0.06)
            case .running: return LightSpec(rgb: 0x3B82F6, brightness: 0.35, effect: 4, speed: 0.6)
            case .done: return LightSpec(rgb: 0x22C55E, brightness: 0.45, effect: 4, speed: 0.9)
            case .seen: return LightSpec(rgb: 0x22C55E, brightness: focused ? 0.25 : 0.08)
            case .error: return LightSpec(rgb: 0xEF4444, brightness: 0.45, effect: 4, speed: 0.9)
            }
        }
    }
}
