import Combine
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
    private var appChanges: AnyCancellable?

    init(app: AppModel) {
        self.app = app
        self.editor = ProfileEditor(set: app.profiles, editing: app.activeProfile)
        // The device view renders live state (light frame, slots): re-render whenever the app changes.
        appChanges = app.objectWillChange.sink { [weak self] _ in self?.objectWillChange.send() }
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
            effortIndex: level.index, effortCount: level.count,
            effortLevelColors: app.effortLevelColors, battery: app.battery,
            ideName: app.activeIDEName)
    }

    /// Light of a control exactly as the keyboard shows it now (the frame the app sends to the device).
    func light(for control: ControlID) -> LightSpec {
        let frame = app.lightFrame
        switch control {
        case .ring: return frame.ring
        case .key(let i): return frame.key(i)
        default: return .off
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
