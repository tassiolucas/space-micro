import SwiftUI
import SMCore

/// AG00...AG05 with status dot, conversation title and status label.
struct SlotsListView: View {
    @ObservedObject var app: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            SectionLabel(text: ConfigStrings.boundAgents)
            ForEach(0..<SlotManager.slotCount, id: \.self) { i in
                let slot = app.slots.slots[i]
                HStack(spacing: 8) {
                    Text(String(format: "AG%02d", i)).font(.caption.weight(.semibold)).foregroundStyle(PlasterTheme.ink3)
                        .frame(width: 36, alignment: .leading)
                    Circle().fill(PlasterTheme.color(ConfigStrings.slotStatusRGB(slot.status))).frame(width: 8, height: 8)
                    Text(slot.status == .unbound ? "—" : (slot.title ?? ConversationTitle.placeholder))
                        .font(.callout).lineLimit(1).truncationMode(.tail)
                    Spacer(minLength: 4)
                    Text(ConfigStrings.slotStatus(slot.status)).font(.caption).foregroundStyle(PlasterTheme.ink3)
                }
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        .background(PlasterTheme.surface, in: RoundedRectangle(cornerRadius: PlasterTheme.cardRadius))
        .overlay(RoundedRectangle(cornerRadius: PlasterTheme.cardRadius).stroke(PlasterTheme.line))
    }
}
