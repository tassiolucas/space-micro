import Foundation

/// A control of the device that can be selected in the configuration window.
public enum ControlID: Hashable, Sendable {
    case knob, joystick, touch
    /// The LED ring around the acrylic base.
    case ring
    /// Key index 0...12 (AG00...AG05, ACT06...ACT12).
    case key(Int)

    public var keyIndex: Int? { if case .key(let i) = self { return i }; return nil }
    public var isAgentKey: Bool { if let i = keyIndex { return i < 6 }; return false }
    public var isCommandKey: Bool { if let i = keyIndex { return i >= 6 }; return false }
    /// Controls with an LED whose colour can be chosen.
    public var hasLED: Bool { self == .ring || keyIndex != nil }

    /// Silkscreen id: AG00...AG05, ACT06...ACT12; nil for knob, joystick, touch and ring.
    public var shortID: String? {
        guard let i = keyIndex else { return nil }
        return i < 6 ? String(format: "AG%02d", i) : String(format: "ACT%02d", i)
    }
}

/// The physical 4x4 grid of the device, row by row:
/// knob | AG00 | AG01 | joystick / AG02...AG05 / ⚡ ✓ ⊗ ↗ / touch | 🎤 ✎ ☺.
public enum DeviceLayout {
    public static let rows = 4
    public static let columns = 4

    public static let grid: [[ControlID]] = [
        [.knob, .key(0), .key(1), .joystick],
        [.key(2), .key(3), .key(4), .key(5)],
        [.key(6), .key(7), .key(8), .key(9)],
        [.touch, .key(10), .key(11), .key(12)],
    ]

    public static var cells: [ControlID] { grid.flatMap { $0 } }

    /// SF Symbol shown on a command key (the device prints these glyphs).
    public static func symbolName(forKey index: Int) -> String? {
        switch index {
        case 6: return "bolt"
        case 7: return "checkmark.circle"
        case 8: return "xmark.circle"
        case 9: return "arrow.right.to.line"
        case 10: return "mic"
        case 11: return "square.and.pencil"
        case 12: return "face.smiling"
        default: return nil
        }
    }
}
