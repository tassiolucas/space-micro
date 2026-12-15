import Foundation

public struct FunctionGroup: Equatable, Sendable {
    public let title: String
    public let actions: [ActionID]
}

/// The function picker: actions grouped as in the design, with accent-insensitive search.
public enum FunctionCatalogue {
    public static let groups: [FunctionGroup] = [
        FunctionGroup(title: "Cursor", actions: [.approve, .reject, .closeOrEscape, .effort, .modeNext, .modelPicker, .sideChat]),
        FunctionGroup(title: "Entrada", actions: [.dictate, .writeFocusChat, .enter, .cmdEnter, .enterOrAddToChat]),
        FunctionGroup(title: "Joystick", actions: ActionID.joystickOnly),
        FunctionGroup(title: "Agentes", actions: [.agentSlotFocus]),
        FunctionGroup(title: "Avançado", actions: [.customShortcut, .none]),
    ]

    /// Actions the knob click cannot run (the interpreter ignores them there).
    static let unavailableOnKnob: Set<ActionID> = [.effort, .agentSlotFocus]
    static let unavailableOnJoystick: Set<ActionID> = [.effort, .agentSlotFocus]

    static func offers(_ action: ActionID, on control: ControlID) -> Bool {
        if control == .knob { return !unavailableOnKnob.contains(action) && !ActionID.joystickOnly.contains(action) }
        if control == .joystick { return !unavailableOnJoystick.contains(action) }
        return !ActionID.joystickOnly.contains(action)
    }

    /// Groups offered for `control`, filtered by `query` (empty = everything); empty groups dropped.
    public static func groups(for control: ControlID, query: String = "") -> [FunctionGroup] {
        let needle = fold(query)
        return groups.compactMap { group in
            let kept = group.actions.filter { action in
                guard offers(action, on: control) else { return false }
                guard !needle.isEmpty else { return true }
                return fold(action.label).contains(needle) || fold(group.title).contains(needle)
            }
            return kept.isEmpty ? nil : FunctionGroup(title: group.title, actions: kept)
        }
    }

    static func fold(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespaces).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil)
    }

    /// Short help line under an action in the picker.
    public static func detail(_ action: ActionID) -> String? {
        switch action {
        case .writeFocusChat: return "Foca o campo de texto do chat"
        case .modelPrev, .modelNext: return "Seletor ao vivo do Cursor"
        case .modeNext: return "Plan → Ask → Multitask → Debug"
        case .closeOrEscape: return "Esc se houver menu aberto; senão fecha a aba"
        case .enterOrAddToChat: return "Com texto selecionado: Add to Chat (Cmd+L)"
        case .effort: return "Abre a janela do knob"
        case .agentSlotFocus: return "Toque longo vincula a conversa"
        default: return nil
        }
    }
}
