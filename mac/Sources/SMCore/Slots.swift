import Foundation

public enum AgentStatus: String, Codable, Sendable {
    case unbound    // tecla sem conversa vinculada
    case idle       // vinculada, nada acontecendo
    case running    // o agente está trabalhando
    case done       // terminou e você ainda não olhou
    case seen       // terminou e você já focou a conversa
    case error      // terminou com erro
    case question   // o agente pediu uma resposta (ferramenta AskQuestion)
    case planReady  // o agente terminou um plano que espera a execução (Build)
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
    public var toolName: String?           // em preToolUse/postToolUse
    /// Cursor's id of one agent run (one submitted prompt). The hook script sends each event in the
    /// background, so events of a run can arrive after its `stop`; the generation tells them apart.
    public var generationID: String?
    public init(event: String, conversationID: String?, status: String?, toolName: String? = nil, generationID: String? = nil) {
        self.event = event; self.conversationID = conversationID; self.status = status; self.toolName = toolName
        self.generationID = generationID
    }
    /// Aceita {"type":"hook","event":"stop","data":{...payload do Cursor...}}
    public static func parse(_ obj: [String: Any]) -> HookEvent? {
        guard let event = obj["event"] as? String else { return nil }
        let data = obj["data"] as? [String: Any] ?? [:]
        let conv = (data["conversation_id"] as? String) ?? (data["conversationId"] as? String)
        return HookEvent(event: event, conversationID: conv, status: data["status"] as? String,
                         toolName: data["tool_name"] as? String,
                         generationID: (data["generation_id"] as? String) ?? (data["generationId"] as? String))
    }
}

/// The Cursor hook events the app installs (~/.cursor/hooks.json). `afterAgentThought` keeps the key blue
/// while the model only thinks (no tool yet); `beforeSubmitPrompt` turns it blue at the moment of sending.
public enum CursorHookEvents {
    public static let installed = [
        "sessionStart", "beforeSubmitPrompt", "afterAgentThought", "preToolUse", "postToolUse", "afterFileEdit",
        "afterAgentResponse", "stop", "sessionEnd",
    ]
}

public enum BindOutcome: Equatable, Sendable { case bound, unbound, ignored }

/// What the hooks last said about one conversation, bound to a key or not (not persisted).
struct ConversationActivity: Equatable, Sendable {
    /// Status the hooks put the conversation in (nil = no status-changing hook yet).
    var status: AgentStatus?
    /// Generation whose `stop` arrived: later activity events of that run are stale.
    var finishedGeneration: String?
    /// When the last hook of this conversation arrived.
    var hookAt: Date = .distantPast
}

/// Os 6 slots de agente: vínculo com conversas (por id), status vindo dos hooks e cores dos LEDs.
public struct SlotManager: Codable, Equatable, Sendable {
    /// Format of slots.json. 1 = keyed by tab title (old), 2 = keyed by conversation id.
    public static let formatVersion = 2
    public static let slotCount = 6
    /// Cursor's tool that asks the user a question; the agent waits for the answer (yellow light).
    public static let questionTool = "AskQuestion"

    public private(set) var slots: [Slot] = Array(repeating: Slot(), count: SlotManager.slotCount)
    /// Último slot que o usuário focou ou vinculou pelo teclado.
    public private(set) var activeSlot: Int?
    /// Hook history per conversation id (not persisted): late events, binding a running conversation.
    private(set) var activity: [String: ConversationActivity] = [:]
    /// When each pending-question flag of the database was first seen (not persisted).
    private var pendingSince: [String: Date] = [:]
    static let activityLimit = 64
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
        slots[i].status = Self.statusOnBind(conversation.id.flatMap { activity[$0]?.status })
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

    /// A key bound while its conversation already runs (the prompt was sent before the long press) shows it.
    static func statusOnBind(_ known: AgentStatus?) -> AgentStatus {
        guard let known, known == .running || known == .question else { return .idle }
        return known
    }

    /// Pending questions read from the database. A flag only counts while it is newer than the conversation's
    /// last hook: Cursor can leave an answered `ask_question` marked pending, and that stale flag must not pin
    /// the key on "question" over what the hooks say now (field bug, 16/12/2026).
    @discardableResult
    public mutating func applyPendingQuestions(_ pendingIDs: Set<String>, now: Date = Date()) -> Bool {
        let before = slots
        let cleared = Set(pendingSince.keys).subtracting(pendingIDs)
        for id in cleared { pendingSince[id] = nil }
        for id in pendingIDs where pendingSince[id] == nil { pendingSince[id] = now }
        for i in slots.indices where slots[i].status != .unbound {
            guard let id = slots[i].conversationID else { continue }
            if let since = pendingSince[id] {
                guard since > (activity[id]?.hookAt ?? .distantPast) else { continue }
                if slots[i].status != .question {
                    slots[i].status = .question
                    slots[i].updatedAt = now
                }
            } else if cleared.contains(id), slots[i].status == .question {
                slots[i].status = .running
                slots[i].updatedAt = now
            }
        }
        return slots != before
    }

