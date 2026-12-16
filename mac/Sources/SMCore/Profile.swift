import Foundation

/// Actions a key can be assigned to (the catalogue offered to the user).
public enum ActionID: String, Codable, CaseIterable, Sendable {
    case approve          // accept all (Cmd+Enter)
    case reject           // reject all (Cmd+Backspace)
    case modeNext         // next agent mode
    case effort           // cycle the model effort and open the knob window
    case dictate          // voice (Cmd+Shift+Space)
    case writeFocusChat   // focus the chat input (Cmd+L)
    case enter            // Return
    case cmdEnter         // Cmd+Return
    case sideChat         // new side chat (Cmd+Shift+S)
    case closeOrEscape    // Esc when a menu is open, otherwise close the focused tab (Cmd+W)
    case enterOrAddToChat // Add to Chat (Cmd+L) with text selected, otherwise Cmd+Return
    case modelPicker      // open Cursor's model picker
    case agentSlotFocus   // focus (tap) / bind (long press) an agent slot
    case customShortcut   // any shortcut text, e.g. "cmd+shift+k"
    case panelLeft        // joystick: toggle the left sidebar
    case panelRight       // joystick: toggle the right panel
    case modelPrev        // joystick: previous model in Cursor's picker
    case modelNext        // joystick: next model in Cursor's picker
    case scrollUp, scrollDown
    case arrowUp, arrowDown, arrowLeft, arrowRight
    case none

    /// Actions only the joystick offers.
    public static let joystickOnly: [ActionID] = [
        .panelLeft, .panelRight, .modelPrev, .modelNext, .scrollUp, .scrollDown,
        .arrowUp, .arrowDown, .arrowLeft, .arrowRight,
    ]

    /// pt-BR name for menus.
    public var label: String {
        switch self {
        case .approve: return "Aceitar tudo"
        case .reject: return "Rejeitar tudo"
        case .modeNext: return "Próximo modo"
        case .effort: return "Esforço"
        case .dictate: return "Voz"
        case .writeFocusChat: return "Escrever no chat (Cmd+L)"
        case .enter: return "Enter"
        case .cmdEnter: return "Cmd+Enter"
        case .sideChat: return "Chat lateral"
        case .closeOrEscape: return "Fechar aba / Esc"
        case .enterOrAddToChat: return "Enter / Add to Chat"
        case .modelPicker: return "Seletor de modelo"
        case .agentSlotFocus: return "Agente"
        case .customShortcut: return "Atalho próprio"
        case .panelLeft: return "Barra lateral esquerda"
        case .panelRight: return "Painel direito"
        case .modelPrev: return "Modelo anterior"
        case .modelNext: return "Modelo seguinte"
        case .scrollUp: return "Rolar para cima"
        case .scrollDown: return "Rolar para baixo"
        case .arrowUp: return "Seta para cima"
        case .arrowDown: return "Seta para baixo"
        case .arrowLeft: return "Seta para a esquerda"
        case .arrowRight: return "Seta para a direita"
        case .none: return "Nada"
        }
    }
}

/// What one control does and which colour its light has when it is lit by the profile.
public struct KeyAssignment: Codable, Equatable, Sendable {
    public var action: ActionID
    /// Only for `.customShortcut` (see `Shortcut`).
    public var shortcut: String?
    /// Only for `.agentSlotFocus`: 0...5. Agent keys default to their own index.
    public var slot: Int?
    /// Light colour when idle; nil = off. Effort and mode keys use the live colour instead.
    public var rgb: UInt32?

    public init(_ action: ActionID, shortcut: String? = nil, slot: Int? = nil, rgb: UInt32? = nil) {
        self.action = action; self.shortcut = shortcut; self.slot = slot; self.rgb = rgb
    }

    private enum CodingKeys: String, CodingKey { case action, shortcut, slot, rgb }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // An action this version does not know (written by a newer app) degrades to "none".
        let raw = try c.decodeIfPresent(String.self, forKey: .action) ?? ActionID.none.rawValue
        action = ActionID(rawValue: raw) ?? .none
        shortcut = try c.decodeIfPresent(String.self, forKey: .shortcut)
        slot = try c.decodeIfPresent(Int.self, forKey: .slot)
        rgb = try c.decodeIfPresent(UInt32.self, forKey: .rgb)
    }
}

/// An action ready to run, with every parameter resolved.
public enum ProfileCommand: Equatable, Sendable {
    case shortcut(String)
    case writeChat           // config.focusChat
    case modelPicker         // config.openModelPicker
    case modeNext
    case closeOrEscape
    case enterOrAddToChat
    case effort
    case focusSlot(Int)
    case panel(JoyDirection)   // left/right: toggle a side panel
    case model(JoyDirection)   // up/down: move in Cursor's live model picker
    case scroll(JoyDirection)  // up/down: scroll the chat
    case arrow(JoyDirection)
    case none
}

