import Foundation

/// O que o usuário quis fazer, já com toque curto/longo resolvido.
public enum Intent: Equatable, Sendable {
    case focusSlot(Int)          // toque curto numa tecla de agente
    case bindSlot(Int)           // toque longo numa tecla de agente
    case perform(ProfileCommand) // ação de uma tecla, já resolvida pelo perfil ativo
    case effortStep(Int)         // clique do knob: >0 horário (mais esforço), <0 anti-horário (menos)
    case knobPress
    case joystick(JoyDirection)  // direção apertada (sem repetição; ver JoystickRepeater)
    case joystickReleased
    case longPressArmed(Int)     // feedback: o tempo de toque longo foi atingido
}

/// Converte eventos crus do teclado em intenções. Lógica pura, testável.
public struct InputInterpreter {
    public var longPressMs: Int
    public var invertEncoder: Bool
    public private(set) var touchHeld = false
    /// Perfil ativo: decide o que cada tecla e o clique do knob fazem.
    public var profile = Profile.cursorDefault(name: "Perfil 1")
    private var pressedAt: [Int: Int64] = [:]
    private var armed: Set<Int> = []

    public init(longPressMs: Int = 600, invertEncoder: Bool = false) {
        self.longPressMs = longPressMs; self.invertEncoder = invertEncoder
    }

    public mutating func handle(_ input: DeviceInput, now: Int64) -> [Intent] {
        switch input {
        case .key(let i, let down):
            return keyIntents(i, down: down, now: now)
        case .encoder(let steps):
            let signed = invertEncoder ? -steps : steps
            return signed == 0 ? [] : [.effortStep(signed)]
        case .knob(let down):
            return down ? knobIntents() : []
        case .joystick(let dir, let down):
            return (down && dir != .center) ? [.joystick(dir)] : [.joystickReleased]
        case .touch(let down):
            touchHeld = down   // só força setas no joystick
            return []
        case .power:
            return []
        }
    }

    private mutating func keyIntents(_ i: Int, down: Bool, now: Int64) -> [Intent] {
        guard let assignment = profile.assignment(forKey: i) else { return [] }
        if i < 6, assignment.action == .agentSlotFocus {
            if down { pressedAt[i] = now; armed.remove(i); return [] }
            guard let start = pressedAt.removeValue(forKey: i) else { return [] }
            let wasArmed = armed.remove(i) != nil
            let slot = assignment.slot ?? i
            return [wasArmed || now - start >= Int64(longPressMs) ? .bindSlot(slot) : .focusSlot(slot)]
        }
        guard down else { return [] }
        switch Profile.command(for: assignment, keyIndex: i) {
        case .effort:
            return [.effortStep(1)]
        case .focusSlot(let slot): return [.focusSlot(slot)]
        case .none: return []
        case let command: return [.perform(command)]
        }
    }

    private func knobIntents() -> [Intent] {
        // O Enter padrão usa config.knobPress (personalizável); outras ações passam pelo perfil.
        if profile.knobPress.action == .enter { return [.knobPress] }
        switch profile.knobCommand {
        case .none, .effort, .focusSlot: return []
        case let command: return [.perform(command)]
        }
    }

    /// Chame periodicamente (ex.: a cada 50 ms) para dar feedback no instante do toque longo.
    public mutating func tick(now: Int64) -> [Intent] {
        var out: [Intent] = []
        for (i, start) in pressedAt where !armed.contains(i) && now - start >= Int64(longPressMs) {
            armed.insert(i)
            out.append(.longPressArmed(i))
        }
        return out.sorted { if case .longPressArmed(let a) = $0, case .longPressArmed(let b) = $1 { return a < b }; return false }
    }
}

/// Repetição do joystick enquanto segurado: primeiro passo imediato, depois a cada `repeatMs`
/// após um atraso inicial.
public struct JoystickRepeater {
    public private(set) var direction: JoyDirection?
    private var nextAt: Int64 = 0
    public var initialDelayMs: Int64 = 350
    public var repeatMs: Int64
    public init(repeatMs: Int = 90) { self.repeatMs = Int64(repeatMs) }

    public mutating func press(_ dir: JoyDirection, now: Int64) -> JoyDirection {
        direction = dir; nextAt = now + initialDelayMs; return dir
    }
    public mutating func release() { direction = nil }
    public mutating func tick(now: Int64) -> JoyDirection? {
        guard let d = direction, now >= nextAt else { return nil }
        nextAt = now + repeatMs
        return d
    }
}
