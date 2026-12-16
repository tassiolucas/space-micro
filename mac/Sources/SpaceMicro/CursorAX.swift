import AppKit
import ApplicationServices
import SMCore

/// Leitura e controle da interface do Cursor pela API de Acessibilidade.
/// O Cursor é Electron: é preciso ligar AXManualAccessibility para expor a árvore da web.
/// As heurísticas (quais "abas" são chats) ficam em `tabHints` e podem ser afinadas
/// com o diagnóstico "Exportar árvore de Acessibilidade" no menu.
final class CursorAX {
    /// Pedaços de texto procurados nos ancestrais (descrição/título/identificador/classes DOM)
    /// para distinguir abas de chat/agente das abas de arquivo do editor.
    var tabHints = ["agent", "chat", "composer", "aichat", "conversation"]
    /// Process of the Cursor-type IDE (from `IDELocator`, the single source); 0 = not running.
    private var targetPID: pid_t = 0

    init() {}

    /// The IDE process to read and drive (Cursor or a renamed Cursor build); nil = not running.
    func setTarget(pid: pid_t?) {
        stateLock.lock()
        targetPID = pid ?? 0
        stateLock.unlock()
    }

    private var pid: pid_t {
        stateLock.lock()
        defer { stateLock.unlock() }
        return targetPID
    }

    var app: NSRunningApplication? {
        let p = pid
        return p == 0 ? nil : NSRunningApplication(processIdentifier: p)
    }

    var isFrontmost: Bool {
        let p = pid
        guard p != 0, let front = NSWorkspace.shared.frontmostApplication else { return false }
        return front.processIdentifier == p
    }

    func activate() { app?.activate() }

    func hasSelectedText() -> Bool {
        guard let app = appElement(), let focused: AXUIElement = attr(app, kAXFocusedUIElementAttribute) else { return false }
        let selected: String? = attr(focused, kAXSelectedTextAttribute)
        return selected?.isEmpty == false
    }

    func isFocusInEditor() -> Bool {
        guard let app = appElement(), let focused: AXUIElement = attr(app, kAXFocusedUIElementAttribute) else { return false }
        let chatMarkers = ["composer", "aislash", "aichat", "chat", "agent", "prompt"]
        let editorMarkers = ["editor-instance", "editor-group-container", "editor-container", "part editor", "monaco-editor", "view-lines"]
        var node: AXUIElement? = focused
        var sawEditor = false
        for _ in 0..<12 {
            guard let n = node else { break }
            let h = hintText(n)
            if chatMarkers.contains(where: { h.contains($0) }) { return false }
            if editorMarkers.contains(where: { h.contains($0) }) { sawEditor = true }
            node = parent(n)
        }
        return sawEditor
    }

