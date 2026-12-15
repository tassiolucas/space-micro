import SwiftUI
import SMCore

/// Search + grouped list of functions bound to the control's assignment.
struct FunctionPicker: View {
    @ObservedObject var vm: ConfigViewModel
    let control: ControlID
    let selected: ActionID
    var showsSearch = true

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if showsSearch {
                TextField(ConfigStrings.searchPlaceholder, text: $vm.search)
                    .textFieldStyle(.roundedBorder)
            }
            let groups = FunctionCatalogue.groups(for: control, query: vm.search)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if groups.isEmpty {
                        Text(ConfigStrings.noResults).font(.caption).foregroundStyle(PlasterTheme.ink3).padding(10)
                    }
                    ForEach(groups.indices, id: \.self) { g in
                        Text(groups[g].title).font(.system(size: 10, weight: .semibold)).textCase(.uppercase).tracking(0.6)
                            .foregroundStyle(PlasterTheme.ink3)
                            .padding(.horizontal, 10).padding(.top, 6).padding(.bottom, 3)
                            .frame(maxWidth: .infinity, alignment: .leading).background(PlasterTheme.plaster0)
                        ForEach(groups[g].actions, id: \.self) { action in row(action) }
                    }
                }
            }
            .frame(maxHeight: 230)
            .background(PlasterTheme.raised)
            .clipShape(RoundedRectangle(cornerRadius: PlasterTheme.fieldRadius))
            .overlay(RoundedRectangle(cornerRadius: PlasterTheme.fieldRadius).stroke(PlasterTheme.line))
        }
    }

    private func row(_ action: ActionID) -> some View {
        let on = action == selected
        return Button { vm.setAction(action, for: control) } label: {
            HStack(spacing: 6) {
                Text(action.label)
                if let detail = FunctionCatalogue.detail(action) {
                    Text(detail).font(.caption).foregroundStyle(PlasterTheme.ink3).lineLimit(1)
                }
                Spacer(minLength: 4)
                if on { Image(systemName: "checkmark").foregroundStyle(PlasterTheme.accent).fontWeight(.bold) }
            }
            .padding(.horizontal, 10).padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(on ? PlasterTheme.accentSoft : Color.clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? [.isSelected] : [])
    }
}
