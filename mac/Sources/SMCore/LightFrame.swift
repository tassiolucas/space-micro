import Foundation

/// Everything the keyboard's LEDs show at one instant. This is the single source of truth:
/// the app sends exactly this frame to the device and the configuration UI renders exactly this frame.
public struct LightFrame: Equatable, Sendable {
    /// True when `other` differs from this frame only in the ring.
    public func differsOnlyInRing(from other: LightFrame) -> Bool {
        agents == other.agents && commands == other.commands && ring != other.ring
    }

    /// This frame with another ring light.
    public func withRing(_ light: LightSpec) -> LightFrame {
        var copy = self
        copy.ring = light
        return copy
    }

    /// AG00...AG05.
    public var agents: [LightSpec]
    /// ACT06...ACT12 (key indices 6...12).
    public var commands: [LightSpec]
    /// The base ring.
    public var ring: LightSpec

    public init(agents: [LightSpec], commands: [LightSpec], ring: LightSpec) {
        self.agents = agents; self.commands = commands; self.ring = ring
    }

    public static let off = LightFrame(
        agents: Array(repeating: .off, count: SlotManager.slotCount),
        commands: Array(repeating: .off, count: ProfileControl.keyCount - 6),
        ring: .off)

    /// Light of key `index` (0...12), `.off` when out of range.
    public func key(_ index: Int) -> LightSpec {
        if agents.indices.contains(index) { return agents[index] }
        let c = index - agents.count
        return commands.indices.contains(c) ? commands[c] : .off
    }

    /// Colour of key `index` when it is lit, nil when off.
    public func keyRGB(_ index: Int) -> UInt32? {
        let l = key(index)
        return l.effect == 0 || l.brightness <= 0 ? nil : l.rgb
    }

    public var ringRGB: UInt32? { ring.effect == 0 || ring.brightness <= 0 ? nil : ring.rgb }

    /// Light of a device control in this frame: keys and ring have LEDs, knob/joystick/touch are dark.
    public func light(for control: ControlID) -> LightSpec {
        switch control {
        case .ring: return ring
        case .key(let i): return key(i)
        case .knob, .joystick, .touch: return .off
        }
    }
}

/// Live inputs of the frame.
public struct LightState {
    public var profile: Profile
    public var slots: SlotManager
    public var statusColors: AgentStatusColors
    public var effortRGB: UInt32?
    public var modeRGB: UInt32?
    /// Slot waiting for the long press to complete (blinks white).
    public var bindingSlot: Int?
    /// Ring colour of a mode flash still in progress, nil when none.
    public var ringFlashRGB: UInt32?

    public init(profile: Profile, slots: SlotManager, statusColors: AgentStatusColors = .default,
                effortRGB: UInt32? = nil, modeRGB: UInt32? = nil, bindingSlot: Int? = nil, ringFlashRGB: UInt32? = nil) {
        self.profile = profile; self.slots = slots; self.statusColors = statusColors
        self.effortRGB = effortRGB; self.modeRGB = modeRGB
        self.bindingSlot = bindingSlot; self.ringFlashRGB = ringFlashRGB
    }
}

public enum LightFrameBuilder {
    /// Blink used while a bind is armed.
    public static let bindArmed = LightSpec(rgb: 0xFFFFFF, brightness: 1.0, effect: 4, speed: 0.9)

    /// Pure: same state, same frame. The agent keys always show their agents' status; the ring shows the
    /// effort colour (the target frame: the app eases the ring toward it, see `RingTransition`).
    public static func frame(_ s: LightState) -> LightFrame {
        var agents = KeyLights.agentLights(profile: s.profile, slots: s.slots, colors: s.statusColors)
        if let slot = s.bindingSlot, agents.indices.contains(slot) { agents[slot] = bindArmed }
        let commands = KeyLights.lights(profile: s.profile, effortRGB: s.effortRGB, modeRGB: s.modeRGB)
        let ring = s.ringFlashRGB.map { LightSpec(rgb: $0, brightness: 1.0) }
            ?? KeyLights.ring(profile: s.profile, effortRGB: s.effortRGB)
        return LightFrame(agents: agents, commands: commands, ring: ring)
    }
}

extension DeviceCodec {
    /// The `sm.lights` message for a frame (what the device receives).
    public static func lights(frame: LightFrame) -> String {
        lights(agents: frame.agents, ambient: frame.ring, commands: .off, keys: frame.commands.map { Optional($0) })
    }

    /// An `sm.lights` message that only changes the ring (`ambient`); the keys keep their lights. Used for
    /// the frames of a ring transition so they stay small.
    public static func ringLights(_ ring: LightSpec) -> String {
        request("sm.lights", id: nil, params: ["ambient": ring.json])
    }
}

extension LightSpec {
    /// True when the LED emits light.
    public var isLit: Bool { effect != 0 && brightness > 0 }

    /// Breathing effects (4 and 6) pulse; the others are steady.
    public var pulses: Bool { isLit && (effect == 4 || effect == 6) }

    /// Seconds per breathing cycle: speed 0 is slow (2.4 s), speed 1 is fast (0.4 s).
    public var pulsePeriod: Double { 2.4 - 2.0 * min(max(speed, 0), 1) }

    /// Light output 0...1 at `time` seconds, used by the UI to simulate the LED.
    public func intensity(at time: Double) -> Double {
        guard isLit else { return 0 }
        let level = min(brightness, 1)
        guard pulses else { return level }
        let phase = 0.5 + 0.5 * sin(2 * Double.pi * time / pulsePeriod - Double.pi / 2)   // 0...1
        return level * (0.15 + 0.85 * phase)
    }
}
