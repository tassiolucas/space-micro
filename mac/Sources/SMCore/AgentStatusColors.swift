import Foundation

/// Colour of each agent state on its key. The animation of each state is fixed (see `SlotManager.lights`).
public struct AgentStatusColors: Codable, Equatable, Sendable {
    public static let yellow: UInt32 = 0xFFD000

    public var running: UInt32 = 0x3B82F6
    public var question: UInt32 = AgentStatusColors.yellow
    public var planReady: UInt32 = AgentStatusColors.yellow
    public var done: UInt32 = 0x22C55E
    public var seen: UInt32 = 0x22C55E
    public var error: UInt32 = 0xEF4444
    public var idle: UInt32 = 0xFFFFFF

    public static let `default` = AgentStatusColors()

    public init() {}

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = AgentStatusColors()
        running = try c.decodeIfPresent(UInt32.self, forKey: .running) ?? d.running
        question = try c.decodeIfPresent(UInt32.self, forKey: .question) ?? d.question
        planReady = try c.decodeIfPresent(UInt32.self, forKey: .planReady) ?? d.planReady
        done = try c.decodeIfPresent(UInt32.self, forKey: .done) ?? d.done
        seen = try c.decodeIfPresent(UInt32.self, forKey: .seen) ?? d.seen
        error = try c.decodeIfPresent(UInt32.self, forKey: .error) ?? d.error
        idle = try c.decodeIfPresent(UInt32.self, forKey: .idle) ?? d.idle
    }

    public subscript(status: AgentStatus) -> UInt32? {
        get {
            switch status {
            case .unbound: return nil
            case .idle: return idle
            case .running: return running
            case .question: return question
            case .planReady: return planReady
            case .done: return done
            case .seen: return seen
            case .error: return error
            }
        }
        set {
            guard let rgb = newValue else { return }
            switch status {
            case .unbound: break
            case .idle: idle = rgb
            case .running: running = rgb
            case .question: question = rgb
            case .planReady: planReady = rgb
            case .done: done = rgb
            case .seen: seen = rgb
            case .error: error = rgb
            }
        }
    }
}