    /// Safety net for a missing `stop` hook: Cursor says the conversation completed and no hook
    /// touched the slot for `quietSeconds`, so the blue light ends as green.
    @discardableResult
    public mutating func applyCompleted(_ completedIDs: Set<String>, focusedID: String?, now: Date = Date(), quietSeconds: TimeInterval = 30) -> Bool {
        let before = slots
        for i in slots.indices where slots[i].status == .running {
            guard let id = slots[i].conversationID, completedIDs.contains(id),
                  now.timeIntervalSince(slots[i].updatedAt) > quietSeconds else { continue }
            slots[i].status = focusedID == id ? .seen : .done
            slots[i].updatedAt = now
        }
        return slots != before
    }

    @discardableResult
    public mutating func applyPlansReady(_ readyIDs: Set<String>) -> Bool {
        let before = slots
        for i in slots.indices where slots[i].status != .unbound {
            guard let id = slots[i].conversationID else { continue }
            let status = slots[i].status
            if readyIDs.contains(id) {
                guard status != .running, status != .question, status != .planReady else { continue }
                slots[i].status = .planReady
                slots[i].updatedAt = Date()
            } else if status == .planReady {
                slots[i].status = .idle
                slots[i].updatedAt = Date()
            }
        }
        return slots != before
    }

    /// Hook events that mean "the agent is working": from the submitted prompt (thinking included) to the
    /// last tool. `beforeSubmitPrompt` turns the key blue as soon as the prompt is sent.
    public static let activityEvents: Set<String> = [
        "beforeSubmitPrompt", "sessionStart", "afterAgentThought", "preToolUse", "postToolUse", "afterFileEdit",
    ]

    /// Applies a hook event. `focusedID` is the conversation focused in Cursor at that moment (nil when Cursor
    /// is not in front): finishing there becomes "seen" instead of "done". Events of conversations without a
    /// key are remembered too, so a key bound later shows a run already in progress. Returns the slot changed.
    @discardableResult
    public mutating func apply(_ hook: HookEvent, focusedID: String?, now: Date = Date()) -> Int? {
        guard let conv = hook.conversationID else { return nil }
        let index = slots.indices.first { slots[$0].status != .unbound && slots[$0].conversationID == conv }
        var known = activity[conv] ?? ConversationActivity()
        let current = index.map { slots[$0].status } ?? known.status ?? .idle
        let next = Self.status(after: hook, from: current, focused: focusedID == conv, known: known)
        Self.record(hook, accepted: next != nil, in: &known)
        if let next { known.status = next }
        known.hookAt = now
        remember(conv, known)
        guard let i = index else { return nil }
        if let next { slots[i].status = next }
        slots[i].updatedAt = now
        return i
    }

    /// The status after `hook`, nil when the event changes nothing (unknown event, or a late event of a run
    /// that already ended).
    static func status(after hook: HookEvent, from current: AgentStatus, focused: Bool,
                       known: ConversationActivity) -> AgentStatus? {
        let generation = hook.generationID
        switch hook.event {
        case let event where activityEvents.contains(event):
            // A late event of a finished run is ignored; a new prompt always starts a run.
            if event != "beforeSubmitPrompt", let generation, generation == known.finishedGeneration { return nil }
            return event == "preToolUse" && hook.toolName == questionTool ? .question : .running
        case "stop":
            switch hook.status {
            case "error": return .error
            case "aborted": return .idle
            default: return focused ? .seen : .done
            }
        case "sessionEnd":
            return current == .running ? .idle : nil
        default:
            return nil
        }
    }

    private static func record(_ hook: HookEvent, accepted: Bool, in known: inout ConversationActivity) {
        guard accepted else { return }
        if hook.event == "beforeSubmitPrompt" { known.finishedGeneration = nil }
        if hook.event == "stop", let generation = hook.generationID { known.finishedGeneration = generation }
    }

    private mutating func remember(_ id: String, _ known: ConversationActivity) {
        activity[id] = known
        guard activity.count > Self.activityLimit else { return }
        let bound = Set(slots.compactMap(\.conversationID))
        let oldest = activity.filter { !bound.contains($0.key) && $0.key != id }.min { $0.value.hookAt < $1.value.hookAt }
        if let oldest { activity[oldest.key] = nil }
    }

    /// Cores dos 6 LEDs de agente.
    public func lights(colors: AgentStatusColors = .default) -> [LightSpec] {
        slots.enumerated().map { i, s in
            let focused = activeSlot == i
            guard let rgb = colors[s.status] else { return .off }
            switch s.status {
            case .unbound: return .off
            case .idle: return LightSpec(rgb: rgb, brightness: focused ? 0.6 : 0.35)
            case .running: return LightSpec(rgb: rgb, brightness: 0.9, effect: 4, speed: 0.6)
            case .question: return LightSpec(rgb: rgb, brightness: 1.0, effect: 4, speed: 0.45)
            case .planReady: return LightSpec(rgb: rgb, brightness: 1.0)
            case .done: return LightSpec(rgb: rgb, brightness: 0.9, effect: 4, speed: 0.08)
            case .seen: return LightSpec(rgb: rgb, brightness: focused ? 0.75 : 0.4)
            case .error: return LightSpec(rgb: rgb, brightness: 1.0, effect: 4, speed: 0.9)
            }
        }
    }
}
