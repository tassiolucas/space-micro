import SwiftUI
import SMCore

/// Connection, Cursor link, model, mode pill, effort pills and battery.
struct StatusStripView: View {
    let status: StatusStripModel

    var body: some View {
        HStack(spacing: 0) {
            item(ConfigStrings.statusConnection) { dot(status.connectionTone); Text(status.connectionText) }
            item("IDE") { Text(status.ideName ?? "—") }
            item(ConfigStrings.statusCursor) { dot(status.cursorTone); Text(status.cursorText) }
            item(ConfigStrings.statusModel) { Text(status.modelLabel ?? "—") }
            item(ConfigStrings.statusMode) { modePill }
            item(ConfigStrings.statusEffort) { effort }
            Spacer(minLength: 0)
            if let battery = status.batteryText { item(ConfigStrings.statusBattery, divider: false) { Text(battery) } }
        }
        .padding(.horizontal, 16).frame(height: 46)
        .background(PlasterTheme.surface)
        .overlay(alignment: .bottom) { Rectangle().fill(PlasterTheme.line).frame(height: 1) }
    }

    private func item<C: View>(_ title: String, divider: Bool = true, @ViewBuilder _ body: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(PlasterTheme.ink3)
            HStack(spacing: 8) { body() }.fontWeight(.medium)
        }
        .padding(.horizontal, 14)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .trailing) { if divider { Rectangle().fill(PlasterTheme.lineSoft).frame(width: 1) } }
        .accessibilityElement(children: .combine)
    }

    private func dot(_ tone: StatusTone) -> some View {
        Circle().frame(width: 8, height: 8)
            .foregroundStyle(tone == .ok ? PlasterTheme.ok : (tone == .warn ? PlasterTheme.warn : PlasterTheme.ink3))
    }

    @ViewBuilder private var modePill: some View {
        if let label = status.modeLabel {
            Text(label).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                .padding(.horizontal, 9).padding(.vertical, 2)
                .background(Capsule().fill(PlasterTheme.color(status.modeRGB ?? 0x94A3B8)))
        } else {
            Text("—")
        }
    }

    private var effort: some View {
        HStack(spacing: 3) {
            ForEach(0..<status.effortPillCount, id: \.self) { n in
                Capsule().frame(width: 16, height: 7)
                    .foregroundStyle(n < status.litEffortPills ? PlasterTheme.color(status.effortPillRGB(n)) : PlasterTheme.line)
            }
        }
        .accessibilityLabel("\(status.litEffortPills) de \(status.effortPillCount)")
    }
}
