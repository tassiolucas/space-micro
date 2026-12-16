import SwiftUI
import ServiceManagement
import SMCore

@main
struct SpaceMicroApp: App {
    @StateObject private var model: AppModel = {
        let m = AppModel()
        m.start()
        return m
    }()

    var body: some Scene {
        MenuBarExtra {
            MenuView().environmentObject(model)
        } label: {
            Image(systemName: model.device == nil ? "keyboard" : "keyboard.fill")
        }
        .menuBarExtraStyle(.window)

        Window(ConfigStrings.windowTitle, id: "config") {
            ConfigWindow(app: model)
        }
        .defaultSize(width: 1100, height: 720)
    }
}

/// Minimal menu (design section 5): status line, model / mode / effort, open the window,
/// diagnostics and quit. Key mapping lives only in the configuration window.
struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.openWindow) private var openWindow
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(statusLine).font(.headline)
            VStack(alignment: .leading, spacing: 2) {
                readOnly("Último hook", model.lastHookNote)
                readOnly("Perfil", "\(model.activeProfile) · \(model.activeIDEName)")
                readOnly("Modelo", model.modelLabel ?? "—")
                readOnly("Modo", model.currentMode?.label ?? "—")
                readOnly("Esforço", model.effortSummary ?? "—")
            }
            if !model.accessibilityOK {
                Button("Permitir Acessibilidade…") { model.requestAccessibility() }
                Text("Sem isso o Cursor não recebe Enter, esforço, modo nem as outras teclas. Ative o Space Micro na lista que abrir.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !model.inputMonitoringOK {
                Text("Permita “Monitoramento de Entrada” para o Space Micro em Ajustes > Privacidade e Segurança.")
                    .font(.caption).foregroundStyle(.orange)
            }
            if !model.lastMessage.isEmpty {
                Text(model.lastMessage).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            Divider()
            Button(ConfigStrings.openConfig) {
                openWindow(id: "config")
                NSApp.activate(ignoringOtherApps: true)
            }
            .keyboardShortcut(",", modifiers: .command)
            diagnostics
            Divider()
            Button("Sair") { NSApp.terminate(nil) }
        }
        .padding(14)
        .frame(width: 300)
    }

    private var statusLine: String {
        let profile = model.profiles.profile(number: model.activeProfile).name
        guard let d = model.device else { return "Desconectado · \(profile)" }
        return "\(d.transport) · \(profile)" + (model.battery.map { " · \($0)%" } ?? "")
    }

    private func readOnly(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title + ":").foregroundStyle(.secondary)
            Text(value).lineLimit(1)
            Spacer()
        }
        .font(.callout)
    }

    private var diagnostics: some View {
        Menu("Diagnóstico") {
            Button(model.hooksInstalled ? "Reinstalar hooks" : "Instalar hooks") { model.installHooks() }
            Button("Instalar extensão") { model.installExtension() }
            Button("Editar config.json") { model.openConfig() }
            Button("Recarregar config.json") { model.reloadConfig() }
            Divider()
            Button("Qual conversa está em foco? (copia o resultado)") { model.diagnoseFocus() }
            Button(model.effortSourceText) {}.disabled(true)
            Button(EffortDiagnosticsStrings.copyLogMenu) { model.copyEffortLog() }
            Button("Exportar árvore de Acessibilidade do Cursor") { model.exportAXTree() }
            Button("Listar comandos do Cursor (via extensão)") { model.discoverCommands() }
            Button("Bipar teclado") { model.beep(2200, 120) }
            Divider()
            Toggle("Abrir no login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, on in
                    do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                    catch { model.note("Login: \(error.localizedDescription)") }
                }
        }
    }
}
