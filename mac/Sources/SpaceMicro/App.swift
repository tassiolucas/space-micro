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
    }
}

struct MenuView: View {
    @EnvironmentObject var model: AppModel
    @State private var launchAtLogin = SMAppService.mainApp.status == .enabled

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Divider()
            slotsList
            Divider()
            modelRow
            Divider()
            setup
            if !model.lastMessage.isEmpty {
                Text(model.lastMessage).font(.caption).foregroundStyle(.secondary).lineLimit(3)
            }
            Divider()
            HStack {
                Toggle("Abrir no login", isOn: $launchAtLogin)
                    .toggleStyle(.checkbox)
                    .onChange(of: launchAtLogin) { _, on in
                        do { if on { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() } }
                        catch { model.note("Login: \(error.localizedDescription)") }
                    }
                Spacer()
                Button("Sair") { NSApp.terminate(nil) }
            }
        }
        .padding(14)
        .frame(width: 360)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Space Micro").font(.headline)
            if let d = model.device {
                Label("\(d.product) · \(d.transport)" + (model.battery.map { " · \($0)%" } ?? ""), systemImage: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text("Firmware: \(model.firmware ?? "aguardando…")").font(.caption).foregroundStyle(.secondary)
            } else {
                Label("Teclado não encontrado (USB ou Bluetooth)", systemImage: "xmark.circle").foregroundStyle(.secondary)
            }
            Label(model.extensionConnected ? "Extensão do Cursor conectada" : "Extensão do Cursor desconectada",
                  systemImage: model.extensionConnected ? "link" : "link.badge.plus")
                .font(.caption).foregroundStyle(model.extensionConnected ? .primary : .secondary)
        }
    }

    private var slotsList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("Agentes (toque longo vincula a conversa em foco)").font(.caption).foregroundStyle(.secondary)
            ForEach(0..<6, id: \.self) { i in
                let slot = model.slots.slots[i]
                HStack {
                    Circle().fill(color(slot.status)).frame(width: 9, height: 9)
                    Text("\(i + 1)").monospacedDigit().foregroundStyle(.secondary)
                    Text(slot.status == .unbound ? "—" : (slot.title ?? ConversationTitle.placeholder)).lineLimit(1)
                    Spacer()
                    Text(statusText(slot.status)).font(.caption).foregroundStyle(.secondary)
                    if slot.status != .unbound {
                        Button { model.unbind(i) } label: { Image(systemName: "xmark") }.buttonStyle(.borderless)
                    }
                }
            }
        }
    }

    private var modelRow: some View {
        HStack {
            Text("Modelo (knob):").foregroundStyle(.secondary)
            Text(model.config.models.indices.contains(model.modelIndex) ? model.config.models[model.modelIndex].label : "—")
            Spacer()
        }
    }

    private var setup: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.accessibilityOK {
                Button("Permitir Acessibilidade…") { model.requestAccessibility() }
            }
            if !model.inputMonitoringOK {
                Text("Permita “Monitoramento de Entrada” para o Space Micro em Ajustes > Privacidade e Segurança.")
                    .font(.caption).foregroundStyle(.orange)
            }
            HStack {
                Button(model.hooksInstalled ? "Reinstalar hooks" : "Instalar hooks") { model.installHooks() }
                Button("Instalar extensão") { model.installExtension() }
            }
            HStack {
                Button("Editar config.json") { model.openConfig() }
                Button("Recarregar") { model.reloadConfig() }
            }
            Menu("Diagnóstico") {
                Button("Qual conversa está em foco? (copia o resultado)") { model.diagnoseFocus() }
                Button("Exportar árvore de Acessibilidade do Cursor") { model.exportAXTree() }
                Button("Listar comandos do Cursor (via extensão)") { model.discoverCommands() }
                Button("Bipar teclado") { model.beep(2200, 120) }
            }
        }
    }

    private func color(_ s: AgentStatus) -> Color {
        switch s {
        case .unbound: return .gray.opacity(0.3)
        case .idle: return .gray
        case .running: return .blue
        case .done: return .green
        case .seen: return .green.opacity(0.5)
        case .error: return .red
        }
    }

    private func statusText(_ s: AgentStatus) -> String {
        switch s {
        case .unbound: return ""
        case .idle: return "parado"
        case .running: return "rodando"
        case .done: return "terminou"
        case .seen: return "visto"
        case .error: return "erro"
        }
    }
}