/// What the four joystick directions do in one profile.
public struct JoystickBinds: Codable, Equatable, Sendable {
    public var left: KeyAssignment
    public var right: KeyAssignment
    public var up: KeyAssignment
    public var down: KeyAssignment

    public init(left: KeyAssignment, right: KeyAssignment, up: KeyAssignment, down: KeyAssignment) {
        self.left = left; self.right = right; self.up = up; self.down = down
    }

    public static let factory = JoystickBinds(
        left: KeyAssignment(.panelLeft), right: KeyAssignment(.panelRight),
        up: KeyAssignment(.modelPrev), down: KeyAssignment(.modelNext))

    public subscript(direction: JoyDirection) -> KeyAssignment? {
        get {
            switch direction {
            case .left: return left
            case .right: return right
            case .up: return up
            case .down: return down
            case .center: return nil
            }
        }
        set {
            guard let newValue else { return }
            switch direction {
            case .left: left = newValue
            case .right: right = newValue
            case .up: up = newValue
            case .down: down = newValue
            case .center: break
            }
        }
    }
}

public enum ProfileControl {
    public static let keyCount = 13
}

/// One keyboard layout: 13 keys (AG00...AG05, ⚡ ✓ ⊗ ↗ 🎤 ✎ ↵) plus the knob click.
public struct Profile: Codable, Equatable, Sendable {
    public var name: String
    public var keys: [KeyAssignment]
    public var knobPress: KeyAssignment
    /// Fixed colour of the base LED ring (format v2), set only when the user picks one in the configuration
    /// window. nil (the default and every migrated profile) = the ring shows the current effort colour.
    public var ringRGB: UInt32?
    public var joystick: JoystickBinds
    /// The IDE this profile drives (what the keys act on).
    public var ide: IDETarget

    public init(name: String, keys: [KeyAssignment], knobPress: KeyAssignment, ringRGB: UInt32? = nil,
                joystick: JoystickBinds = .factory, ide: IDETarget = .cursor) {
        self.name = name
        self.keys = Profile.normalized(keys)
        self.knobPress = knobPress
        self.ringRGB = ringRGB
        self.joystick = joystick
        self.ide = ide
    }

    private enum CodingKeys: String, CodingKey { case name, keys, knobPress, ringRGB, joystick, ide }
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(name: try c.decode(String.self, forKey: .name),
                  keys: try c.decode([KeyAssignment].self, forKey: .keys),
                  knobPress: try c.decode(KeyAssignment.self, forKey: .knobPress),
                  ringRGB: try c.decodeIfPresent(UInt32.self, forKey: .ringRGB),
                  joystick: try c.decodeIfPresent(JoystickBinds.self, forKey: .joystick) ?? .factory,
                  ide: try c.decodeIfPresent(IDETarget.self, forKey: .ide) ?? .cursor)
    }

    static var defaultKeys: [KeyAssignment] {
        let agents = (0..<6).map { KeyAssignment(.agentSlotFocus, slot: $0) }
        let commands: [KeyAssignment] = [
            KeyAssignment(.modeNext), KeyAssignment(.approve), KeyAssignment(.closeOrEscape), KeyAssignment(.sideChat),
            KeyAssignment(.dictate), KeyAssignment(.writeFocusChat), KeyAssignment(.enterOrAddToChat),
        ]
        return agents + commands
    }

    /// The current Cursor map (what the app did before profiles existed).
    public static func cursorDefault(name: String) -> Profile {
        Profile(name: name, keys: defaultKeys, knobPress: KeyAssignment(.enter))
    }

    /// Always exactly 13 entries: missing ones come from the Cursor map, extras are dropped.
    static func normalized(_ keys: [KeyAssignment]) -> [KeyAssignment] {
        let defaults = defaultKeys
        return (0..<ProfileControl.keyCount).map { keys.indices.contains($0) ? keys[$0] : defaults[$0] }
    }

    public func assignment(forKey index: Int) -> KeyAssignment? {
        keys.indices.contains(index) ? keys[index] : nil
    }

    /// Resolves an assignment into something the app can run.
    public static func command(for assignment: KeyAssignment, keyIndex: Int? = nil) -> ProfileCommand {
        switch assignment.action {
        case .approve, .cmdEnter: return .shortcut("cmd+return")
        case .reject: return .shortcut("cmd+delete")
        case .modeNext: return .modeNext
        case .effort: return .effort
        case .dictate: return .shortcut("cmd+shift+space")
        case .writeFocusChat: return .writeChat
        case .enter: return .shortcut("return")
        case .sideChat: return .shortcut("cmd+shift+s")
        case .closeOrEscape: return .closeOrEscape
        case .enterOrAddToChat: return .enterOrAddToChat
        case .modelPicker: return .modelPicker
        case .agentSlotFocus:
            guard let slot = assignment.slot ?? keyIndex, (0..<6).contains(slot) else { return .none }
            return .focusSlot(slot)
        case .customShortcut:
            guard let text = assignment.shortcut, Shortcut(text) != nil else { return .none }
            return .shortcut(text)
        case .panelLeft: return .panel(.left)
        case .panelRight: return .panel(.right)
        case .modelPrev: return .model(.up)
        case .modelNext: return .model(.down)
        case .scrollUp: return .scroll(.up)
        case .scrollDown: return .scroll(.down)
        case .arrowUp: return .arrow(.up)
        case .arrowDown: return .arrow(.down)
        case .arrowLeft: return .arrow(.left)
        case .arrowRight: return .arrow(.right)
        case .none: return .none
        }
    }

    public func joystickCommand(_ direction: JoyDirection) -> ProfileCommand {
        joystick[direction].map { Profile.command(for: $0) } ?? .none
    }

    public func command(forKey index: Int) -> ProfileCommand {
        assignment(forKey: index).map { Profile.command(for: $0, keyIndex: index) } ?? .none
    }

    /// v4 → v5: keys still on the old factory action move to the new one; customised keys stay.
    func migratedToV5() -> Profile {
        var copy = self
        let moves: [(index: Int, old: ActionID, new: ActionID)] = [
            (6, .effort, .modeNext), (8, .reject, .closeOrEscape), (9, .modeNext, .sideChat), (12, .cmdEnter, .enterOrAddToChat),
        ]
        for move in moves where copy.keys.indices.contains(move.index) {
            let key = copy.keys[move.index]
            guard key.action == move.old, key.shortcut == nil, key.rgb == nil else { continue }
            copy.keys[move.index] = KeyAssignment(move.new)
        }
        return copy
    }

    public var knobCommand: ProfileCommand { Profile.command(for: knobPress) }
}

