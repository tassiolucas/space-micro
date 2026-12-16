import SwiftUI
import ServiceManagement
import SMCore

/// Menu-bar panel in the "Branco Gesso" style (docs/design/app-config.md, section 5): header with the live
/// keyboard lights, profile switcher, live status card, permission alerts and plaster action rows.
/// Every label comes from `MenuBarModel` (SMCore); this view only lays it out and forwards intents.
struct MenuBarPanel: View {
    @EnvironmentObject var app: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var showsDiagnostics = false
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        let menu = app.menuBarModel
        VStack(alignment: .leading, spacing: 12) {
            MenuBarHeader(menu: menu, frame: app.lightFrame)
            profiles(menu)
            MenuStatusCard(menu: menu)
            ForEach(menu.alerts) { alert in
                MenuAlertCard(alert: alert) { app.requestAccessibility() }
            }
            actions(menu)
            if let note = menu.footerNote {
                Text(note).font(.caption).foregroundStyle(PlasterTheme.ink3).lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(width: MenuBarModel.panelWidth)
        .background(PlasterTheme.plaster0)
        .foregroundStyle(PlasterTheme.ink)
    }

    private func profiles(_ menu: MenuBarModel) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(text: MenuBarStrings.profilesSection)
            ProfileSegmented(items: menu.profileChips.map {
                ProfileSegmented.Item(number: $0.number, name: $0.name, selected: $0.isActive, activeOnDevice: $0.isActive)
            }, compact: true, onSelect: { app.selectProfile($0) })
            .disabled(!menu.status.deviceConnected)
            .opacity(menu.status.deviceConnected ? 1 : 0.55)
            if !menu.status.deviceConnected {
                Text(MenuBarStrings.profilesDisconnectedHint).font(.caption).foregroundStyle(PlasterTheme.ink3)
            }
        }
    }

    private func actions(_ menu: MenuBarModel) -> some View {
        VStack(spacing: 2) {
            PlasterActionRow(symbol: "slider.horizontal.3", title: MenuBarStrings.openConfig, trailing: "⌘,") {
                openWindow(id: "config")
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut(",", modifiers: .command)
            PlasterActionRow(symbol: "stethoscope", title: MenuBarStrings.diagnostics,
                             trailingSymbol: showsDiagnostics ? "chevron.down" : "chevron.right") {
                withAnimation(.easeOut(duration: 0.15)) { showsDiagnostics.toggle() }
            }
            .accessibilityValue(MenuBarStrings.disclosure(expanded: showsDiagnostics))
            if showsDiagnostics { diagnostics(menu) }
            Rectangle().fill(PlasterTheme.lineSoft).frame(height: 1).padding(.vertical, 4)
            PlasterActionRow(symbol: "power", title: MenuBarStrings.quit, trailing: "⌘Q") { NSApp.terminate(nil) }
                .keyboardShortcut("q", modifiers: .command)
        }
    }

    private func diagnostics(_ menu: MenuBarModel) -> some View {
        VStack(spacing: 1) {
            ForEach(menu.diagnostics) { item in
                if item.separatorBefore {
                    Rectangle().fill(PlasterTheme.lineSoft).frame(height: 1).padding(.vertical, 3)
                }
                diagnosticRow(item, menu: menu)
            }
        }
        .padding(6)
        .background(PlasterTheme.surface, in: RoundedRectangle(cornerRadius: PlasterTheme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: PlasterTheme.cardRadius).stroke(PlasterTheme.lineSoft))
    }

    @ViewBuilder private func diagnosticRow(_ item: MenuDiagnostic, menu: MenuBarModel) -> some View {
        let title = item.title(menu.input)
        if item == .syncPanel {
            SyncPanelToggleRow(panel: app.syncPanel, title: title, symbol: item.symbol)
        } else if item.isToggle {
            Toggle(isOn: $launchAtLogin) {
                Label(title, systemImage: item.symbol).font(.callout)
            }
            .toggleStyle(.switch).controlSize(.mini)
            .padding(.horizontal, 8).padding(.vertical, 4)
            .onChange(of: launchAtLogin) { _, on in setLaunchAtLogin(on) }
        } else if item.isInformational {
            Label(title, systemImage: item.symbol).font(.caption).foregroundStyle(PlasterTheme.ink3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8).padding(.vertical, 4)
        } else {
            PlasterActionRow(symbol: item.symbol, title: title, small: true) { app.runDiagnostic(item) }
        }
    }

    private func setLaunchAtLogin(_ on: Bool) {
        do {
            if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
        } catch {
            app.note("\(MenuBarStrings.loginError): \(error.localizedDescription)")
        }
    }
}

