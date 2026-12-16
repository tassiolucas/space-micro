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

/// Effort pills of the status strip: one pill per level of the model, and level i lights i+1 pills
/// (the first level is one pill).
public enum EffortMeter {
    /// How many pills are lit for 0-based `index` of `count` levels (0 when unknown).
    public static func litPills(index: Int?, count: Int?) -> Int {
        guard let index, let count, count > 0 else { return 0 }
        return min(max(index, 0), count - 1) + 1
    }

    /// Colour of pill `n` (0-based) of `count` pills: the configured colour of that level when
    /// `levelColors` has it, else the default ramp.
    public static func pillRGB(_ n: Int, count: Int, levelColors: [UInt32] = []) -> UInt32 {
        if levelColors.indices.contains(n) { return levelColors[n] }
        return EffortRamp.color(index: n, count: count)
    }
}
