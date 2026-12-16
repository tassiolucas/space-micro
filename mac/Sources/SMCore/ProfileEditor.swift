import Foundation

/// Edit state of the configuration window: which profile is being edited and which control is
/// selected, plus every edit as a pure mutation. The app wraps this in an ObservableObject and
/// saves `set` after each change (autosave).
public struct ProfileEditor: Equatable, Sendable {
    public static let maxNameLength = 24

    public private(set) var set: ProfileSet
    public private(set) var editing: Int
    public private(set) var selection: ControlID?

    public init(set: ProfileSet, editing: Int = 1, selection: ControlID? = nil) {
        self.set = set
        self.editing = (1...ProfileSet.profileCount).contains(editing) ? editing : 1
        self.selection = selection
    }

    public var profile: Profile { get { set.profile(number: editing) } }

    // MARK: Navigation

    /// Clicking a profile only edits it; it never changes the device.
    public mutating func edit(profile n: Int) {
        guard (1...ProfileSet.profileCount).contains(n) else { return }
        editing = n
    }

    public mutating func select(_ control: ControlID?) {
        if case .key(let i)? = control, !(0..<ProfileControl.keyCount).contains(i) { return }
        selection = control
    }

    /// "Usar no teclado" is enabled only when the edited profile is not the one on the device.
    public func canActivate(activeOnDevice: Int) -> Bool { editing != activeOnDevice }

    // MARK: Reading

    public func assignment(for control: ControlID) -> KeyAssignment? {
        switch control {
        case .key(let i): return profile.assignment(forKey: i)
        case .knob: return profile.knobPress
        default: return nil
        }
    }

    /// True when the control differs from the factory Cursor map (blue dot on the device).
    public func isCustomized(_ control: ControlID) -> Bool {
        let factory = Profile.cursorDefault(name: "")
        switch control {
        case .key(let i): return profile.assignment(forKey: i) != factory.assignment(forKey: i)
        case .knob: return profile.knobPress != factory.knobPress
        case .ring: return profile.ringRGB != nil
        case .joystick: return profile.joystick != factory.joystick
        case .touch: return false
        }
    }

    public func joystickAssignment(_ direction: JoyDirection) -> KeyAssignment? { profile.joystick[direction] }

    /// Colour chosen for a control; nil = none chosen (automatic for the ring, live status for agent keys).
    public func chosenColor(for control: ControlID) -> UInt32? {
        control == .ring ? profile.ringRGB : assignment(for: control)?.rgb
    }

    // MARK: Editing

    public mutating func rename(to raw: String) {
        let editingNumber = editing
        update { $0.name = Self.sanitizedName(raw, number: editingNumber) }
    }

    /// Trimmed, limited, never empty ("Perfil N" when blank).
    public static func sanitizedName(_ raw: String, number: Int) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "Perfil \(number)" }
        return String(trimmed.prefix(maxNameLength))
    }

    /// nil colour on a key = automatic/off; on the ring = back to showing the effort colour.
    public mutating func setColor(_ rgb: UInt32?, for control: ControlID) {
        let value = rgb.map { $0 & 0xFFFFFF }
        switch control {
        case .ring: update { $0.ringRGB = value }
        case .key(let i): updateKey(i) { $0.rgb = value }
        default: break
        }
    }

    /// Changes the function of a key or of the knob click, keeping its colour.
    public mutating func setAction(_ action: ActionID, for control: ControlID) {
        switch control {
        case .key(let i):
            updateKey(i) { Self.apply(action, to: &$0, defaultSlot: i < 6 ? i : 0) }
        case .knob:
            guard FunctionCatalogue.offers(action, on: .knob) else { return }
            update { Self.apply(action, to: &$0.knobPress, defaultSlot: 0) }
        default: break
        }
    }

    public mutating func setIDE(_ ide: IDETarget) { update { $0.ide = ide } }

    public mutating func setJoystick(_ action: ActionID, direction: JoyDirection) {
        guard FunctionCatalogue.offers(action, on: .joystick), var a = profile.joystick[direction] else { return }
        Self.apply(action, to: &a, defaultSlot: 0)
        update { $0.joystick[direction] = a }
    }

    public mutating func setJoystickShortcut(_ text: String, direction: JoyDirection) {
        guard var a = profile.joystick[direction] else { return }
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        a.shortcut = trimmed.isEmpty ? nil : trimmed
        update { $0.joystick[direction] = a }
    }

    public mutating func setShortcut(_ text: String, for control: ControlID) {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        switch control {
        case .key(let i): updateKey(i) { $0.shortcut = trimmed.isEmpty ? nil : trimmed }
        case .knob: update { $0.knobPress.shortcut = trimmed.isEmpty ? nil : trimmed }
        default: break
        }
    }

    /// Slot for `.agentSlotFocus` on a key (0...5).
    public mutating func setSlot(_ slot: Int, forKey index: Int) {
        guard (0..<6).contains(slot) else { return }
        updateKey(index) { $0.slot = slot }
    }

    /// "Restaurar padrão" for one control (function and colour).
    public mutating func reset(_ control: ControlID) {
        let factory = Profile.cursorDefault(name: "")
        switch control {
        case .key(let i):
            if let original = factory.assignment(forKey: i) { updateKey(i) { $0 = original } }
        case .knob: update { $0.knobPress = factory.knobPress }
        case .ring: update { $0.ringRGB = nil }
        case .joystick: update { $0.joystick = factory.joystick }
        case .touch: break
        }
    }

    // MARK: Private

    private static func apply(_ action: ActionID, to a: inout KeyAssignment, defaultSlot: Int) {
        a.action = action
        if action != .customShortcut { a.shortcut = nil }
        if action == .agentSlotFocus { a.slot = a.slot ?? defaultSlot } else { a.slot = nil }
    }

    private mutating func updateKey(_ index: Int, _ change: (inout KeyAssignment) -> Void) {
        guard (0..<ProfileControl.keyCount).contains(index) else { return }
        update { change(&$0.keys[index]) }
    }

    private mutating func update(_ change: (inout Profile) -> Void) {
        var profiles = set.profiles
        change(&profiles[editing - 1])
        set = ProfileSet(profiles: profiles)
    }
}
