import Foundation

public enum AgentStatus: String, Codable, Sendable {
    case unbound    // tecla sem conversa vinculada
    case idle       // vinculada, nada acontecendo
    case running    // o agente está trabalhando
    case done       // terminou e você ainda não olhou
    case seen       // terminou e você já focou a conversa
    case error      // terminou com erro
}

public struct Slot: Codable, Equatable, Sendable {
    /// Cursor conversation id (composerId). The key of the binding.
    /// nil only for legacy title-only slots (old config, or Accessibility fallback).
    public var conversationID: String?
    /// Cached real title, for display only (and for the Accessibility focus fallback).
    public var title: String?
    public var status: AgentStatus = .unbound
    public var updatedAt: Date = .distantPast
    public init() {}

    private enum CodingKeys: String, CodingKey { case conversationID, title, status, updatedAt }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        conversationID = try c.decodeIfPresent(String.self, forKey: .conversationID)
        title = try c.decodeIfPresent(String.self, forKey: .title)
        status = try c.decodeIfPresent(AgentStatus.self, forKey: .status) ?? .unbound
        updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? .distantPast
    }
}

/// Evento recebido de um hook do Cursor (~/.cursor/hooks.json -> sm-hook.sh -> socket).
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

public enum BindOutcome: Equatable, Sendable { case bound, unbound, ignored }

/// Os 6 slots de agente: vínculo com conversas (por id), status vindo dos hooks e cores dos LEDs.
public struct SlotManager: Codable, Equatable, Sendable {
    /// Format of slots.json. 1 = keyed by tab title (old), 2 = keyed by conversation id.
    public static let formatVersion = 2
    public static let slotCount = 6

    public private(set) var slots: [Slot] = Array(repeating: Slot(), count: SlotManager.slotCount)
    /// Último slot que o usuário focou ou vinculou pelo teclado.
    public private(set) var activeSlot: Int?
    public init() {}

    private enum CodingKeys: String, CodingKey { case version, slots, activeSlot }

    /// Tolerant decoding + migration of the old title-keyed format:
    /// slots that have neither an id nor a title (the old "(aba ainda sem título)") are dropped;
    /// title-only slots are kept and upgraded to ids by `reconcile(with:)` when a header matches.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        var decoded = try c.decodeIfPresent([Slot].self, forKey: .slots) ?? []
        if decoded.count > Self.slotCount { decoded = Array(decoded.prefix(Self.slotCount)) }
        while decoded.count < Self.slotCount { decoded.append(Slot()) }
        if version < Self.formatVersion {
            for i in decoded.indices where decoded[i].conversationID == nil && decoded[i].title == nil {
                decoded[i] = Slot()
            }
        }
        slots = decoded
        if let active = try c.decodeIfPresent(Int.self, forKey: .activeSlot),
           decoded.indices.contains(active), decoded[active].status != .unbound {
            activeSlot = active
        }
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Self.formatVersion, forKey: .version)
        try c.encode(slots, forKey: .slots)
        try c.encodeIfPresent(activeSlot, forKey: .activeSlot)
    }

    // MARK: - Matching

    private func matches(_ slot: Slot, id: String?, title: String?) -> Bool {
        guard slot.status != .unbound else { return false }
        if let sid = slot.conversationID { return id != nil && sid == id }
        // Legacy title-only slot.
        return slot.title != nil && slot.title == title
    }

    public func index(ofConversation id: String?, title: String? = nil) -> Int? {
        guard id != nil || title != nil else { return nil }
        return slots.indices.first { matches(slots[$0], id: id, title: title) }
    }

    // MARK: - Binding

    /// Long press: binds slot `i` to the conversation, or unbinds it when it already holds that
    /// same conversation. A conversation never sits in two slots.
    @discardableResult
    public mutating func toggle(_ i: Int, with conversation: ResolvedConversation) -> BindOutcome {
        guard slots.indices.contains(i) else { return .ignored }
        if matches(slots[i], id: conversation.id, title: conversation.title) {
            unbind(i)
            return .unbound
        }
        for j in slots.indices where j != i && matches(slots[j], id: conversation.id, title: conversation.title) {
            slots[j] = Slot()
            if activeSlot == j { activeSlot = nil }
        }
        slots[i] = Slot()
        slots[i].conversationID = conversation.id
        slots[i].title = conversation.title
        slots[i].status = .idle
        slots[i].updatedAt = Date()
        activeSlot = i
        return .bound
    }

    public mutating func unbind(_ i: Int) {
        guard slots.indices.contains(i) else { return }
        slots[i] = Slot()
        if activeSlot == i { activeSlot = nil }
    }

    /// Focou a conversa do slot: "terminou" vira "visto".
    public mutating func focused(_ i: Int) {
        guard slots.indices.contains(i), slots[i].status != .unbound else { return }
        activeSlot = i
        if slots[i].status == .done || slots[i].status == .error { slots[i].status = .seen }
    }

    /// The conversation selected in Cursor changed (read from state.vscdb).
    public mutating func selectedConversationChanged(id: String?, title: String? = nil) {
        guard let i = index(ofConversation: id, title: title) else { return }
        focused(i)
    }

    /// Refreshes cached titles from the headers and upgrades legacy title-only slots to ids
    /// (only when exactly one active conversation has that title). Returns true if anything changed.
    @discardableResult
    public mutating func reconcile(with headers: [ConversationHeader]) -> Bool {
        let before = slots
        for i in slots.indices where slots[i].status != .unbound {
            if let id = slots[i].conversationID {
                if let t = headers.first(where: { $0.id == id })?.displayTitle { slots[i].title = t }
            } else if let title = slots[i].title {
                let found = headers.filter { $0.isListable && $0.name == title }
                let alreadyBound = found.first.map { h in slots.contains { $0.conversationID == h.id } } ?? false
                if found.count == 1, !alreadyBound { slots[i].conversationID = found[0].id }
            }
        }
        return slots != before
    }

    /// Aplica um evento de hook. `focusedID` é a conversa em foco no Cursor naquele momento
    /// (nil se o Cursor não está em primeiro plano): terminar nela vira "visto" em vez de "terminou".
    @discardableResult
    public mutating func apply(_ hook: HookEvent, focusedID: String?) -> Int? {
        guard let conv = hook.conversationID,
              let i = slots.indices.first(where: { slots[$0].status != .unbound && slots[$0].conversationID == conv })
        else { return nil }
        switch hook.event {
        case "beforeSubmitPrompt", "sessionStart", "preToolUse", "postToolUse", "afterAgentThought", "afterFileEdit":
            slots[i].status = .running
        case "stop":
            switch hook.status {
            case "error": slots[i].status = .error
            case "aborted": slots[i].status = .idle
            default: slots[i].status = (focusedID == conv) ? .seen : .done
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
