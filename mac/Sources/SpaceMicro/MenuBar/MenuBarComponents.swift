import SwiftUI
import SMCore

/// Plaster action row: icon, title, optional shortcut or chevron. Hover lifts it to `plaster1`,
/// pressing sinks it to `plaster2` (the key-press feel of the configuration window).
struct PlasterActionRow: View {
    let symbol: String
    let title: String
    var trailing: String? = nil
    var trailingSymbol: String? = nil
    var small = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: symbol).font(.system(size: small ? 11 : 13, weight: .medium))
                    .foregroundStyle(PlasterTheme.ink2).frame(width: 18)
                Text(title).font(small ? .callout : .body).lineLimit(1).truncationMode(.tail)
                Spacer(minLength: 6)
                if let trailing {
                    Text(trailing).font(.caption).foregroundStyle(PlasterTheme.ink3)
                }
                if let trailingSymbol {
                    Image(systemName: trailingSymbol).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(PlasterTheme.ink3)
                }
            }
            .padding(.horizontal, 8).padding(.vertical, small ? 4 : 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlasterRowButtonStyle())
    }
}

struct PlasterRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PlasterRowBody(configuration: configuration)
    }

    struct PlasterRowBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false
        @Environment(\.isEnabled) private var isEnabled

        var body: some View {
            configuration.label
                .foregroundStyle(PlasterTheme.ink)
                .background(RoundedRectangle(cornerRadius: PlasterTheme.fieldRadius).fill(fill))
                .opacity(isEnabled ? 1 : 0.5)
                .onHover { hovering = $0 }
        }

        private var fill: Color {
            if configuration.isPressed { return PlasterTheme.plaster2 }
            return hovering ? PlasterTheme.plaster1 : Color.clear
        }
    }
}

/// Thumbnail of the 4x4 device lit with the current `LightFrame` (the same frame the keyboard
/// receives, so no colour logic is duplicated here). The border glows with the ring.
struct MiniDeviceView: View {
    let frame: LightFrame
    var dimmed = false
    @Environment(\.colorScheme) private var scheme

    private let cell: CGFloat = 10
    private let gap: CGFloat = 3
    private var dark: Bool { scheme == .dark }

    var body: some View {
        let ring = frame.light(for: .ring)
        VStack(spacing: gap) {
            ForEach(0..<DeviceLayout.rows, id: \.self) { r in
                HStack(spacing: gap) {
                    ForEach(0..<DeviceLayout.columns, id: \.self) { c in face(DeviceLayout.grid[r][c]) }
                }
            }
        }
        .padding(5)
        .background(RoundedRectangle(cornerRadius: 6).fill(dark ? Color(white: 0.12) : Color(red: 0.984, green: 0.976, blue: 0.957)))
        .padding(3)
        .background(ringCase(ring))
        .opacity(dimmed ? 0.5 : 1)
        .accessibilityElement()
        .accessibilityLabel(MenuBarStrings.lightsCaption)
        .help(MenuBarStrings.lightsCaption)
    }

    @ViewBuilder private func ringCase(_ ring: LightSpec) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9)
        if ring.isLit {
            let c = PlasterTheme.color(ring.rgb)
            LEDLight(light: ring) { level in
                shape.fill(c.opacity(0.22 + 0.25 * level))
                    .overlay(shape.stroke(c.opacity(0.4 + 0.5 * level), lineWidth: 1))
                    .shadow(color: c.opacity(0.6 * level), radius: 4)
            }
        } else {
            shape.fill(PlasterTheme.plaster2).overlay(shape.stroke(PlasterTheme.line))
        }
    }

    @ViewBuilder private func face(_ control: ControlID) -> some View {
        switch control {
        case .knob:
            Circle().fill(Color(red: 0.918, green: 0.886, blue: 0.808)).frame(width: cell, height: cell)
        case .joystick:
            RoundedRectangle(cornerRadius: 2.5).fill(Color(red: 0.91, green: 0.89, blue: 0.84))
                .overlay(Circle().fill(Color(white: 0.15)).padding(2.5))
                .frame(width: cell, height: cell)
        case .touch:
            Circle().fill(Color(white: 0.12)).frame(width: cell, height: cell)
        case .key, .ring:
            key(frame.light(for: control), agent: control.isAgentKey)
        }
    }

    private func key(_ light: LightSpec, agent: Bool) -> some View {
        let base = agent ? (dark ? Color(white: 0.32) : Color.white) : Color(red: 0.96, green: 0.94, blue: 0.89)
        return RoundedRectangle(cornerRadius: 2.5).fill(base)
            .overlay {
                if light.isLit {
                    let c = PlasterTheme.color(light.rgb)
                    LEDLight(light: light) { level in
                        RoundedRectangle(cornerRadius: 2.5).fill(c.opacity(max(level, 0.25)))
                            .shadow(color: c.opacity(0.8 * level), radius: 2)
                    }
                }
            }
            .overlay(RoundedRectangle(cornerRadius: 2.5).stroke(Color.black.opacity(dark ? 0.35 : 0.08), lineWidth: 0.5))
            .frame(width: cell, height: cell)
    }
}
