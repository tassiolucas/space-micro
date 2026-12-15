import SwiftUI
import SMCore

/// Ring colour per agent mode and per effort level, with optional per-model effort colours.
struct RingColorsView: View {
    @ObservedObject var app: AppModel
    @State private var model: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            card("Cores dos modos", rows: RingColors.modeOrder.map { ($0, CursorMode.named($0).label) },
                 color: { app.config.ringColors.mode($0) }, set: { app.setModeColor($0, for: $1) })
            effortCard
            Button("Restaurar cores padrão") { app.resetRingColors(); model = nil }
                .disabled(app.config.ringColors == .default)
        }
    }

    private var selectedModel: CursorModel? { app.effortModels.first { $0.id == model } }

    private var effortRows: [(String, String)] {
        let values = selectedModel?.effort?.values ?? RingColors.effortOrder
        return values.map { ($0, EffortParameter.label(for: $0)) }
    }

    @ViewBuilder private var effortCard: some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker("Modelo", selection: $model) {
                Text("Padrão (todos os modelos)").tag(String?.none)
                ForEach(app.effortModels, id: \.id) { Text($0.displayName).tag(Optional($0.id)) }
            }
            .labelsHidden()
            card("Cores do esforço", rows: effortRows,
                 color: { app.config.ringColors.effort($0, model: model) ?? 0xFFFFFF },
                 set: { app.setEffortColor($0, for: $1, model: model) })
            if let model, app.config.ringColors.hasModelColors(model) {
                Button("Usar padrão neste modelo") { app.clearEffortColors(model: model) }
            }
        }
    }

    private func card(_ title: String, rows: [(String, String)], color: @escaping (String) -> UInt32,
                      set: @escaping (UInt32, String) -> Void) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(text: title)
            RaisedCard {
                VStack(spacing: 6) {
                    ForEach(rows, id: \.0) { id, label in
                        HStack {
                            Text(label).font(.callout)
                            Spacer(minLength: 4)
                            ColorPicker(label, selection: Binding(
                                get: { PlasterTheme.color(color(id)) },
                                set: { if let rgb = PlasterTheme.rgb($0) { set(rgb, id) } }), supportsOpacity: false)
                                .labelsHidden()
                        }
                    }
                }
            }
        }
    }
}
