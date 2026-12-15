import Foundation

/// Modo do agente no Cursor (`unifiedMode` da conversa) e a cor que o teclado mostra para ele.
public struct CursorMode: Equatable, Sendable {
    public let id: String
    public let label: String
    public let rgb: UInt32

    static let known: [String: CursorMode] = [
        "agent": CursorMode(id: "agent", label: "Agent", rgb: 0x22C55E),
        "plan": CursorMode(id: "plan", label: "Plan", rgb: 0x3B82F6),
        "chat": CursorMode(id: "chat", label: "Ask", rgb: AgentStatusColors.yellow),
        "debug": CursorMode(id: "debug", label: "Debug", rgb: 0xEF4444),
        "multitask": CursorMode(id: "multitask", label: "Multitask", rgb: 0x8B5CF6),
        "spec": CursorMode(id: "spec", label: "Spec", rgb: 0xF59E0B),
    ]
    public static let cycleOrder = ["plan", "chat", "multitask", "debug"]
    static let modeCommands: [String: [String]] = [
        "plan": ["composerMode.plan"],
        "chat": ["composerMode.chat"],
        "multitask": ["glass.changeToMultitask", "composerMode.multitask"],
        "debug": ["composerMode.debug"],
    ]

    public static func next(after id: String?) -> CursorMode {
        guard let id, let index = cycleOrder.firstIndex(of: id) else { return named(cycleOrder[0]) }
        return named(cycleOrder[(index + 1) % cycleOrder.count])
    }

    public var commands: [String] { Self.modeCommands[id] ?? [] }

    static let unknownRGB: UInt32 = 0x94A3B8

    public static func named(_ id: String) -> CursorMode {
        known[id] ?? CursorMode(id: id, label: id.capitalized, rgb: unknownRGB)
    }
}