/// Logo mark, product name, connection dot + line, and the live keyboard lights.
private struct MenuBarHeader: View {
    let menu: MenuBarModel
    let frame: LightFrame

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable().interpolation(.high).frame(width: 34, height: 34)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(menu.title).font(.headline)
                HStack(spacing: 6) {
                    StatusDot(tone: menu.connectionTone)
                    Text(menu.connectionLine).font(.caption).foregroundStyle(PlasterTheme.ink2).lineLimit(1)
                }
                .accessibilityElement(children: .combine)
            }
            Spacer(minLength: 8)
            MiniDeviceView(frame: frame, dimmed: !menu.status.deviceConnected)
        }
    }
}

/// IDE, model, mode chip, effort scale and last hook, on a raised plaster card.
private struct MenuStatusCard: View {
    let menu: MenuBarModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            SectionLabel(text: MenuBarStrings.statusSection)
            RaisedCard {
                VStack(alignment: .leading, spacing: 7) {
                    row(MenuBarStrings.ide) { Text(menu.ideText) }
                    row(MenuBarStrings.model) { Text(menu.modelText) }
                    row(MenuBarStrings.mode) { modeChip }
                    row(MenuBarStrings.effort) { effort }
                    row(MenuBarStrings.lastHook) { Text(menu.lastHookText).foregroundStyle(PlasterTheme.ink2) }
                    if let hint = menu.cursorHint {
                        Text(hint).font(.caption).foregroundStyle(PlasterTheme.ink)
                            .padding(.horizontal, 8).padding(.vertical, 5)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PlasterTheme.warn.opacity(0.18), in: RoundedRectangle(cornerRadius: PlasterTheme.fieldRadius))
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private func row<V: View>(_ title: String, @ViewBuilder _ value: () -> V) -> some View {
        HStack(spacing: 8) {
            Text(title).font(.caption).foregroundStyle(PlasterTheme.ink3).frame(width: 74, alignment: .leading)
            value().font(.callout.weight(.medium)).lineLimit(1).truncationMode(.tail)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private var modeChip: some View {
        if let label = menu.modeText {
            Text(label).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 2)
                .background(Capsule().fill(PlasterTheme.color(menu.modeRGB)))
        } else {
            Text(MenuBarStrings.placeholder)
        }
    }

    private var effort: some View {
        HStack(spacing: 8) {
            if menu.effortPillCount > 0 {
                HStack(spacing: 3) {
                    ForEach(0..<menu.effortPillCount, id: \.self) { n in
                        Capsule().frame(width: 13, height: 6)
                            .foregroundStyle(n < menu.litEffortPills ? PlasterTheme.color(menu.effortPillRGB(n)) : PlasterTheme.line)
                    }
                }
                .accessibilityLabel(MenuBarStrings.effortPills(lit: menu.litEffortPills, of: menu.effortPillCount))
            }
            Text(menu.effortText)
        }
    }
}

/// Warn-tinted card for a missing permission; Accessibility gets a button.
private struct MenuAlertCard: View {
    let alert: MenuAlert
    let onAction: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if alert.hasAction {
                Button(alert.title, action: onAction).buttonStyle(.borderedProminent).controlSize(.small)
            } else {
                Text(alert.title).font(.callout.weight(.semibold))
            }
            Text(alert.detail).font(.caption).foregroundStyle(PlasterTheme.ink2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(PlasterTheme.warn.opacity(0.16), in: RoundedRectangle(cornerRadius: PlasterTheme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: PlasterTheme.cardRadius).stroke(PlasterTheme.warn.opacity(0.45)))
    }
}

/// Connection dot in the theme's status colours.
struct StatusDot: View {
    let tone: StatusTone
    var body: some View {
        Circle().frame(width: 8, height: 8)
            .foregroundStyle(tone == .ok ? PlasterTheme.ok : (tone == .warn ? PlasterTheme.warn : PlasterTheme.ink3))
            .overlay(Circle().stroke((tone == .ok ? PlasterTheme.ok : Color.clear).opacity(0.25), lineWidth: 3))
    }
}

/// "Mostrar painel de sincronia": observes the panel itself, so closing its window flips the switch back.
private struct SyncPanelToggleRow: View {
    @ObservedObject var panel: SyncPanelModel
    let title: String
    let symbol: String

    var body: some View {
        Toggle(isOn: $panel.visible) {
            Label(title, systemImage: symbol).font(.callout)
        }
        .toggleStyle(.switch).controlSize(.mini)
        .padding(.horizontal, 8).padding(.vertical, 4)
    }
}
