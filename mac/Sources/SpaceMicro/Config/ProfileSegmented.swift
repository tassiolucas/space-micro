import SwiftUI
import SMCore

/// Plaster segmented control of profiles 1/2/3 (design section 3, ProfileSegmented): numbered
/// badge, name, green dot on the profile active on the keyboard. Shared by the configuration
/// window toolbar and the menu-bar panel (`compact`).
struct ProfileSegmented: View {
    struct Item: Identifiable {
        let number: Int
        let name: String
        let selected: Bool
        let activeOnDevice: Bool
        var id: Int { number }
    }

    let items: [Item]
    var compact = false
    let onSelect: (Int) -> Void

    var body: some View {
        HStack(spacing: 0) {
            ForEach(items) { item in
                Button { onSelect(item.number) } label: { label(item) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(item.selected ? [.isSelected] : [])
            }
        }
        .padding(2)
        .background(PlasterTheme.plaster2, in: RoundedRectangle(cornerRadius: 9))
    }

    private func label(_ item: Item) -> some View {
        HStack(spacing: compact ? 5 : 7) {
            // Badge text inverts with the badge (ink is near-white in dark mode, so white text would vanish).
            Text("\(item.number)").font(.system(size: 10, weight: .bold)).foregroundStyle(PlasterTheme.plaster0)
                .frame(width: 16, height: 16)
                .background(Circle().fill(item.selected ? PlasterTheme.ink : PlasterTheme.ink3))
            Text(item.name).fontWeight(.medium).lineLimit(1).truncationMode(.tail)
            if item.activeOnDevice {
                Circle().fill(PlasterTheme.ok).frame(width: 6, height: 6)
                    .overlay(Circle().stroke(PlasterTheme.ok.opacity(0.25), lineWidth: 3))
                    .accessibilityLabel(MenuBarStrings.activeOnKeyboard)
            }
        }
        .font(compact ? .callout : .body)
        .padding(.horizontal, compact ? 8 : 14).padding(.vertical, 5)
        .frame(maxWidth: compact ? .infinity : nil)
        .foregroundStyle(item.selected ? PlasterTheme.ink : PlasterTheme.ink2)
        .background(RoundedRectangle(cornerRadius: 7).fill(item.selected ? PlasterTheme.raised : Color.clear)
            .shadow(color: .black.opacity(item.selected ? 0.1 : 0), radius: 1, y: 1))
        .contentShape(Rectangle())
    }
}
