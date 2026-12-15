import Foundation

/// pt-BR texts of the configuration window (the product's UI language). Kept out of the views so
/// they are tested and can move to a strings file in one place.
public enum ConfigStrings {
    public static let windowTitle = "Space Micro"
    public static let openConfig = "Abrir configuração…"
    public static let deviceBrand = "Space Micro"
    public static let ringTitle = "Anel de luz da base"
    public static let hint = "Clique numa tecla, no knob, joystick, touch ou no anel luminoso"
    public static let useOnKeyboard = "Usar no teclado"
    public static let rename = "Renomear"
    public static let restoreDefault = "Restaurar padrão"
    public static let autosaved = "Salvo automaticamente"
    public static let legendCustomized = "Personalizada"
    public static let legendSelected = "Selecionada"
    public static let boundAgents = "Agentes vinculados"
    public static let touchTip = "Dica: segure o touch por 1,5 s no aparelho para trocar de perfil; o anel pisca 1, 2 ou 3 e o ponto verde acima acompanha."
    public static let emptyInspectorTitle = "Nada selecionado"
    public static let emptyInspectorBody = "Escolha uma tecla, o knob, o joystick, o touch ou o anel no teclado ao lado."
    public static let colorSection = "Cor do LED"
    public static let ringColorSection = "Cor do anel de luz"
    public static let customColor = "Personalizada"
    public static let automatic = "Automático"
    public static let ringAutomaticNote = "Automático: o anel mostra a cor do modo e, ao girar o knob, a cor do esforço (cores abaixo). Escolher uma cor aqui fixa o anel neste perfil."
    public static let dynamicColorNote = "Esta tecla mostra a cor ao vivo (esforço ou modo). A cor escolhida vale quando não há leitura."
    public static let agentColorNote = "Automático: o LED mostra o status do agente. A cor escolhida aparece quando a tecla está livre."
    public static let functionSection = "Função"
    public static let searchPlaceholder = "Buscar função…"
    public static let noResults = "Nenhuma função encontrada"
    public static let shortcutSection = "Atalho"
    public static let shortcutPlaceholder = "ex.: cmd+shift+k"
    public static let slotSection = "Slot de agente"
    public static let boundConversation = "Conversa vinculada"
    public static let unbind = "Desvincular"
    public static let freeSlot = "Livre. Toque longo na tecla vincula a conversa em foco."
    public static let knobRotate = "Girar"
    public static let knobRotateInfo = "Ajusta o esforço do modelo, um nível por clique. Anel e ⚡ mostram o nível."
    public static let knobClick = "Clicar"
    public static let joystickInfo = "Escolha o que cada direção faz. Com o touch segurado, o joystick sempre manda setas; com uma lista aberta, também."
    public static let touchHold = "Segurar 1,5 s"
    public static let touchHoldInfo = "Troca de perfil (1 → 2 → 3). O anel pisca 1, 2 ou 3."
    public static let touchLong = "Segurar 8 s ou mais, sem outra entrada"
    public static let touchLongInfo = "Apaga o pareamento Bluetooth. Fixo, não editável."
    public static let openCursorBanner = "Abra o Cursor para ver modelo, modo e esforço."
    public static let deviceMissingBanner = "Teclado desconectado: o mapa está esmaecido, mas você pode continuar editando."
    public static let statusConnection = "Conexão"
    public static let statusCursor = "Cursor"
    public static let statusModel = "Modelo"
    public static let statusMode = "Modo"
    public static let statusEffort = "Esforço"
    public static let statusBattery = "Bateria"

    public static func title(for control: ControlID) -> String {
        switch control {
        case .knob: return "Knob"
        case .joystick: return "Joystick"
        case .touch: return "Touch"
        case .ring: return ringTitle
        case .key(let i):
            return (control.shortID ?? "") + (i < 6 ? " · K" + String(format: "%02d", i + 1) : "")
        }
    }

    public static func subtitle(for control: ControlID) -> String {
        switch control {
        case .knob: return "Girar e clicar"
        case .joystick: return "4 direções"
        case .touch: return "Segurar troca de perfil"
        case .ring: return "LEDs ao redor da caixa"
        case .key(let i): return i < 6 ? "Tecla de agente" : "Tecla de comando"
        }
    }

    /// "Tecla de comando · Perfil 2".
    public static func inspectorSubtitle(for control: ControlID, profile: Int) -> String {
        subtitle(for: control) + " · Perfil \(profile)"
    }

    public static func slotStatus(_ s: AgentStatus) -> String {
        switch s {
        case .unbound: return "livre"
        case .idle: return "parado"
        case .running: return "rodando"
        case .question: return "pergunta"
        case .planReady: return "plano pronto"
        case .done: return "concluído"
        case .seen: return "visto"
        case .error: return "erro"
        }
    }

    /// Colour of the slot status dot (design 2.4).
    public static func slotStatusRGB(_ s: AgentStatus) -> UInt32 {
        switch s {
        case .unbound, .idle: return 0x94A3B8
        case .running: return 0x3B82F6
        case .question, .planReady: return AgentStatusColors.yellow
        case .done, .seen: return 0x22C55E
        case .error: return 0xEF4444
        }
    }
}
