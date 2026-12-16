import AppKit
import ApplicationServices
import SMCore

/// Leitura e controle da interface do Cursor pela API de Acessibilidade.
/// O Cursor é Electron: é preciso ligar AXManualAccessibility para expor a árvore da web.
/// As heurísticas (quais "abas" são chats) ficam em `tabHints` e podem ser afinadas
/// com o diagnóstico "Exportar árvore de Acessibilidade" no menu.
final class CursorAX {
    var bundleIDs: [String]
    /// Pedaços de texto procurados nos ancestrais (descrição/título/identificador/classes DOM)
    /// para distinguir abas de chat/agente das abas de arquivo do editor.
    var tabHints = ["agent", "chat", "composer", "aichat", "conversation"]

    init(bundleIDs: [String]) { self.bundleIDs = bundleIDs }

    var app: NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first { bundleIDs.contains($0.bundleIdentifier ?? "") || $0.localizedName == "Cursor" }
    }

    var isFrontmost: Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        return bundleIDs.contains(front.bundleIdentifier ?? "") || front.localizedName == "Cursor"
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

    // MARK: - Effort: model button and picker

    /// What was found for the composer's model button (for the trace and the effort parser).
    struct ModelButtonReading {
        var found = false
        /// The text that carries the model (and effort) name; nil when nothing matched.
        var text: String?
        var role = ""
        var windows = 0
        /// Up to 6 candidates as `role:'text'`, to tune the search from a log.
        var candidates: [String] = []
    }

    struct ModelButtonLookup {
        var element: AXUIElement?
        var reading = ModelButtonReading()
    }

    struct PickerOutcome {
        var ok = false
        var steps: [String] = []
    }

    private var cachedModelButton: (element: AXUIElement, modelName: String)?

    func invalidateModelButton() {
        stateLock.lock()
        cachedModelButton = nil
        stateLock.unlock()
    }

    private func collectStaticTexts(_ el: AXUIElement, depth: Int, into parts: inout [String]) {
        guard depth > 0 else { return }
        for c in children(el) {
            if role(c) == kAXStaticTextRole, let v: String = attr(c, kAXValueAttribute), !v.isEmpty { parts.append(v) }
            collectStaticTexts(c, depth: depth - 1, into: &parts)
        }
    }

    private func rawText(_ el: AXUIElement) -> String {
        for name in [kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute] {
            if let text: String = attr(el, name), !text.isEmpty { return text }
        }
        return ""
    }

    /// The element's own text, its descendants' static texts, and both together.
    private func textVariants(_ el: AXUIElement) -> [String] {
        var parts: [String] = []
        collectStaticTexts(el, depth: 3, into: &parts)
        let inner = parts.joined(separator: " ")
        let own = rawText(el)
        var out: [String] = []
        for candidate in [own, inner, own + " " + inner] {
            let text = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty, !out.contains(text) { out.append(text) }
        }
        return out
    }

    private func topLeft(_ el: AXUIElement) -> CGPoint? {
        guard let pos: AXValue = attr(el, kAXPositionAttribute) else { return nil }
        var p = CGPoint.zero
        AXValueGetValue(pos, .cgPoint, &p)
        return p
    }

    /// Tolerant search for the composer's model button: buttons (or groups / static texts) whose text
    /// contains the model's display name. `accepts` says whether a text yields an effort level; the best
    /// candidate is an accepted button, the lowest on screen (the composer sits at the bottom).
    func locateModelButton(modelName: String, accepts: (String) -> Bool) -> ModelButtonLookup {
        let wanted = modelName.lowercased()
        var lookup = ModelButtonLookup()
        stateLock.lock()
        let cached = cachedModelButton
        stateLock.unlock()
        if let cached, cached.modelName == wanted {
            for text in textVariants(cached.element) where text.lowercased().contains(wanted) && accepts(text) {
                lookup.element = cached.element
                lookup.reading = ModelButtonReading(found: true, text: text, role: role(cached.element), windows: 0,
                                                    candidates: ["cached:\(role(cached.element))"])
                return lookup
            }
        }
        guard let app = appElement() else { return lookup }
        let windows: [AXUIElement] = attr(app, kAXWindowsAttribute) ?? []
        lookup.reading.windows = windows.count
        struct Candidate { let element: AXUIElement; let role: String; let text: String; let accepted: Bool; let score: Int; let y: CGFloat }
        var found: [Candidate] = []
        for window in windows {
            walk(window, maxNodes: 6000) { el in
                let r = self.role(el)
                let buttonLike = r == kAXButtonRole || r == kAXPopUpButtonRole || r == "AXMenuButton"
                guard buttonLike || r == kAXStaticTextRole || r == kAXGroupRole else { return false }
                let variants = buttonLike ? self.textVariants(el) : [self.rawText(el)]
                let matching = variants.filter { $0.lowercased().contains(wanted) }
                guard !matching.isEmpty else { return false }
                let accepted = matching.first(where: accepts)
                let score = (accepted != nil ? 10 : 0) + (buttonLike ? 3 : (r == kAXGroupRole ? 1 : 0))
                found.append(Candidate(element: el, role: r, text: accepted ?? matching[0], accepted: accepted != nil,
                                       score: score, y: self.topLeft(el)?.y ?? 0))
                return false
            }
        }
        lookup.reading.candidates = found.prefix(6).map { "\($0.role):'\($0.text.prefix(60))'" }
        let ranked = found.sorted { ($0.score, $0.y) > ($1.score, $1.y) }
        guard var best = ranked.first else { return lookup }
        var chosen = best.element
        if !best.accepted {   // the level may live in a sibling text: look at the parents' text
            var node = parent(best.element)
            for _ in 0..<2 {
                guard let n = node else { break }
                if let text = textVariants(n).first(where: { $0.lowercased().contains(wanted) && accepts($0) }) {
                    chosen = n
                    best = Candidate(element: n, role: role(n), text: text, accepted: true, score: best.score, y: best.y)
                    break
                }
                node = parent(n)
            }
        }
        lookup.element = chosen
        lookup.reading.found = true
        lookup.reading.text = best.text
        lookup.reading.role = best.role
        if best.accepted {
            stateLock.lock()
            cachedModelButton = (chosen, wanted)
            stateLock.unlock()
        }
        return lookup
    }

    private struct PickerItem {
        let element: AXUIElement
        let role: String
        let text: String
        let inMenu: Bool
    }

    private func isInMenu(_ el: AXUIElement) -> Bool {
        var node: AXUIElement? = el
        for _ in 0..<10 {
            guard let n = node else { return false }
            let r = role(n)
            if r == kAXMenuRole || r == kAXListRole || r == "AXListBox" || r == "AXPopover" { return true }
            let hint = hintText(n)
            if ["menu", "options", "popover", "listbox", "radix"].contains(where: { hint.contains($0) }) { return true }
            node = parent(n)
        }
        return false
    }

    /// First element (menu ones preferred) in any window or app-level menu whose text satisfies `matches`.
    private func findPickerItem(where matches: (String) -> Bool) -> PickerItem? {
        guard let app = appElement() else { return nil }
        let windows: [AXUIElement] = attr(app, kAXWindowsAttribute) ?? []
        let roots: [AXUIElement] = windows + children(app).filter { role($0) == kAXMenuRole }
        var best: PickerItem?
        for root in roots {
            walk(root, maxNodes: 4000) { el in
                let text = self.label(el).trimmingCharacters(in: .whitespacesAndNewlines)
                guard !text.isEmpty, text.count < 80, matches(text) else { return false }
                let item = PickerItem(element: el, role: self.role(el), text: text, inMenu: self.isInMenu(el))
                if best == nil || (item.inMenu && best?.inMenu == false) { best = item }
                return item.inMenu   // a menu item settles the search
            }
            if best?.inMenu == true { break }
        }
        return best
    }

    private func pickerLooksOpen(_ parameter: EffortParameter) -> Bool {
        let item = findPickerItem { text in
            EffortPickerMatch.isParameterEntry(text, parameter: parameter)
                || parameter.values.indices.contains { EffortPickerMatch.isValueItem(text, parameter: parameter, index: $0) }
        }
        return item?.inMenu == true
    }

    /// Opens the model picker of the active composer, presses the level `index` of `parameter` (through the
    /// parameter's submenu when needed), makes sure the picker is closed and gives the focus back.
    /// Time-boxed; every stage is described in `steps` for the trace.
    func selectEffort(modelName: String, parameter: EffortParameter, index: Int, budgetSeconds: Double = 1.2,
                      accepts: (String) -> Bool) -> PickerOutcome {
        var out = PickerOutcome()
        let start = Date()
        func ms() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        guard let app = appElement() else { out.steps.append("Cursor not running"); return out }
        let focusedBefore: AXUIElement? = attr(app, kAXFocusedUIElementAttribute)
        let lookup = locateModelButton(modelName: modelName, accepts: accepts)
        out.steps.append("model button found=\(lookup.reading.found) role=\(lookup.reading.role) text='\(lookup.reading.text ?? "")'"
                         + " windows=\(lookup.reading.windows) candidates=\(lookup.reading.candidates) at \(ms()) ms")
        guard let button = lookup.element else { return out }
        guard press(button) || click(button) else { out.steps.append("could not press the model button"); return out }
        out.steps.append("pressed the model button at \(ms()) ms")
        let deadline = start.addingTimeInterval(budgetSeconds)
        var lastEntryPress = Date.distantPast
        while Date() < deadline, !out.ok {
            usleep(40_000)
            if let item = findPickerItem(where: { EffortPickerMatch.isValueItem($0, parameter: parameter, index: index) }) {
                out.steps.append("value item role=\(item.role) text='\(item.text)' inMenu=\(item.inMenu) at \(ms()) ms")
                if press(item.element) || click(item.element) {
                    out.ok = true
                    out.steps.append("pressed the value item at \(ms()) ms")
                } else {
                    out.steps.append("could not press the value item")
                }
            } else if Date().timeIntervalSince(lastEntryPress) > 0.3,
                      let entry = findPickerItem(where: { EffortPickerMatch.isParameterEntry($0, parameter: parameter) }),
                      entry.inMenu {
                out.steps.append("parameter entry role=\(entry.role) text='\(entry.text)' pressed at \(ms()) ms")
                _ = press(entry.element) || click(entry.element)
                lastEntryPress = Date()
            }
        }
        if !out.ok { out.steps.append("value item not found within \(ms()) ms") }
        let closeBy = Date().addingTimeInterval(0.3)
        while out.ok, Date() < closeBy, pickerLooksOpen(parameter) { usleep(30_000) }
        if pickerLooksOpen(parameter) {
            out.steps.append("picker still open: Escape")
            KeySynth.press("escape")
            usleep(60_000)
        }
        if let focusedBefore { AXUIElementSetAttributeValue(focusedBefore, kAXFocusedAttribute as CFString, kCFBooleanTrue) }
        out.steps.append("done ok=\(out.ok) in \(ms()) ms")
        return out
    }
}
