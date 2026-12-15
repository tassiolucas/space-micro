import SwiftUI
import SMCore

/// Colour card: current colour + name, ten swatches and a custom wheel. Always the first section
/// for a control with an LED.
struct ColorSection: View {
    let title: String
    let note: String?
    /// Colour chosen in the profile (nil = automatic/off).
    let chosen: UInt32?
    /// Colour shown now on the device (live), used for the preview chip.
    let shown: UInt32?
    let swatches: [ColorSwatch]
    /// The ring has an "Automático" button instead of an "Apagado" swatch.
    let automaticLabel: String?
    let onPick: (UInt32?) -> Void

    private let columns = [GridItem(.adaptive(minimum: 32), spacing: 8)]

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            SectionLabel(text: title)
            RaisedCard {
                VStack(alignment: .leading, spacing: 10) {
                    current
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 8) {
                        ForEach(swatches.indices, id: \.self) { i in swatch(swatches[i]) }
                        customWheel
                    }
                    if let automaticLabel {
                        Button(automaticLabel) { onPick(nil) }
                            .disabled(chosen == nil)
                    }
                }
            }
            if let note {
                Text(note).font(.caption).foregroundStyle(PlasterTheme.ink3).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var current: some View {
        HStack(spacing: 8) {
            Circle().fill((chosen ?? shown).map(PlasterTheme.color) ?? PlasterTheme.plaster2)
                .frame(width: 18, height: 18)
                .overlay(Circle().stroke(Color.black.opacity(0.15)))
                .shadow(color: (chosen ?? shown).map(PlasterTheme.color) ?? .clear, radius: 4)
            Text(name).fontWeight(.semibold).foregroundStyle(PlasterTheme.ink)
        }
        .accessibilityElement(children: .combine)
    }

    private var name: String {
        if chosen == nil, let automaticLabel { return automaticLabel }
        return ColorPalette.name(for: chosen)
    }

    private func swatch(_ s: ColorSwatch) -> some View {
        let selected = s.rgb == chosen && !(chosen == nil && automaticLabel != nil)
        return Button { onPick(s.rgb) } label: {
            ZStack {
                Circle().fill(s.rgb.map(PlasterTheme.color) ?? PlasterTheme.ink)
                    .overlay(Circle().stroke(Color.black.opacity(0.12)))
                if s.rgb == nil {
                    Image(systemName: "power").font(.system(size: 11, weight: .semibold)).foregroundStyle(PlasterTheme.plaster0)
                }
            }
            .frame(width: 26, height: 26)
            .padding(3)
            .overlay(Circle().stroke(PlasterTheme.accent, lineWidth: 2).opacity(selected ? 1 : 0))
            .frame(width: 32, height: 32)
        }
        .buttonStyle(.plain)
        .help(s.name)
        .accessibilityLabel(s.name)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private var customWheel: some View {
        let isCustom = chosen != nil && !swatches.contains { $0.rgb == chosen }
        return ColorPicker(ConfigStrings.customColor, selection: Binding(
            get: { (chosen ?? shown).map(PlasterTheme.color) ?? .gray },
            set: { if let rgb = PlasterTheme.rgb($0) { onPick(rgb) } }), supportsOpacity: false)
            .labelsHidden()
            .overlay(Circle().stroke(PlasterTheme.accent, lineWidth: 2).padding(-3).opacity(isCustom ? 1 : 0))
            .help(ConfigStrings.customColor)
    }
}
