import SwiftUI
import SMCore

/// The single configuration window: toolbar (profiles) -> status strip -> canvas | inspector.
struct ConfigWindow: View {
    @ObservedObject var app: AppModel
    @StateObject private var vm: ConfigViewModel

    init(app: AppModel) {
        self.app = app
        _vm = StateObject(wrappedValue: ConfigViewModel(app: app))
    }

    var body: some View {
        VStack(spacing: 0) {
            ProfileBar(vm: vm, app: app)
            StatusStripView(status: vm.status)
            HStack(spacing: 0) {
                canvas
                InspectorView(vm: vm, app: app)
            }
        }
        .frame(minWidth: 980, minHeight: 640)
        .background(PlasterTheme.plaster0)
        .foregroundStyle(PlasterTheme.ink)
    }

    private var canvas: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(ConfigStrings.hint).font(.caption).foregroundStyle(PlasterTheme.ink3)
                Spacer()
                Text(vm.caption).font(.caption).foregroundStyle(PlasterTheme.ink2)
                Button(ConfigStrings.useOnKeyboard) { vm.useOnKeyboard() }
                    .buttonStyle(.borderedProminent)
                    .disabled(!vm.canActivate || app.device == nil)
            }
            if !vm.status.cursorLinked { banner(ConfigStrings.openCursorBanner) }
            HStack(alignment: .top, spacing: 20) {
                VStack(spacing: 10) {
                    DeviceView(vm: vm, dimmed: app.device == nil)
                    legend
                }
                VStack(alignment: .leading, spacing: 12) {
                    if app.device == nil { banner(ConfigStrings.deviceMissingBanner) }
                    SlotsListView(app: app)
                    AgentStatusColorsView(app: app)
                    Text(ConfigStrings.touchTip).font(.caption).foregroundStyle(PlasterTheme.ink2)
                        .padding(12)
                        .overlay(RoundedRectangle(cornerRadius: PlasterTheme.cardRadius)
                            .stroke(PlasterTheme.line, style: StrokeStyle(lineWidth: 1, dash: [4, 3])))
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 22).padding(.vertical, 14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func banner(_ text: String) -> some View {
        Text(text).font(.caption).foregroundStyle(PlasterTheme.ink)
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(PlasterTheme.warn.opacity(0.18), in: RoundedRectangle(cornerRadius: PlasterTheme.fieldRadius))
    }

    private var legend: some View {
        HStack(spacing: 16) {
            HStack(spacing: 5) { Circle().fill(PlasterTheme.accent).frame(width: 9, height: 9); Text(ConfigStrings.legendCustomized) }
            HStack(spacing: 5) {
                RoundedRectangle(cornerRadius: 3).stroke(PlasterTheme.accent, lineWidth: 2).frame(width: 10, height: 10)
                Text(ConfigStrings.legendSelected)
            }
        }
        .font(.caption).foregroundStyle(PlasterTheme.ink2)
    }
}

/// Title, profile segmented control (green dot = active on the device) and rename.
struct ProfileBar: View {
    @ObservedObject var vm: ConfigViewModel
    @ObservedObject var app: AppModel

    var body: some View {
        HStack(spacing: 14) {
            Text(ConfigStrings.windowTitle).fontWeight(.semibold)
            Spacer()
            segmented
            Spacer()
            ideMenu
            if vm.renaming {
                TextField("", text: $vm.renameText).onSubmit(vm.commitRename)
                    .textFieldStyle(.roundedBorder).frame(width: 150)
                Button("OK", action: vm.commitRename)
            } else {
                Button(ConfigStrings.rename, action: vm.beginRename)
            }
        }
        .padding(.horizontal, 16).frame(height: 52)
        .background(LinearGradient(colors: [PlasterTheme.surface, PlasterTheme.plaster1], startPoint: .top, endPoint: .bottom))
        .overlay(alignment: .bottom) { Rectangle().fill(PlasterTheme.line).frame(height: 1) }
    }

    private var ideMenu: some View {
        Menu {
            if let front = vm.frontApp {
                Button("Usar o app da frente (\(front.name))") { vm.setIDE(front) }
                Divider()
            }
            ForEach(vm.runningApps(), id: \.bundleID) { target in
                Button {
                    vm.setIDE(target)
                } label: {
                    Text(target.bundleID == vm.ide.bundleID ? "✓ \(target.name)" : target.name)
                }
            }
        } label: {
            Text("IDE: \(vm.ide.name) · \(vm.ide.driver.label)")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("IDE que este perfil controla. O Cursor tem controle completo; as outras recebem atalhos.")
    }

    private var segmented: some View {
        HStack(spacing: 0) {
            ForEach(1...ProfileSet.profileCount, id: \.self) { n in
                let on = vm.editor.editing == n
                Button { vm.edit(profile: n) } label: {
                    HStack(spacing: 7) {
                        Text("\(n)").font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(on ? PlasterTheme.ink : PlasterTheme.ink3))
                        Text(vm.editor.set.profile(number: n).name).fontWeight(.medium)
                        if app.activeProfile == n {
                            Circle().fill(PlasterTheme.ok).frame(width: 6, height: 6)
                                .overlay(Circle().stroke(PlasterTheme.ok.opacity(0.25), lineWidth: 3))
                                .accessibilityLabel("Ativo no teclado")
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .foregroundStyle(on ? PlasterTheme.ink : PlasterTheme.ink2)
                    .background(RoundedRectangle(cornerRadius: 7).fill(on ? PlasterTheme.raised : Color.clear)
                        .shadow(color: .black.opacity(on ? 0.1 : 0), radius: 1, y: 1))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(on ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(PlasterTheme.plaster2, in: RoundedRectangle(cornerRadius: 9))
    }
}
