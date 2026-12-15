import SwiftUI
import AppKit

/// "Branco Gesso" design tokens (docs/design/app-config.md, section 2). Every colour is a
/// light/dark pair resolved by the system appearance, so views never branch on the scheme
/// except for the device (plaster replica in light, graphite variant in dark).
enum PlasterTheme {
    static let plaster0 = pair(0xF6F2EB, 0x1C1B19)
    static let plaster1 = pair(0xEFEAE0, 0x262421)
    static let plaster2 = pair(0xE6E0D3, 0x34312D)
    static let surface = pair(0xFBF9F5, 0x23211F)
    static let raised = pair(0xFFFFFF, 0x2C2A27)
    static let line = pair(0xDED8CB, 0x3D3A35)
    static let lineSoft = pair(0xE9E4D9, 0x2F2D29)
    static let ink = pair(0x2A2723, 0xF2EEE6)
    static let ink2 = pair(0x6F685E, 0xB5AEA2)
    static let ink3 = pair(0x716A5F, 0x958E83)
    static let accent = pair(0x3E6BE0, 0x7AA2FF)
    static let accentSoft = pair(0xE4EBFB, 0x1F2B4A)
    static let ok = pair(0x2FA866, 0x4CC38A)
    static let warn = pair(0xE0A100, 0xF0B429)
    static let err = pair(0xD6453D, 0xF06A62)

    // Radii and sizes
    static let keyRadius: CGFloat = 14
    static let cardRadius: CGFloat = 12
    static let fieldRadius: CGFloat = 8
    static let inspectorWidth: CGFloat = 330

    /// Colour for a 0xRRGGBB value (LEDs, effort, modes).
    static func color(_ rgb: UInt32) -> Color {
        Color(.sRGB, red: Double((rgb >> 16) & 0xFF) / 255, green: Double((rgb >> 8) & 0xFF) / 255,
              blue: Double(rgb & 0xFF) / 255, opacity: 1)
    }

    /// 0xRRGGBB from a SwiftUI colour (for the custom ColorPicker).
    static func rgb(_ color: Color) -> UInt32? {
        guard let c = NSColor(color).usingColorSpace(.sRGB) else { return nil }
        func byte(_ v: CGFloat) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return byte(c.redComponent) << 16 | byte(c.greenComponent) << 8 | byte(c.blueComponent)
    }

    private static func pair(_ light: UInt32, _ dark: UInt32) -> Color {
        Color(nsColor: NSColor(name: nil) { appearance in
            let isDark = appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            return NSColor(srgbRed: CGFloat(((isDark ? dark : light) >> 16) & 0xFF) / 255,
                           green: CGFloat(((isDark ? dark : light) >> 8) & 0xFF) / 255,
                           blue: CGFloat((isDark ? dark : light) & 0xFF) / 255, alpha: 1)
        })
    }
}

/// Section label: 11 semibold, uppercase, tracking, ink-3.
struct SectionLabel: View {
    let text: String
    var body: some View {
        Text(text).font(.caption.weight(.semibold)).textCase(.uppercase).tracking(0.7)
            .foregroundStyle(PlasterTheme.ink3)
    }
}

/// White card used for fields and colour boxes.
struct RaisedCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        content
            .padding(12)
            .background(PlasterTheme.raised, in: RoundedRectangle(cornerRadius: PlasterTheme.cardRadius))
            .overlay(RoundedRectangle(cornerRadius: PlasterTheme.cardRadius).stroke(PlasterTheme.line))
    }
}
