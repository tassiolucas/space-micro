import Foundation

/// Uma ação que o app executa no Mac. Configurável em config.json.
public enum Action: Codable, Equatable, Sendable {
    /// Atalho de teclado, ex.: "cmd+t", "shift+tab", "cmd+opt+/", "esc".
    case shortcut(String)
    /// Comando do Cursor executado pela extensão ponte (ex.: "workbench.action.chat.newChat").
    case cursorCommand(String)
    /// Vários passos em ordem (ex.: abrir seletor de modelo, digitar, Enter).
    case sequence([Action])
    /// Digita um texto.
    case type(String)
    /// Espera alguns milissegundos dentro de uma sequência.
    case wait(Int)
    case none

    private enum K: String, CodingKey { case shortcut, cursorCommand, sequence, type, wait, none }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: K.self)
        if let v = try c.decodeIfPresent(String.self, forKey: .shortcut) { self = .shortcut(v) }
        else if let v = try c.decodeIfPresent(String.self, forKey: .cursorCommand) { self = .cursorCommand(v) }
        else if let v = try c.decodeIfPresent([Action].self, forKey: .sequence) { self = .sequence(v) }
        else if let v = try c.decodeIfPresent(String.self, forKey: .type) { self = .type(v) }
        else if let v = try c.decodeIfPresent(Int.self, forKey: .wait) { self = .wait(v) }
        else { self = .none }
    }
    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: K.self)
        switch self {
        case .shortcut(let v): try c.encode(v, forKey: .shortcut)
        case .cursorCommand(let v): try c.encode(v, forKey: .cursorCommand)
        case .sequence(let v): try c.encode(v, forKey: .sequence)
        case .type(let v): try c.encode(v, forKey: .type)
        case .wait(let v): try c.encode(v, forKey: .wait)
        case .none: try c.encode(true, forKey: .none)
        }
    }
}

/// Um modelo da lista do knob, do mais leve para o mais pesado.
public struct ModelPreset: Codable, Equatable, Sendable {
    public var label: String     // o que aparece no menu
    public var search: String    // o que digitar no seletor de modelos do Cursor
    public var rgb: UInt32       // cor do anel de LEDs
    public var id: String?       // id interno no Cursor, usado para sincronizar com o modelo em uso
    public init(label: String, search: String, rgb: UInt32, id: String? = nil) {
        self.label = label; self.search = search; self.rgb = rgb; self.id = id
    }
}

public enum JoystickMode: String, Codable, Sendable { case auto, arrows, scroll }

public struct CommandKey: Codable, Equatable, Sendable {
    public var label: String
    public var action: Action
    public init(_ label: String, _ action: Action) { self.label = label; self.action = action }
}

public struct SMConfig: Codable, Equatable, Sendable {
    public var version = 1
    /// Legado: o que cada tecla faz agora vem do perfil ativo (`Profile`). ACT06...ACT12: ⚡ ✓ ⊗ ↗ 🎤 ✎ ↵
    public var commandKeys: [CommandKey]
    public var models: [ModelPreset]
    /// Abre o seletor de modelos do Cursor; depois o app digita `search` e Enter.
    public var openModelPicker: Action
    public var modelApplyDelayMs = 450
    public var invertEncoder = false
    public var longPressMs = 600
    public var joystickMode: JoystickMode = .auto
    public var scrollLinesPerTick = 3
    public var scrollRepeatMs = 90
    public var knobPress: Action = .shortcut("return")
    /// ⚡ + knob: cicla o parâmetro (esforço) do modelo.
    public var cycleParameter: Action = .shortcut("ctrl+alt+shift+e")
    /// Tecla de modo (↗ no perfil padrão): cicla os modos do agente, um passo por clique.
    public var cycleMode: Action = .shortcut("ctrl+alt+shift+m")
    /// Foca o campo do chat (mantido no config para compatibilidade).
    public var focusChat: Action = .shortcut("cmd+l")
    /// Joystick para a esquerda/direita (modo auto, sem touch): alterna a barra lateral e o painel direito.
    public var joystickTogglesPanels = true
    public var toggleLeftPanel: Action = .shortcut("ctrl+alt+shift+b")
    public var toggleRightPanel: Action = .shortcut("ctrl+alt+shift+p")
    /// Esforço pelo knob: tenta escolher o nível direto (classic: `setModelParams`; Agents: seletor via
    /// Acessibilidade) antes de ciclar passo a passo. Desligue se o seletor incomodar.
    public var effortDirectSelect = true
    /// Bundle IDs aceitos como "Cursor".
    public var cursorBundleIDs = ["com.todesktop.230313mzl4w4u92"]
    /// Só reage quando o Cursor está em primeiro plano (exceto LEDs).
    public var onlyWhenCursorFrontmost = true
    /// Usar o teclado com outro app na frente traz para a frente a IDE do perfil ativo.
    public var activateIDEOnInput = true
    public var statusColors = AgentStatusColors.default
    public var ringColors = RingColors.default

