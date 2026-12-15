import SwiftUI
import SMCore

/// Right panel: changes with the selection; colour section first for every control with an LED.
struct InspectorView: View {
    @ObservedObject var vm: ConfigViewModel
    @ObservedObject var app: AppModel

    var body: some View {
        VStack(spacing: 0) {
            if let control = vm.selection {
                header(control)
                Divider().overlay(PlasterTheme.lineSoft)
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) { content(control) }
                        .padding(.horizontal, 18).padding(.vertical, 14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                footer(control)
            } else {
                empty
            }
        }
        .frame(width: PlasterTheme.inspectorWidth)
        .background(PlasterTheme.surface)
        .overlay(alignment: .leading) { Rectangle().fill(PlasterTheme.line).frame(width: 1) }
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Text(ConfigStrings.emptyInspectorTitle).font(.headline)
            Text(ConfigStrings.emptyInspectorBody).font(.caption).foregroundStyle(PlasterTheme.ink3).multilineTextAlignment(.center)
        }
        .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func header(_ control: ControlID) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(ConfigStrings.title(for: control)).font(.headline)
            Text(ConfigStrings.inspectorSubtitle(for: control, profile: vm.editor.editing))
                .font(.caption).foregroundStyle(PlasterTheme.ink3)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.top, 16).padding(.bottom, 12)
    }

    private func footer(_ control: ControlID) -> some View {
        HStack {
            Text(ConfigStrings.autosaved).font(.caption).foregroundStyle(PlasterTheme.ink3)
            Spacer()
            if control != .touch {
                Button(ConfigStrings.restoreDefault) { vm.reset(control) }
                    .disabled(!vm.editor.isCustomized(control))
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 10)
        .overlay(alignment: .top) { Rectangle().fill(PlasterTheme.lineSoft).frame(height: 1) }
    }

    // MARK: Content per control

    @ViewBuilder private func content(_ control: ControlID) -> some View {
        switch control {
        case .ring:
            RingColorsView(app: app)
        case .key(let i):
            keyContent(control, index: i)
        case .knob:
            infoRow(ConfigStrings.knobRotate, ConfigStrings.knobRotateInfo)
            section(ConfigStrings.knobClick) { actionEditor(control) }
        case .joystick:
            Text(ConfigStrings.joystickInfo).font(.callout).foregroundStyle(PlasterTheme.ink2)
            ForEach(Self.joystickDirections, id: \.0) { direction in joystickSection(direction.0, title: direction.1) }
        case .touch:
            infoRow(ConfigStrings.touchHold, ConfigStrings.touchHoldInfo)
            infoRow(ConfigStrings.touchLong, ConfigStrings.touchLongInfo)
        }
    }

    @ViewBuilder private func keyContent(_ control: ControlID, index i: Int) -> some View {
        let assignment = vm.editor.assignment(for: control) ?? KeyAssignment(.none)
        section(ConfigStrings.functionSection) { actionEditor(control, showsSearch: i >= 6) }
        if assignment.action == .agentSlotFocus { slotSection(control, index: i, assignment) }
    }

    /// Function list plus the shortcut field when the custom shortcut is chosen.
    @ViewBuilder private func actionEditor(_ control: ControlID, showsSearch: Bool = true) -> some View {
        let assignment = vm.editor.assignment(for: control) ?? KeyAssignment(.none)
        FunctionPicker(vm: vm, control: control, selected: assignment.action, showsSearch: showsSearch)
        if assignment.action == .customShortcut {
            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(text: ConfigStrings.shortcutSection)
                TextField(ConfigStrings.shortcutPlaceholder, text: Binding(
                    get: { assignment.shortcut ?? "" },
                    set: { vm.setShortcut($0, for: control) }))
                    .textFieldStyle(.roundedBorder)
                if let text = assignment.shortcut, !text.isEmpty, Shortcut(text) == nil {
                    Text("Atalho inválido").font(.caption).foregroundStyle(PlasterTheme.warn)
                }
            }
        }
    }

    private static let joystickDirections: [(JoyDirection, String)] = [
        (.left, "Esquerda"), (.right, "Direita"), (.up, "Cima"), (.down, "Baixo"),
    ]

    @ViewBuilder private func joystickSection(_ direction: JoyDirection, title: String) -> some View {
        let assignment = vm.joystick(direction)
        let actions = FunctionCatalogue.groups(for: .joystick).flatMap(\.actions)
        section(title) {
            Picker("", selection: Binding(get: { assignment.action }, set: { vm.setJoystick($0, direction) })) {
                ForEach(actions, id: \.self) { Text($0.label).tag($0) }
            }
            .labelsHidden()
            if assignment.action == .customShortcut {
                TextField(ConfigStrings.shortcutPlaceholder, text: Binding(
                    get: { assignment.shortcut ?? "" },
                    set: { vm.setJoystickShortcut($0, direction) }))
                    .textFieldStyle(.roundedBorder)
                if let text = assignment.shortcut, !text.isEmpty, Shortcut(text) == nil {
                    Text("Atalho inválido").font(.caption).foregroundStyle(PlasterTheme.warn)
                }
            }
        }
    }

    @ViewBuilder private func slotSection(_ control: ControlID, index i: Int, _ a: KeyAssignment) -> some View {
        let slot = a.slot ?? i
        section(ConfigStrings.slotSection) {
            Picker("", selection: Binding(get: { slot }, set: { vm.setSlot($0, forKey: i) })) {
                ForEach(0..<6, id: \.self) { Text(String(format: "AG%02d", $0)).tag($0) }
            }
            .labelsHidden().pickerStyle(.segmented)
        }
        if (0..<6).contains(slot) {
            let s = app.slots.slots[slot]
            section(ConfigStrings.boundConversation) {
                RaisedCard {
                    HStack(spacing: 10) {
                        Circle().fill(PlasterTheme.color(ConfigStrings.slotStatusRGB(s.status))).frame(width: 9, height: 9)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(s.status == .unbound ? ConfigStrings.freeSlot : (s.title ?? ConversationTitle.placeholder))
                                .lineLimit(2).fontWeight(.medium)
                            if s.status != .unbound {
                                Text(ConfigStrings.slotStatus(s.status)).font(.caption).foregroundStyle(PlasterTheme.ink3)
                            }
                        }
                        Spacer(minLength: 0)
                        if s.status != .unbound { Button(ConfigStrings.unbind) { app.unbind(slot) } }
                    }
                }
            }
        }
    }

    private func section<C: View>(_ title: String, @ViewBuilder _ body: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 7) { SectionLabel(text: title); body() }
    }

    private func infoRow(_ title: String, _ detail: String) -> some View {
        section(title) {
            RaisedCard { Text(detail).font(.callout).foregroundStyle(PlasterTheme.ink2).frame(maxWidth: .infinity, alignment: .leading) }
        }
    }
}