/// The three profiles of the device (firmware slots 1...3) and the file format that stores them.
public struct ProfileSet: Codable, Equatable, Sendable {
    public static let currentVersion = 5
    public static let profileCount = 3

    public var version: Int
    public var profiles: [Profile]

    public init(version: Int = ProfileSet.currentVersion, profiles: [Profile]) {
        self.version = version
        self.profiles = ProfileSet.normalized(profiles)
    }

    public static var `default`: ProfileSet {
        ProfileSet(profiles: (1...profileCount).map { Profile.cursorDefault(name: "Perfil \($0)") })
    }

    /// Profile for the firmware number 1...3 (out of range falls back to the first).
    public func profile(number n: Int) -> Profile {
        profiles[(1...Self.profileCount).contains(n) ? n - 1 : 0]
    }

    static func normalized(_ list: [Profile]) -> [Profile] {
        (0..<profileCount).map { i in
            list.indices.contains(i) ? list[i] : Profile.cursorDefault(name: "Perfil \(i + 1)")
        }
    }
}

public enum ProfileStore {
    public struct Loaded: Equatable, Sendable {
        public var set: ProfileSet
        /// True when the stored data was missing, old or broken and the set was rebuilt
        /// (the caller should save it back).
        public var migrated: Bool
    }

    public static func encode(_ set: ProfileSet) throws -> Data {
        let enc = JSONEncoder()
        enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try enc.encode(set)
    }

    /// Never fails: no data, broken JSON or a newer version gives the default Cursor map for all three.
    public static func load(_ data: Data?) -> Loaded {
        guard let data else { return Loaded(set: .default, migrated: true) }
        guard let decoded = try? JSONDecoder().decode(ProfileSet.self, from: data) else {
            return Loaded(set: .default, migrated: true)
        }
        if decoded.version > ProfileSet.currentVersion { return Loaded(set: .default, migrated: true) }
        // Decoding bypasses the initializers: rebuild so there are always 3 profiles of 13 keys.
        let rebuilt = decoded.profiles.map { Profile(name: $0.name, keys: $0.keys, knobPress: $0.knobPress, ringRGB: $0.ringRGB, joystick: $0.joystick, ide: $0.ide) }
            .map { decoded.version < 5 ? $0.migratedToV5() : $0 }
        let set = ProfileSet(profiles: rebuilt)
        let migrated = decoded.version < ProfileSet.currentVersion || decoded.profiles.count != ProfileSet.profileCount
            || decoded.profiles.contains { $0.keys.count != ProfileControl.keyCount }
        return Loaded(set: set, migrated: migrated)
    }
}

extension SMConfig {
    /// The Action to run for a resolved profile command. `.modeNext`, `.effort` and `.focusSlot`
    /// have their own flows in the app and return nil.
    public func action(for command: ProfileCommand) -> Action? {
        switch command {
        case .shortcut(let s): return .shortcut(s)
        case .writeChat: return focusChat
        case .modelPicker: return openModelPicker
        case .panel(.left): return toggleLeftPanel
        case .panel(.right): return toggleRightPanel
        case .modeNext, .closeOrEscape, .enterOrAddToChat, .effort, .focusSlot, .panel, .model, .scroll, .arrow, .none: return nil
        }
    }
}