    public init(commandKeys: [CommandKey], models: [ModelPreset], openModelPicker: Action) {
        self.commandKeys = commandKeys; self.models = models; self.openModelPicker = openModelPicker
    }

    public static let `default` = SMConfig(
        commandKeys: [
            CommandKey("⚡ Esforço (depois gire o knob)", .none),
            CommandKey("✓ Aceitar tudo", .shortcut("cmd+return")),
            CommandKey("⊗ Rejeitar tudo", .shortcut("cmd+delete")),
            CommandKey("↗ Próximo modo do agente", .shortcut("ctrl+alt+shift+m")),
            CommandKey("🎤 Voz", .shortcut("cmd+shift+space")),
            CommandKey("✎ Focar chat", .shortcut("cmd+l")),
            CommandKey("↵ Prosseguir (Cmd+Enter)", .shortcut("cmd+return")),
        ],
        // Fallback: o app usa os modelos habilitados no Cursor (CursorModelMenu) quando consegue lê-los.
        models: [
            ModelPreset(label: "Auto", search: "Auto", rgb: 0x22C55E),
            ModelPreset(label: "Rápido", search: "composer", rgb: 0x06B6D4),
            ModelPreset(label: "Sonnet", search: "sonnet", rgb: 0x3B82F6),
            ModelPreset(label: "Sonnet Thinking", search: "sonnet thinking", rgb: 0x8B5CF6),
            ModelPreset(label: "Opus / Max", search: "opus", rgb: 0xEC4899),
        ],
        openModelPicker: .shortcut("cmd+/")
    )

    public static func load(from url: URL) -> SMConfig {
        guard let data = try? Data(contentsOf: url) else { return .default }
        return (try? JSONDecoder().decode(SMConfig.self, from: data)) ?? .default
    }
    public func save(to url: URL) throws {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try enc.encode(self).write(to: url, options: .atomic)
    }
}

/// "cmd+shift+t" -> modificadores + tecla. Nomes de tecla em minúsculas.
public struct Shortcut: Equatable, Sendable {
    public struct Modifiers: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let cmd = Modifiers(rawValue: 1), shift = Modifiers(rawValue: 2)
        public static let opt = Modifiers(rawValue: 4), ctrl = Modifiers(rawValue: 8)
    }
    public var modifiers: Modifiers
    public var key: String

    public init?(_ text: String) {
        var mods: Modifiers = []
        var key: String?
        var body = text.lowercased()
        if body.hasSuffix("++") { key = "+"; body.removeLast(2) }   // "cmd++" = Cmd e a tecla +
        for raw in body.split(separator: "+") {
            let part = raw.trimmingCharacters(in: .whitespaces)
            switch part {
            case "cmd", "command", "⌘": mods.insert(.cmd)
            case "shift", "⇧": mods.insert(.shift)
            case "opt", "option", "alt", "⌥": mods.insert(.opt)
            case "ctrl", "control", "⌃": mods.insert(.ctrl)
            default: key = part
            }
        }
        guard let key, !key.isEmpty else { return nil }
        self.modifiers = mods
        self.key = key
    }
}

