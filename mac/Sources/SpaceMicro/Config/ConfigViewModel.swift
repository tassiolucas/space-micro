import SwiftUI
import SMCore

/// Bridges the pure `ProfileEditor` to SwiftUI and to `AppModel` (autosave + live state).
/// No decisions live here: every edit is a `ProfileEditor` mutation followed by a save.
final class ConfigViewModel: ObservableObject {
    @Published private(set) var editor: ProfileEditor
    @Published var search = ""
    @Published var renaming = false
    @Published var renameText = ""
    let app: AppModel

    init(app: AppModel) {
        self.app = app
        self.editor = ProfileEditor(set: app.profiles, editing: app.activeProfile)
    }

    // MARK: Derived state

    var profile: Profile { editor.profile }
    var selection: ControlID? { editor.selection }
    var activeOnDevice: Int { app.activeProfile }
    var canActivate: Bool { editor.canActivate(activeOnDevice: app.activeProfile) }
    var caption: String { StatusStripModel.editingCaption(editing: editor.editing, activeOnDevice: app.activeProfile) }

    var status: StatusStripModel {
        let level = app.effortLevel
        return StatusStripModel(
            deviceName: app.device?.product, transport: app.device?.transport,
            cursorLinked: app.extensionConnected, modelLabel: app.modelLabel,
            modeLabel: app.currentMode?.label, modeRGB: app.modeRGB,
            effortIndex: level.index, effortCount: level.count, battery: app.battery,
            ideName: app.activeIDEName)
    }

    /// Lights as the device shows them now (live status, effort and mode colours).
    func ledRGB(for control: ControlID) -> UInt32? {
        switch control {
        case .ring: return profile.ringRGB ?? app.modeRGB
        case .key(let i) where i < 6:
            let light = KeyLights.agentLights(profile: profile, slots: app.slots, colors: app.config.statusColors)[i]
            return light.effect == 0 ? nil : light.rgb
        case .key(let i):
            guard let a = profile.assignment(forKey: i) else { return nil }
            return KeyLights.commandRGB(a, effortRGB: app.effortRGB, modeRGB: app.modeRGB)
        default: return nil
        }
    }

    // MARK: Intents

    func select(_ control: ControlID?) { editor.select(control); search = "" }
    func edit(profile n: Int) { editor.edit(profile: n); search = "" }
    func useOnKeyboard() { app.selectProfile(editor.editing) }

    func joystick(_ d: JoyDirection) -> KeyAssignment { editor.joystickAssignment(d) ?? KeyAssignment(.none) }
    func setJoystick(_ action: ActionID, _ d: JoyDirection) { mutate { $0.setJoystick(action, direction: d) } }
    func setJoystickShortcut(_ text: String, _ d: JoyDirection) { mutate { $0.setJoystickShortcut(text, direction: d) } }

    var ide: IDETarget { profile.ide }
    var frontApp: IDETarget? { app.frontAppTarget() }
    func runningApps() -> [IDETarget] { app.runningApps() }
    func setIDE(_ target: IDETarget) { mutate { $0.setIDE(target) } }

    func beginRename() { renameText = profile.name; renaming = true }
    func commitRename() { mutate { $0.rename(to: renameText) }; renaming = false }

    func setColor(_ rgb: UInt32?, for control: ControlID) { mutate { $0.setColor(rgb, for: control) } }
    func setAction(_ action: ActionID, for control: ControlID) { mutate { $0.setAction(action, for: control) } }
    func setShortcut(_ text: String, for control: ControlID) { mutate { $0.setShortcut(text, for: control) } }
    func setSlot(_ slot: Int, forKey i: Int) { mutate { $0.setSlot(slot, forKey: i) } }
    func reset(_ control: ControlID) { mutate { $0.reset(control) } }

    private func mutate(_ change: (inout ProfileEditor) -> Void) {
        change(&editor)
        app.updateProfiles(editor.set)   // autosave to profiles.json
    }
}
