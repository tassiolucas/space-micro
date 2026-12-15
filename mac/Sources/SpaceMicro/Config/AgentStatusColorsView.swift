import SwiftUI
import SMCore

/// One colour per agent state; the animation of each state is fixed.
struct AgentStatusColorsView: View {
    @ObservedObject var app: AppModel

    private static let rows: [(status: AgentStatus, title: String)] = [
        (.running, "Construindo"), (.question, "Pergunta"), (.planReady, "Plano pronto"),
        (.done, "Concluído"), (.seen, "Visto"), (.error, "Erro"), (.idle, "Livre"),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                SectionLabel(text: "Cores dos estados")
                Spacer()
                Button("Restaurar padrão") { app.resetStatusColors() }
                    .disabled(app.config.statusColors == .default)
            }
            ForEach(Self.rows, id: \.status) { row in
                HStack(spacing: 8) {
                    Text(row.title).font(.callout)
                    Spacer(minLength: 4)
                    ColorPicker(row.title, selection: binding(row.status), supportsOpacity: false).labelsHidden()
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(PlasterTheme.surface, in: RoundedRectangle(cornerRadius: PlasterTheme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: PlasterTheme.cardRadius).stroke(PlasterTheme.line))
    }

    private func binding(_ status: AgentStatus) -> Binding<Color> {
        Binding(
            get: { PlasterTheme.color(app.config.statusColors[status] ?? 0xFFFFFF) },
            set: { if let rgb = PlasterTheme.rgb($0) { app.setStatusColor(rgb, for: status) } })
    }
}