// Decodificação tolerante: chaves ausentes no config.json usam o padrão.
extension SMConfig {
    private enum CodingKeys: String, CodingKey {
        case version, commandKeys, models, openModelPicker, modelApplyDelayMs, invertEncoder, longPressMs
        case joystickMode, scrollLinesPerTick, scrollRepeatMs, knobPress, cursorBundleIDs, onlyWhenCursorFrontmost, activateIDEOnInput
        case cycleParameter, cycleMode, focusChat, statusColors, ringColors
        case joystickTogglesPanels, toggleLeftPanel, toggleRightPanel, effortDirectSelect
    }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = SMConfig.default
        self.init(commandKeys: try c.decodeIfPresent([CommandKey].self, forKey: .commandKeys) ?? d.commandKeys,
                  models: try c.decodeIfPresent([ModelPreset].self, forKey: .models) ?? d.models,
                  openModelPicker: try c.decodeIfPresent(Action.self, forKey: .openModelPicker) ?? d.openModelPicker)
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? d.version
        modelApplyDelayMs = try c.decodeIfPresent(Int.self, forKey: .modelApplyDelayMs) ?? d.modelApplyDelayMs
        invertEncoder = try c.decodeIfPresent(Bool.self, forKey: .invertEncoder) ?? d.invertEncoder
        longPressMs = try c.decodeIfPresent(Int.self, forKey: .longPressMs) ?? d.longPressMs
        joystickMode = try c.decodeIfPresent(JoystickMode.self, forKey: .joystickMode) ?? d.joystickMode
        scrollLinesPerTick = try c.decodeIfPresent(Int.self, forKey: .scrollLinesPerTick) ?? d.scrollLinesPerTick
        scrollRepeatMs = try c.decodeIfPresent(Int.self, forKey: .scrollRepeatMs) ?? d.scrollRepeatMs
        knobPress = try c.decodeIfPresent(Action.self, forKey: .knobPress) ?? d.knobPress
        cycleParameter = try c.decodeIfPresent(Action.self, forKey: .cycleParameter) ?? d.cycleParameter
        cycleMode = try c.decodeIfPresent(Action.self, forKey: .cycleMode) ?? d.cycleMode
        focusChat = try c.decodeIfPresent(Action.self, forKey: .focusChat) ?? d.focusChat
        joystickTogglesPanels = try c.decodeIfPresent(Bool.self, forKey: .joystickTogglesPanels) ?? d.joystickTogglesPanels
        toggleLeftPanel = try c.decodeIfPresent(Action.self, forKey: .toggleLeftPanel) ?? d.toggleLeftPanel
        toggleRightPanel = try c.decodeIfPresent(Action.self, forKey: .toggleRightPanel) ?? d.toggleRightPanel
        effortDirectSelect = try c.decodeIfPresent(Bool.self, forKey: .effortDirectSelect) ?? d.effortDirectSelect
        cursorBundleIDs = try c.decodeIfPresent([String].self, forKey: .cursorBundleIDs) ?? d.cursorBundleIDs
        onlyWhenCursorFrontmost = try c.decodeIfPresent(Bool.self, forKey: .onlyWhenCursorFrontmost) ?? d.onlyWhenCursorFrontmost
        activateIDEOnInput = try c.decodeIfPresent(Bool.self, forKey: .activateIDEOnInput) ?? d.activateIDEOnInput
        statusColors = try c.decodeIfPresent(AgentStatusColors.self, forKey: .statusColors) ?? d.statusColors
        ringColors = try c.decodeIfPresent(RingColors.self, forKey: .ringColors) ?? d.ringColors
    }
}
