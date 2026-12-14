import Foundation

/// O que o usuário quis fazer, já com toque curto/longo resolvido.
public enum Intent: Equatable, Sendable {
    case focusSlot(Int)          // toque curto numa tecla de agente
    case bindSlot(Int)           // toque longo numa tecla de agente
    case command(Int)            // 0...6 = ACT06...ACT12
    case modelStep(Int)          // +1 / -1 por clique do knob
    case knobPress
    case joystick(JoyDirection)  // direção apertada (sem repetição; ver JoystickRepeater)
    case joystickReleased
    case longPressArmed(Int)     // feedback: o tempo de toque longo foi atingido
}

/// Converte eventos crus do teclado em intenções. Lógica pura, testável.
public struct InputInterpreter {
    public var longPressMs: Int
    public var invertEncoder: Bool
    private var pressedAt: [Int: Int64] = [:]
    private var armed: Set<Int> = []

    public init(longPressMs: Int = 600, invertEncoder: Bool = false) {
        self.longPressMs = longPressMs; self.invertEncoder = invertEncoder
    }

    public mutating func handle(_ input: DeviceInput, now: Int64) -> [Intent] {
        switch input {
        case .key(let i, let down) where i < 6:
            if down { pressedAt[i] = now; armed.remove(i); return [] }
            guard let start = pressedAt.removeValue(forKey: i) else { return [] }
            let wasArmed = armed.remove(i) != nil
            return [wasArmed || now - start >= Int64(longPressMs) ? .bindSlot(i) : .focusSlot(i)]
        case .key(let i, let down):
            return down ? [.command(i - 6)] : []
        case .encoder(let steps):
            let s = invertEncoder ? -steps : steps
            return s == 0 ? [] : [.modelStep(s)]
        case .knob(let down):
            return down ? [.knobPress] : []
        case .joystick(let dir, let down):
            return (down && dir != .center) ? [.joystick(dir)] : [.joystickReleased]
        case .touch, .power:
            return []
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

/// Knob: troca o modelo "no visor" na hora e só aplica no Cursor depois de parar de girar.
public struct ModelSelector {
    public private(set) var index: Int
    public private(set) var appliedIndex: Int?
    private var pendingSince: Int64?
    public var count: Int
    public var delayMs: Int

    public init(count: Int, index: Int = 0, delayMs: Int = 450) {
        self.count = max(1, count); self.index = min(max(0, index), max(0, count - 1)); self.delayMs = delayMs
    }
    /// Retorna o novo índice (sem dar a volta: para nos extremos).
    public mutating func step(_ delta: Int, now: Int64) -> Int {
        index = min(max(0, index + delta), count - 1)
        pendingSince = now
        return index
    }
    /// Índice a aplicar agora, se o usuário parou de girar há `delayMs`.
    public mutating func due(now: Int64) -> Int? {
        guard let since = pendingSince, now - since >= Int64(delayMs) else { return nil }
        pendingSince = nil
        guard index != appliedIndex else { return nil }
        appliedIndex = index
        return index
    }
    public mutating func reset(count: Int) {
        self.count = max(1, count); index = min(index, self.count - 1); appliedIndex = nil; pendingSince = nil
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