    private var enabledPIDs = Set<pid_t>()
    private let stateLock = NSLock()
    /// Safe to call from the effort queue and from the main thread.
    private func appElement() -> AXUIElement? {
        guard let pid = app?.processIdentifier else { return nil }
        let el = AXUIElementCreateApplication(pid)
        stateLock.lock()
        let firstTime = enabledPIDs.insert(pid).inserted
        stateLock.unlock()
        if firstTime {
            AXUIElementSetAttributeValue(el, "AXManualAccessibility" as CFString, kCFBooleanTrue)
            AXUIElementSetAttributeValue(el, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        }
        return el
    }

    /// Cursor is running and Accessibility is granted: its windows can be read even when it is in the background.
    var isReachable: Bool { AXIsProcessTrusted() && app != nil }

    // MARK: - Leitura de atributos

    private func attr<T>(_ el: AXUIElement, _ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(el, name as CFString, &value) == .success else { return nil }
        return value as? T
    }
    private func role(_ el: AXUIElement) -> String { attr(el, kAXRoleAttribute) ?? "" }
    private func subrole(_ el: AXUIElement) -> String { attr(el, kAXSubroleAttribute) ?? "" }
    private func children(_ el: AXUIElement) -> [AXUIElement] { attr(el, kAXChildrenAttribute) ?? [] }
    private func parent(_ el: AXUIElement) -> AXUIElement? { attr(el, kAXParentAttribute) }
    private func label(_ el: AXUIElement) -> String {
        let t: String = attr(el, kAXTitleAttribute) ?? ""
        if !t.isEmpty { return t }
        let d: String = attr(el, kAXDescriptionAttribute) ?? ""
        if !d.isEmpty { return d }
        if let v: String = attr(el, kAXValueAttribute) { return v }
        // Chromium às vezes põe o texto num filho AXStaticText.
        return children(el).lazy.compactMap { (c: AXUIElement) -> String? in
            self.role(c) == kAXStaticTextRole ? self.attr(c, kAXValueAttribute) : nil
        }.first ?? ""
    }
    private func hintText(_ el: AXUIElement) -> String {
        let parts: [String?] = [attr(el, kAXDescriptionAttribute), attr(el, kAXTitleAttribute),
                                attr(el, kAXIdentifierAttribute), (attr(el, "AXDOMClassList") as [String]?)?.joined(separator: " "),
                                attr(el, "AXDOMIdentifier")]
        return parts.compactMap { $0 }.joined(separator: " ").lowercased()
    }
    private func isSelected(_ el: AXUIElement) -> Bool {
        if let s: Bool = attr(el, kAXSelectedAttribute), s { return true }
        if let v: NSNumber = attr(el, kAXValueAttribute), v.intValue == 1 { return true }
        return false
    }

    private func focusedWindow() -> AXUIElement? {
        guard let app = appElement() else { return nil }
        return attr(app, kAXFocusedWindowAttribute) ?? attr(app, kAXMainWindowAttribute)
    }

    /// Percorre a árvore em largura com limites, para não travar em janelas grandes.
    private func walk(_ root: AXUIElement, maxNodes: Int = 8000, visit: (AXUIElement) -> Bool) {
        var queue = [root]
        var count = 0
        while !queue.isEmpty, count < maxNodes {
            let el = queue.removeFirst()
            count += 1
            if visit(el) { return }
            queue.append(contentsOf: children(el))
        }
    }

    private func isTab(_ el: AXUIElement) -> Bool {
        let r = role(el), s = subrole(el)
        return s == "AXTabButton" || r == "AXTab" || (r == kAXRadioButtonRole && role(parent(el) ?? el) == kAXTabGroupRole)
    }

    private func isChatTab(_ el: AXUIElement) -> Bool {
        var node: AXUIElement? = parent(el)
        for _ in 0..<10 {
            guard let n = node else { return false }
            let text = hintText(n)
            if tabHints.contains(where: { text.contains($0) }) { return true }
            node = parent(n)
        }
        return false
    }

    /// Abas de chat/agente na janela em foco: (título, selecionada, elemento).
    func chatTabs() -> [(title: String, selected: Bool, element: AXUIElement)] {
        guard let window = focusedWindow() else { return [] }
        var out: [(title: String, selected: Bool, element: AXUIElement)] = []
        walk(window) { el in
            if self.isTab(el), self.isChatTab(el) {
                let t = self.label(el).trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { out.append((title: t, selected: self.isSelected(el), element: el)) }
            }
            return false
        }
        return out
    }

    func selectedChatTitle() -> String? { chatTabs().first { $0.selected }?.title }

    /// Foca a aba com este título. Retorna false se não achou.
    func focusTab(title: String) -> Bool {
        guard let tab = chatTabs().first(where: { $0.title == title }) else { return false }
        return AXUIElementPerformAction(tab.element, kAXPressAction as CFString) == .success
    }

    /// Aciona o elemento com este texto em qualquer janela do Cursor (inclusive a de agentes, cujos itens não são `AXTab`).
    func pressItem(titled title: String) -> Bool {
        guard let app = appElement() else { return false }
        let wanted = title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !wanted.isEmpty else { return false }
        let windows: [AXUIElement] = attr(app, kAXWindowsAttribute) ?? []
        var found: AXUIElement?
        for window in windows where found == nil {
            walk(window) { el in
                guard self.ownText(el) == wanted else { return false }
                found = el
                return true
            }
        }
        guard let target = found else { return false }
        return press(target) || click(target)
    }

    private func ownText(_ el: AXUIElement) -> String {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            if let text: String = attr(el, name), !text.isEmpty {
                return text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            }
        }
        return ""
    }

