import Foundation

public enum PickerAction: Equatable, Sendable {
    case open
    case arrow(JoyDirection)
    case confirm
}

/// Drives Cursor's own model picker with the joystick: the first move opens it, the next ones
/// only press arrows, and a pause (or the knob click) confirms with Return.
public struct LiveModelPicker: Sendable {
    public var autoConfirmMs: Int64
    public private(set) var isOpen = false
    public private(set) var lastStepAt: Int64 = 0

    public init(autoConfirmMs: Int64 = 1100) { self.autoConfirmMs = autoConfirmMs }

    public mutating func step(direction: JoyDirection, now: Int64) -> [PickerAction] {
        guard direction == .up || direction == .down else { return [] }
        lastStepAt = now
        guard isOpen else {
            isOpen = true
            return [.open, .arrow(direction)]
        }
        return [.arrow(direction)]
    }

    /// True once when the picker is open and the user stopped (or `force`, for the knob click).
    public mutating func confirm(now: Int64, force: Bool = false) -> Bool {
        guard isOpen, force || now - lastStepAt >= autoConfirmMs else { return false }
        isOpen = false
        return true
    }

    public mutating func cancel() { isOpen = false }
}
