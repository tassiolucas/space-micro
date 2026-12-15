import Foundation

/// Um modelo do catálogo do Cursor: id interno e nome exibido no seletor.
public struct CursorModel: Equatable, Sendable {
    public let id: String
    public let displayName: String
    /// The parameter Cursor's "cycle model parameter" hotkey changes for this model (effort, reasoning…).
    public let effort: EffortParameter?

    public init(id: String, displayName: String, effort: EffortParameter? = nil) {
        self.id = id; self.displayName = displayName; self.effort = effort
    }
}

/// Modelos habilitados na página Models do Cursor, lidos do banco de configurações.
public struct CursorModelSettings: Equatable, Sendable {
    public let enabled: [String]
    public let catalog: [CursorModel]
    
    public init(enabled: [String], catalog: [CursorModel]) {
        self.enabled = enabled
        self.catalog = catalog
    }

    /// The catalog entry for a model id as stored in a conversation (tolerates variant suffixes).
    public func model(matching id: String?) -> CursorModel? {
        ModelIDMatcher.index(of: id, in: catalog.map(\.id)).map { catalog[$0] }
    }

    public static func parse(_ data: Data) -> CursorModelSettings? {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let ai = root["aiSettings"] as? [String: Any]
        let enabled = ai?["modelOverrideEnabled"] as? [String] ?? []
        let entries = root["availableDefaultModels2"] as? [[String: Any]] ?? []
        let catalog = entries.compactMap { entry -> CursorModel? in
            guard let id = entry["name"] as? String, let name = entry["clientDisplayName"] as? String else { return nil }
            return CursorModel(id: id, displayName: name, effort: EffortParameter.parse(modelEntry: entry))
        }
        return CursorModelSettings(enabled: enabled, catalog: catalog)
    }
}

/// Monta a lista do knob com os modelos habilitados, do mais leve ao mais pesado.
public enum CursorModelMenu {
    static let lightestFirst = ["auto-smart", "claude-haiku-5-5", "claude-sonnet-5-5", "claude-opus-5-5", "gemini-4-neon"]
    static let palette: [UInt32] = [0x22C55E, 0x06B6D4, 0x3B82F6, 0x8B5CF6, 0xEC4899, 0xF59E0B]

    public static func presets(for settings: CursorModelSettings) -> [ModelPreset] {
        let enabled = settings.enabled.compactMap { id in settings.catalog.first { $0.id == id } }
        let ordered = enabled.enumerated()
            .sorted { rank($0.element.id, $0.offset) < rank($1.element.id, $1.offset) }
            .map(\.element)
        return ordered.enumerated().map { i, model in
            ModelPreset(label: model.displayName, search: model.displayName, rgb: palette[i % palette.count], id: model.id)
        }
    }

    private static func rank(_ id: String, _ catalogIndex: Int) -> Int {
        lightestFirst.firstIndex(of: id) ?? (lightestFirst.count + catalogIndex)
    }
}
