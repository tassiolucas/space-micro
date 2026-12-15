import Foundation

/// The ten swatches of the colour section (design: red, orange, yellow, green, cyan, blue,
/// purple, pink, white, off). `rgb == nil` is "off".
public struct ColorSwatch: Equatable, Sendable {
    public let name: String
    public let rgb: UInt32?
}

public enum ColorPalette {
    public static let swatches: [ColorSwatch] = [
        ColorSwatch(name: "Vermelho", rgb: 0xEF4444),
        ColorSwatch(name: "Laranja", rgb: 0xF97316),
        ColorSwatch(name: "Amarelo", rgb: AgentStatusColors.yellow),
        ColorSwatch(name: "Verde", rgb: 0x22C55E),
        ColorSwatch(name: "Ciano", rgb: 0x06B6D4),
        ColorSwatch(name: "Azul", rgb: 0x3B82F6),
        ColorSwatch(name: "Roxo", rgb: 0x8B5CF6),
        ColorSwatch(name: "Rosa", rgb: 0xEC4899),
        ColorSwatch(name: "Branco", rgb: 0xFFFFFF),
        ColorSwatch(name: "Apagado", rgb: nil),
    ]

    /// Swatch name for a colour; "Apagado" for nil; "Personalizada #RRGGBB" otherwise.
    public static func name(for rgb: UInt32?) -> String {
        guard let rgb else { return "Apagado" }
        if let hit = swatches.first(where: { $0.rgb == rgb }) { return hit.name }
        return "Personalizada #" + hex(rgb)
    }

    public static func hex(_ rgb: UInt32) -> String {
        String(format: "%06X", rgb & 0xFFFFFF)
    }

    /// Ring colours: the swatches without "off" (the ring's "off" is "automatic").
    public static var ringSwatches: [ColorSwatch] { swatches.filter { $0.rgb != nil } }
}

/// Effort pills of the status strip: five pills, lit up to the level (proportional to the
/// number of real levels of the model).
public enum EffortMeter {
    public static let pillCount = 5

    /// How many pills are lit for 0-based `index` of `count` levels (0 when unknown).
    public static func litPills(index: Int?, count: Int?) -> Int {
        guard let index, let count, count > 0 else { return 0 }
        let clamped = min(max(index, 0), count - 1)
        return Int((Double(clamped + 1) / Double(count) * Double(pillCount)).rounded())
    }

    /// Colour of pill `n` (0-based), the design's e1...e5.
    public static func pillRGB(_ n: Int) -> UInt32 { EffortRamp.stops[min(max(n, 0), pillCount - 1)] }
}
