import Foundation

/// Colour arithmetic for the ring's transitions (sRGB channels, 0xRRGGBB).
public enum ColorBlend {
    /// Channel-wise mix of `a` and `b`; `t` = 0 is `a`, 1 is `b` (clamped).
    public static func mix(_ a: UInt32, _ b: UInt32, t: Double) -> UInt32 {
        let k = min(max(t, 0), 1)
        func channel(_ shift: UInt32) -> UInt32 {
            let x = Double((a >> shift) & 0xFF), y = Double((b >> shift) & 0xFF)
            return UInt32((x + (y - x) * k).rounded()) & 0xFF
        }
        return channel(16) << 16 | channel(8) << 8 | channel(0)
    }

    /// Smoothstep easing: slow start, slow end.
    public static func ease(_ t: Double) -> Double {
        let x = min(max(t, 0), 1)
        return x * x * (3 - 2 * x)
    }

    /// The light between `from` and `to` at progress `t` (0...1, already eased). A dark end fades the
    /// other end's colour in or out instead of passing through black-tinted colours. Non-solid effects
    /// (breathing, snake...) cannot be blended: they switch at the end.
    public static func mix(_ from: LightSpec, _ to: LightSpec, t: Double) -> LightSpec {
        let k = min(max(t, 0), 1)
        if k >= 1 { return to }
        let fromLit = from.isLit, toLit = to.isLit
        guard fromLit || toLit else { return to }
        let blendable = (!fromLit || from.effect == 1) && (!toLit || to.effect == 1)
        guard blendable else { return k < 1 ? from : to }
        let rgb = !fromLit ? to.rgb : !toLit ? from.rgb : mix(from.rgb, to.rgb, t: k)
        let fromLevel = fromLit ? from.brightness : 0, toLevel = toLit ? to.brightness : 0
        let brightness = fromLevel + (toLevel - fromLevel) * k
        return LightSpec(rgb: rgb, brightness: brightness, effect: 1, speed: toLit ? to.speed : from.speed)
    }
}

/// The base ring's smooth change of colour. The ring is one light for the firmware (the `ambient` of
/// `sm.lights`; per-LED colours are not in the protocol), so the change is an eased cross-fade.
///
/// - A new target starts from the colour shown at that instant, so a change mid-transition retargets
///   smoothly (no jump back to the old colour).
/// - Progress is quantised to `frameMs` steps: the frame (and the HID traffic) changes at most ~30 times
///   a second however often it is sampled.
/// Pure: time comes in as `now` (ms).
public struct RingTransition: Equatable, Sendable {
    public static let durationMs: Int64 = 300
    public static let frameMs: Int64 = 33

    public private(set) var from: LightSpec
    public private(set) var to: LightSpec
    public private(set) var startedAt: Int64

    public init(_ initial: LightSpec = .off) {
        from = initial
        to = initial
        startedAt = -1_000_000
    }

    /// Moves toward `target`; the same target again changes nothing.
    public mutating func retarget(_ target: LightSpec, now: Int64) {
        guard target != to else { return }
        from = light(at: now)
        to = target
        startedAt = now
    }

    /// Jumps to `target` with no transition (e.g. a flash that must show at once).
    public mutating func snap(_ target: LightSpec) {
        from = target
        to = target
        startedAt = -1_000_000
    }

    public func isAnimating(at now: Int64) -> Bool { now - startedAt < Self.durationMs && from != to }

    /// The ring at `now`.
    public func light(at now: Int64) -> LightSpec {
        let elapsed = now - startedAt
        guard elapsed < Self.durationMs, from != to else { return to }
        let stepped = max(0, elapsed) / Self.frameMs * Self.frameMs
        return ColorBlend.mix(from, to, t: ColorBlend.ease(Double(stepped) / Double(Self.durationMs)))
    }
}
