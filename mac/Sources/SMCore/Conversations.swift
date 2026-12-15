import Foundation

// Conversation model for Cursor 3.x agent windows.
// Everything here is pure: the SQLite reading lives in the SpaceMicro target and feeds these types.

/// One raw row of Cursor's `composerHeaders` table (state.vscdb). Columns are optional because
/// the schema differs between Cursor versions; `valueJSON` is the `value` column.
public struct HeaderRow: Equatable, Sendable {
    public var composerID: String
    public var lastUpdatedAt: Double?
    public var isArchived: Bool?
    public var isSubagent: Bool?
    public var valueJSON: String?
    public init(composerID: String, lastUpdatedAt: Double? = nil, isArchived: Bool? = nil,
                isSubagent: Bool? = nil, valueJSON: String? = nil) {
        self.composerID = composerID; self.lastUpdatedAt = lastUpdatedAt
        self.isArchived = isArchived; self.isSubagent = isSubagent; self.valueJSON = valueJSON
    }
}

public struct ConversationHeader: Equatable, Sendable {
    public var id: String
    /// Real conversation name; "" when Cursor has not named it yet.
    public var name: String
    public var subtitle: String
    public var lastUpdatedAt: Double
    public var isArchived: Bool
    public var isSubagent: Bool
    public var isDraft: Bool
    public var hasUnreadMessages: Bool
    public var hasBlockingPendingActions: Bool

    public init(id: String, name: String = "", subtitle: String = "", lastUpdatedAt: Double = 0,
                isArchived: Bool = false, isSubagent: Bool = false, isDraft: Bool = false,
                hasUnreadMessages: Bool = false, hasBlockingPendingActions: Bool = false) {
        self.id = id; self.name = name; self.subtitle = subtitle; self.lastUpdatedAt = lastUpdatedAt
        self.isArchived = isArchived; self.isSubagent = isSubagent; self.isDraft = isDraft
        self.hasUnreadMessages = hasUnreadMessages; self.hasBlockingPendingActions = hasBlockingPendingActions
    }

    /// Candidates for "the conversation the user is looking at".
    public var isListable: Bool { !isArchived && !isSubagent }
    /// Name for display, nil when the conversation has no real name.
    public var displayTitle: String? { name.isEmpty ? nil : name }
}