    private func press(_ el: AXUIElement) -> Bool {
        var node: AXUIElement? = el
        for _ in 0..<4 {
            guard let n = node else { return false }
            var names: CFArray?
            AXUIElementCopyActionNames(n, &names)
            if (names as? [String])?.contains(kAXPressAction) == true,
               AXUIElementPerformAction(n, kAXPressAction as CFString) == .success { return true }
            node = parent(n)
        }
        return false
    }

    private func click(_ el: AXUIElement) -> Bool {
        guard let pos: AXValue = attr(el, kAXPositionAttribute), let size: AXValue = attr(el, kAXSizeAttribute) else { return false }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos, .cgPoint, &p)
        AXValueGetValue(size, .cgSize, &s)
        guard s.width > 0, s.height > 0 else { return false }
        let center = CGPoint(x: p.x + s.width / 2, y: p.y + s.height / 2)
        for type in [CGEventType.leftMouseDown, .leftMouseUp] {
            CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: center, mouseButton: .left)?.post(tap: .cghidEventTap)
        }
        return true
    }

    /// Há lista/menu/pergunta aberta no foco? Decide joystick = setas (true) ou rolagem (false).
    func listIsOpen() -> Bool {
        guard let app = appElement(), let focused: AXUIElement = attr(app, kAXFocusedUIElementAttribute) else { return false }
        let listRoles: Set<String> = [kAXListRole, kAXMenuRole, kAXMenuItemRole, kAXComboBoxRole, kAXOutlineRole,
                                      kAXRowRole, kAXRadioGroupRole, kAXPopUpButtonRole, "AXListBox", "AXMenuBar"]
        if let expanded: Bool = attr(focused, kAXExpandedAttribute), expanded { return true }
        var node: AXUIElement? = focused
        for _ in 0..<5 {
            guard let n = node else { break }
            if listRoles.contains(role(n)) { return true }
            node = parent(n)
        }
        // Menus/popovers abertos aparecem como filhos AXMenu da aplicação.
        return children(app).contains { role($0) == kAXMenuRole }
    }

    /// Ponto para rolar o chat: centro do painel que contém a aba de chat selecionada,
    /// senão o terço direito da janela (onde fica o painel do agente por padrão).
    func chatScrollPoint() -> CGPoint? {
        guard let window = focusedWindow(),
              let pos: AXValue = attr(window, kAXPositionAttribute), let size: AXValue = attr(window, kAXSizeAttribute) else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        AXValueGetValue(pos, .cgPoint, &p)
        AXValueGetValue(size, .cgSize, &s)
        let mouse = NSEvent.mouseLocation
        let screenHeight = NSScreen.screens.first?.frame.height ?? 0
        let mouseTop = CGPoint(x: mouse.x, y: screenHeight - mouse.y)  // AppKit -> coordenadas globais
        if CGRect(origin: p, size: s).contains(mouseTop) { return mouseTop }
        return CGPoint(x: p.x + s.width * 0.82, y: p.y + s.height * 0.5)
    }

    /// Diagnóstico: grava a árvore de Acessibilidade da janela em foco num arquivo de texto.
    func dumpTree(to url: URL, maxNodes: Int = 6000) throws {
        guard let window = focusedWindow() else { throw NSError(domain: "SM", code: 1, userInfo: [NSLocalizedDescriptionKey: "Cursor não está aberto"]) }
        var lines: [String] = []
        func visit(_ el: AXUIElement, depth: Int) {
            guard lines.count < maxNodes, depth < 60 else { return }
            let flags = [isTab(el) ? "TAB" : nil, isSelected(el) ? "SELECTED" : nil].compactMap { $0 }.joined(separator: ",")
            let hint = hintText(el)
            lines.append(String(repeating: "  ", count: depth) + "\(role(el))/\(subrole(el)) \"\(label(el).prefix(80))\" [\(hint.prefix(120))] \(flags)")
            for c in children(el) { visit(c, depth: depth + 1) }
        }
        visit(window, depth: 0)
        try lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
    }
}
