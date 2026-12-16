import Foundation

/// Lights of the keys and of the base ring, resolved from the active profile and the live state.
/// Command keys (ACT06...ACT12 = key indices 6...12) are lit only while they show something:
/// ⚡ the effort level, the mode key the agent mode, or a colour the profile assigned.
/// Dynamic colours win for ⚡ and ↗; the profile colour is the fallback when there is no live reading.
public enum KeyLights {
    public static let brightness = 0.85
    public static let ringBrightness = 0.75

    /// Colour a command key shows, nil = off.
    public static func commandRGB(_ assignment: KeyAssignment, effortRGB: UInt32?, modeRGB: UInt32?) -> UInt32? {
        switch assignment.action {
        case .effort: return effortRGB
        case .modeNext: return modeRGB
        default: return nil
        }
    }

    public static func lights(profile: Profile, effortRGB: UInt32?, modeRGB: UInt32?) -> [LightSpec] {
        (6..<ProfileControl.keyCount).map { index in
            guard let assignment = profile.assignment(forKey: index) else { return .off }
            return commandRGB(assignment, effortRGB: effortRGB, modeRGB: modeRGB)
                .map { LightSpec(rgb: $0, brightness: brightness) } ?? .off
        }
    }

    /// The six agent lights: live status colours from `AgentStatusColors`.
    public static func agentLights(profile: Profile, slots: SlotManager, colors: AgentStatusColors = .default) -> [LightSpec] {
        slots.lights(colors: colors)
    }

    /// The base ring shows the current effort level's colour (the knob's value) at all times; a profile
    /// with a fixed ring colour shows that instead. Off only when there is nothing to show (no effort).
    public static func ring(profile: Profile, effortRGB: UInt32?) -> LightSpec {
        guard let rgb = profile.ringRGB ?? effortRGB else { return .off }
        return LightSpec(rgb: rgb, brightness: ringBrightness)
    }
}