public enum ConversationHeaderParser {
    /// Parses one row. Returns nil when the id is blank. Broken or missing JSON still yields a
    /// header (with an empty name) so the id stays usable.
    public static func parse(_ row: HeaderRow) -> ConversationHeader? {
        let id = row.composerID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !id.isEmpty else { return nil }
        let json = row.valueJSON.flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        return ConversationHeader(
            id: id,
            name: (json["name"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            subtitle: (json["subtitle"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? "",
            lastUpdatedAt: row.lastUpdatedAt ?? number(json["lastUpdatedAt"]) ?? 0,
            isArchived: row.isArchived ?? flag(json["isArchived"]) ?? false,
            isSubagent: row.isSubagent ?? flag(json["isSubagent"]) ?? false,
            isDraft: flag(json["isDraft"]) ?? false,
            hasUnreadMessages: flag(json["hasUnreadMessages"]) ?? false,
            hasBlockingPendingActions: flag(json["hasBlockingPendingActions"]) ?? false)
    }

    /// Parses all rows: drops invalid ones, keeps the newest of duplicated ids, newest first.
    public static func parse(_ rows: [HeaderRow]) -> [ConversationHeader] {
        var byID: [String: ConversationHeader] = [:]
        for row in rows {
            guard let h = parse(row) else { continue }
            if let old = byID[h.id], old.lastUpdatedAt >= h.lastUpdatedAt { continue }
            byID[h.id] = h
        }
        return byID.values.sorted {
            $0.lastUpdatedAt != $1.lastUpdatedAt ? $0.lastUpdatedAt > $1.lastUpdatedAt : $0.id < $1.id
        }
    }

    private static func flag(_ any: Any?) -> Bool? {
        if let b = any as? Bool { return b }
        if let n = any as? Int { return n != 0 }
        if let d = any as? Double { return d != 0 }
        return nil
    }
    private static func number(_ any: Any?) -> Double? {
        if let d = any as? Double { return d }
        if let n = any as? Int { return Double(n) }
        return nil
    }
}

public enum ConversationTitle {
    /// Shown only when the conversation has no real name anywhere.
    public static let placeholder = "Sem título"

    /// First non-blank name: the header's, then the one inside `composerData:<id>`.
    public static func resolve(headerName: String?, composerDataName: String?) -> String? {
        for candidate in [headerName, composerDataName] {
            if let t = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty { return t }
        }
        return nil
    }
}

public enum SelectedAgentValue {
    /// `cursor/glass.selectedAgent` is documented as a plain id; tolerate a JSON-quoted string too.
    public static func normalize(_ raw: String?) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        if text.hasPrefix("\""), text.hasSuffix("\""), text.count >= 2 {
            if let data = text.data(using: .utf8),
               let decoded = try? JSONSerialization.jsonObject(with: data, options: .fragmentsAllowed) as? String {
                text = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
            } else {
                text = String(text.dropFirst().dropLast())
            }
        }
        return text.isEmpty ? nil : text
    }
}

// MARK: - Which conversation is focused?

public enum FocusSource: String, Equatable, Sendable {
    case selectedAgent       // cursor/glass.selectedAgent in state.vscdb
    case recentHook          // conversation_id of a recent hook event
    case mostRecentHeader    // newest non-archived, non-subagent header
    case accessibilityTitle  // tab title read through Accessibility (last resort)

    public var label: String {
        switch self {
        case .selectedAgent: return "agente selecionado (state.vscdb)"
        case .recentHook: return "hook recente"
        case .mostRecentHeader: return "conversa mais recente"
        case .accessibilityTitle: return "título pela Acessibilidade"
        }
    }
}

public struct ResolvedConversation: Equatable, Sendable {
    /// nil only for the Accessibility fallback when no unique header carries that title.
    public var id: String?
    public var title: String?
    public var source: FocusSource
    public init(id: String?, title: String?, source: FocusSource) {
        self.id = id; self.title = title; self.source = source
    }
}

public struct FocusResolution: Equatable, Sendable {
    public var conversation: ResolvedConversation?
    /// What each source said, in priority order (Portuguese: shown in the diagnostic).
    public var trace: [String]

    public var report: String {
        var lines: [String] = []
        if let c = conversation {
            lines.append("Conversa em foco: \(c.id ?? "(sem id)")")
            lines.append("Título: \(c.title ?? ConversationTitle.placeholder)")
            lines.append("Fonte: \(c.source.label)")
        } else {
            lines.append("Nenhuma conversa em foco foi identificada.")
        }
        lines.append("")
        lines.append(contentsOf: trace)
        return lines.joined(separator: "\n")
    }
}

public enum FocusResolver {
    /// Order: (1) selected agent, (2) recent hook, (3) newest header, (4) Accessibility title.
    /// Sources 1-3 must match a known header (a cloud "bc-" agent with no local header is the
    /// one exception, for source 1). `axTitle` is only called when needed, or always if `exhaustive`
    /// (diagnostic mode: evaluates every source for the report, result is still the first match).
    public static func resolve(headers: [ConversationHeader], selectedAgent: String?, recentHookID: String?,
                               axTitle: () -> String?, exhaustive: Bool = false) -> FocusResolution {
        var trace: [String] = []
        var chosen: ResolvedConversation?
        func consider(_ c: ResolvedConversation) { if chosen == nil { chosen = c } }
        var byID: [String: ConversationHeader] = [:]
        for h in headers where byID[h.id] == nil { byID[h.id] = h }
        func titled(_ h: ConversationHeader) -> String { h.displayTitle ?? ConversationTitle.placeholder }

        // 1. cursor/glass.selectedAgent
        if let sel = clean(selectedAgent) {
            if let h = byID[sel] {
                trace.append("1. agente selecionado: \(sel) -> \"\(titled(h))\"")
                consider(ResolvedConversation(id: h.id, title: h.displayTitle, source: .selectedAgent))
            } else if sel.hasPrefix("bc-"), let h = byID[String(sel.dropFirst(3))] {
                trace.append("1. agente selecionado: \(sel) -> \(h.id) sem o prefixo bc- -> \"\(titled(h))\"")
                consider(ResolvedConversation(id: h.id, title: h.displayTitle, source: .selectedAgent))
            } else if sel.hasPrefix("bc-") {
                trace.append("1. agente selecionado: \(sel) (agente na nuvem, sem cabeçalho local)")
                consider(ResolvedConversation(id: sel, title: nil, source: .selectedAgent))
            } else {
                trace.append("1. agente selecionado: \(sel) não existe em composerHeaders")
            }
        } else {
            trace.append("1. agente selecionado: ausente")
        }

        // 2. recent hook
        if exhaustive || chosen == nil {
            if let hook = clean(recentHookID) {
                if let h = byID[hook] {
                    trace.append("2. hook recente: \(hook) -> \"\(titled(h))\"")
                    consider(ResolvedConversation(id: h.id, title: h.displayTitle, source: .recentHook))
                } else {
                    trace.append("2. hook recente: \(hook) não corresponde a nenhum composerId")
                }
            } else {
                trace.append("2. hook recente: nenhum na janela de tempo")
            }
        }

        // 3. newest listable header
        if exhaustive || chosen == nil {
            if let h = headers.filter({ $0.isListable }).max(by: { $0.lastUpdatedAt < $1.lastUpdatedAt }) {
                trace.append("3. mais recente: \(h.id) -> \"\(titled(h))\"")
                consider(ResolvedConversation(id: h.id, title: h.displayTitle, source: .mostRecentHeader))
            } else {
                trace.append("3. mais recente: nenhuma conversa ativa nos cabeçalhos (\(headers.count) lidos)")
            }
        }

        // 4. Accessibility title
        if exhaustive || chosen == nil {
            if let title = clean(axTitle()) {
                let matches = headers.filter { $0.isListable && $0.name == title }
                if matches.count == 1 {
                    trace.append("4. Acessibilidade: \"\(title)\" -> \(matches[0].id)")
                    consider(ResolvedConversation(id: matches[0].id, title: title, source: .accessibilityTitle))
                } else {
                    trace.append("4. Acessibilidade: \"\(title)\" (\(matches.count) cabeçalhos com esse nome; vínculo só pelo título)")
                    consider(ResolvedConversation(id: nil, title: title, source: .accessibilityTitle))
                }
            } else {
                trace.append("4. Acessibilidade: nenhuma aba encontrada")
            }
        }
        return FocusResolution(conversation: chosen, trace: trace)
    }

    private static func clean(_ s: String?) -> String? {
        guard let t = s?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty else { return nil }
        return t
    }
}
