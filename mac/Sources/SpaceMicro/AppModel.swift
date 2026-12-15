import AppKit
import ApplicationServices
import IOKit.hid
import SMCore

/// Liga tudo: teclado (HID) <-> intenções <-> Cursor (atalhos, Acessibilidade, extensão, hooks).
/// Roda inteiro na thread principal (callbacks HID e socket são agendados no main run loop).
final class AppModel: ObservableObject {
    static let version = "0.1.0"

    @Published private(set) var device: HIDKeyboard.Info?
    @Published private(set) var firmware: String?
    @Published private(set) var battery: Int?
    @Published private(set) var extensionConnected = false
    @Published private(set) var hooksInstalled = HookInstaller.isInstalled
    @Published private(set) var slots = SlotManager()
    @Published private(set) var modelIndex = 0
    @Published private(set) var lastMessage = ""
    @Published private(set) var accessibilityOK = AXIsProcessTrusted()
    @Published private(set) var inputMonitoringOK = true
    @Published var config = SMConfig.load(from: Paths.config)

    let keyboard = HIDKeyboard()
    let bridge = BridgeServer()
    let store = CursorStore()
    private let storeQueue = DispatchQueue(label: "space-micro.cursor-store", qos: .utility)
    lazy var ax = CursorAX(bundleIDs: config.cursorBundleIDs)

    private var interpreter = InputInterpreter()
    private var selector = ModelSelector(count: 1)
    private var joystick = JoystickRepeater()
    private var joystickScrolls = false
    private var touchHeld = false
    private var helloID = 1
    private var lastHello: Int64 = 0
    private var lastAXPoll: Int64 = 0
    private var lastSnapshotAt: Int64 = 0
    private var snapshotInFlight = false
    private var lastLightsPush: Int64 = 0
    private var lightsDirty = true
    /// Last read of Cursor's state.vscdb (headers + selected agent). Kept when a read fails.
    private var snapshot = CursorSnapshot.empty
    private var lastHook: (id: String, at: Int64)?
    private static let hookWindowMs: Int64 = 10_000
    private var timer: Timer?

    private func now() -> Int64 { Int64(ProcessInfo.processInfo.systemUptime * 1000) }

    func start() {
        applyConfig()
        if let data = try? Data(contentsOf: Paths.slots), let saved = try? JSONDecoder().decode(SlotManager.self, from: data) {
            slots = saved
        }
        if !FileManager.default.fileExists(atPath: Paths.config.path) { try? config.save(to: Paths.config) }

        keyboard.onChange = { [weak self] info in
            guard let self else { return }
            self.device = info
            self.firmware = nil
            self.lightsDirty = true
            self.lastHello = 0
        }
        keyboard.onMessage = { [weak self] json in self?.deviceMessage(json) }
        keyboard.onPermissionProblem = { [weak self] in
            self?.inputMonitoringOK = false
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
        keyboard.start()

        bridge.onHook = { [weak self] obj in self?.hook(obj) }
        bridge.onExtension = { [weak self] connected in self?.extensionConnected = connected }
        do { try bridge.start(path: Paths.socket) } catch { note("Falha ao abrir o socket da ponte: \(error)") }

        timer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] _ in self?.tick() }
    }

    func applyConfig() {
        interpreter.longPressMs = config.longPressMs
        interpreter.invertEncoder = config.invertEncoder
        selector.reset(count: config.models.count)
        selector.delayMs = config.modelApplyDelayMs
        joystick.repeatMs = Int64(config.scrollRepeatMs)
        ax.bundleIDs = config.cursorBundleIDs
        modelIndex = selector.index
    }

    func reloadConfig() {
        config = SMConfig.load(from: Paths.config)
        applyConfig()
        note("Configuração recarregada")
    }

    func requestAccessibility() {
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        accessibilityOK = AXIsProcessTrustedWithOptions(opts)
    }

    // MARK: - Loop

    private func tick() {
        let t = now()
        if device != nil, t - lastHello >= 1000 {
            lastHello = t
            helloID += 1
            keyboard.send(DeviceCodec.hello(id: helloID, appVersion: Self.version))
        }
        for intent in interpreter.tick(now: t) { perform(intent) }
        if let i = selector.due(now: t) { applyModel(i) }
        if let dir = joystick.tick(now: t) { joystickStep(dir) }
        if t - lastAXPoll >= 700 {
            lastAXPoll = t
            accessibilityOK = AXIsProcessTrusted()
        }
        if t - lastSnapshotAt >= 2000 { refreshSnapshot() }
        if device != nil, lightsDirty || t - lastLightsPush >= 2000 { pushLights(now: t) }
    }

    // MARK: - Cursor database (conversation titles and selection)

    /// Reads state.vscdb off the main thread and delivers the snapshot on the main thread.
    private func readSnapshot(_ done: @escaping (CursorSnapshot) -> Void) {
        let store = self.store
        storeQueue.async {
            let snap = store.snapshot()
            DispatchQueue.main.async { done(snap) }
        }
    }

    private func refreshSnapshot() {
        guard !snapshotInFlight else { return }
        snapshotInFlight = true
        lastSnapshotAt = now()
        readSnapshot { [weak self] snap in
            self?.snapshotInFlight = false
            self?.adopt(snap)
        }
    }

    /// Takes a fresh snapshot: refreshes slot titles and follows the conversation selected in Cursor.
    private func adopt(_ snap: CursorSnapshot) {
        if let error = snap.error {
            if error != snapshot.error { note("Banco do Cursor: \(error)") }
            snapshot.error = error  // keep the last good headers/selection
            return
        }
        let previous = snapshot.selectedAgent
        snapshot = snap
        var s = slots
        s.reconcile(with: snap.headers)
        if ax.isFrontmost, snap.selectedAgent != previous, let sel = snap.selectedAgent {
            s.selectedConversationChanged(id: sel, title: snap.headers.first(where: { $0.id == sel })?.displayTitle)
        }
        update(s)
    }

    /// Which conversation is focused right now (see FocusResolver for the order of sources).
    private func resolveFocus(_ fresh: CursorSnapshot, exhaustive: Bool = false) -> FocusResolution {
        let base = fresh.error == nil ? fresh : snapshot
        let hookID: String? = lastHook.flatMap { now() - $0.at <= Self.hookWindowMs ? $0.id : nil }
        let ax = self.ax
        let axAllowed = accessibilityOK
        return FocusResolver.resolve(headers: base.headers, selectedAgent: base.selectedAgent, recentHookID: hookID,
                                     axTitle: { axAllowed ? ax.selectedChatTitle() : nil }, exhaustive: exhaustive)
    }

    private func update(_ s: SlotManager) {
        guard s != slots else { return }
        slots = s
        lightsDirty = true
        if let data = try? JSONEncoder().encode(s) {
            try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
            try? data.write(to: Paths.slots, options: .atomic)
        }
    }

    private func pushLights(now t: Int64) {
        lightsDirty = false
        lastLightsPush = t
        let commands = LightSpec(rgb: extensionConnected ? 0xFFFFFF : 0xF59E0B, brightness: 0.08)
        keyboard.send(DeviceCodec.lights(agents: slots.lights(), ambient: .off, commands: commands))
    }

    // MARK: - Mensagens do teclado

    private func deviceMessage(_ json: String) {
        switch DeviceCodec.decode(json) {
        case .input(let input):
            if case .touch(let down) = input { touchHeld = down }
            for intent in interpreter.handle(input, now: now()) { perform(intent) }
        case .reply(_, let result, let error):
            if let error { note("Teclado: \(error)") }
            if let fw = result?["firmware"]?.string { firmware = fw }
            if let b = result?["battery"]?.number { battery = Int(b) }
        case .other:
            break
        }
    }

    private var cursorReady: Bool { !config.onlyWhenCursorFrontmost || ax.isFrontmost }

    private func perform(_ intent: Intent) {
        switch intent {
        case .longPressArmed:
            beep(1400, 40)
        case .bindSlot(let i):
            bind(i)
        case .focusSlot(let i):
            focus(i)
        case .command(let i):
            guard cursorReady, config.commandKeys.indices.contains(i) else { return }
            run(config.commandKeys[i].action)
        case .modelStep(let delta):
            guard !config.models.isEmpty else { return }
            let i = selector.step(delta, now: now())
            modelIndex = i
            let m = config.models[i]
            keyboard.send(DeviceCodec.ring(level: i + 1, count: config.models.count, rgb: m.rgb, ms: 2000))
        case .knobPress:
            guard cursorReady else { return }
            run(config.knobPress)
        case .joystick(let dir):
            guard cursorReady else { return }
            joystickScrolls = decideScroll(dir)
            joystickStep(joystick.press(dir, now: now()))
        case .joystickReleased:
            joystick.release()
        }
    }

    // MARK: - Slots

    /// Long press: binds the focused conversation to the key, or unbinds it if it is already there.
    private func bind(_ i: Int) {
        readSnapshot { [weak self] snap in
            guard let self else { return }
            self.adopt(snap)
            guard let conversation = self.resolveFocus(snap).conversation else {
                self.beep(400, 80)
                self.note("Não identifiquei a conversa em foco. Veja Diagnóstico > Qual conversa está em foco?")
                return
            }
            var s = self.slots
            switch s.toggle(i, with: conversation) {
            case .unbound:
                self.beep(600, 120)
                self.note("Tecla \(i + 1) desvinculada")
            case .bound:
                self.beep(2000, 60)
                self.note("Tecla \(i + 1) → \"\(conversation.title ?? ConversationTitle.placeholder)\" (\(conversation.source.label))")
            case .ignored:
                break
            }
            self.update(s)
        }
    }

    private func focus(_ i: Int) {
        let slot = slots.slots[i]
        guard slot.status != .unbound else { beep(400, 80); return }
        ax.activate()
        var s = slots
        s.focused(i)
        update(s)
        openConversation(id: slot.conversationID, title: slot.title) { [weak self] ok, how in
            guard let self else { return }
            if ok { self.note("Tecla \(i + 1): \(how)") }
            else {
                self.beep(400, 80)
                self.note("Não consegui abrir \"\(slot.title ?? ConversationTitle.placeholder)\" no Cursor")
            }
        }
    }

    /// Bridge extension first (`openComposerFromNotification`, then `openComposer`), then the
    /// Accessibility tab title. The completion gets (opened, how).
    private func openConversation(id: String?, title: String?, completion: @escaping (Bool, String) -> Void) {
        let viaAccessibility: () -> Void = { [weak self] in
            if let self, let title, self.accessibilityOK, self.ax.focusTab(title: title) {
                completion(true, "aba focada pela Acessibilidade")
            } else {
                completion(false, "")
            }
        }
        guard let id else { viaAccessibility(); return }
        bridge.execute(command: "composer.openComposerFromNotification", args: [["composerId": id]]) { [weak self] ok, _ in
            if ok { completion(true, "conversa aberta pela extensão"); return }
            guard let self else { viaAccessibility(); return }
            self.bridge.execute(command: "composer.openComposer", args: [id]) { ok2, _ in
                if ok2 { completion(true, "conversa aberta pela extensão (openComposer)") } else { viaAccessibility() }
            }
        }
    }

    // MARK: - Hooks

    private func hook(_ obj: [String: Any]) {
        guard let event = HookEvent.parse(obj) else { return }
        if let c = event.conversationID { lastHook = (c, now()) }
        var s = slots
        let focusedID = ax.isFrontmost ? snapshot.selectedAgent : nil
        if let i = s.apply(event, focusedID: focusedID) {
            if event.event == "stop", s.slots[i].status == .done { beep(1800, 50) }
        }
        if event.event == "stop" || event.event == "beforeSubmitPrompt" { lastSnapshotAt = 0 }  // refresh titles soon
        update(s)
    }

    // MARK: - Modelo

    private func applyModel(_ i: Int) {
        guard cursorReady, config.models.indices.contains(i) else { return }
        let m = config.models[i]
        run(.sequence([config.openModelPicker, .wait(180), .type(m.search), .wait(220), .shortcut("return")]))
        note("Modelo: \(m.label)")
    }

    // MARK: - Joystick

    private func decideScroll(_ dir: JoyDirection) -> Bool {
        if touchHeld { return false }  // segurando o touch = sempre setas
        switch config.joystickMode {
        case .arrows: return false
        case .scroll: return dir == .up || dir == .down
        case .auto: return (dir == .up || dir == .down) && !(accessibilityOK && ax.listIsOpen())
        }
    }

    private func joystickStep(_ dir: JoyDirection) {
        if joystickScrolls {
            let lines = Int32(config.scrollLinesPerTick) * (dir == .up ? 1 : -1)
            KeySynth.scroll(lines: lines, at: ax.chatScrollPoint())
        } else {
            KeySynth.press(dir.rawValue)
        }
    }

    // MARK: - Ações

    func run(_ action: Action) {
        switch action {
        case .none: break
        case .shortcut(let s): KeySynth.press(s)
        case .type(let text): KeySynth.type(text)
        case .wait: break
        case .cursorCommand(let id):
            bridge.execute(command: id) { [weak self] ok, err in
                if !ok { self?.note("Comando \(id) falhou: \(err ?? "?")"); self?.beep(400, 80) }
            }
        case .sequence(let steps):
            var delay = 0.0
            for step in steps {
                if case .wait(let ms) = step { delay += Double(ms) / 1000; continue }
                DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in self?.run(step) }
                delay += 0.03
            }
        }
    }

    func beep(_ hz: Int, _ ms: Int) { keyboard.send(DeviceCodec.beep(hz: hz, ms: ms)) }

    func unbind(_ i: Int) { var s = slots; s.unbind(i); update(s) }

    func note(_ text: String) {
        lastMessage = text
        NSLog("[SM] \(text)")
    }

    // MARK: - Ações do menu

    func installHooks() {
        do { try HookInstaller.install(); note("Hooks instalados em ~/.cursor/hooks.json") }
        catch { note("Erro nos hooks: \(error.localizedDescription)") }
        hooksInstalled = HookInstaller.isInstalled
    }

    func installExtension() {
        note("Instalando extensão ponte no Cursor…")
        ExtensionInstaller.install { [weak self] ok, out in
            self?.note(ok ? "Extensão instalada. Recarregue a janela do Cursor." : "Falha: \(out)")
        }
    }

    func exportAXTree() {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/cursor-ax-tree.txt")
        do { try ax.dumpTree(to: url); NSWorkspace.shared.open(url); note("Árvore salva em \(url.path)") }
        catch { note("Erro: \(error.localizedDescription)") }
    }

    /// Diagnóstico: mostra (e copia) qual conversa o app considera em foco, e por qual fonte.
    func diagnoseFocus() {
        readSnapshot { [weak self] snap in
            guard let self else { return }
            self.adopt(snap)
            let base = snap.error == nil ? snap : self.snapshot
            var report = self.resolveFocus(snap, exhaustive: true).report
            report += "\n\nBanco: \(self.store.path)\nConversas lidas: \(base.headers.count)"
            if let e = snap.error { report += "\nErro de leitura: \(e)" }
            report += "\nCursor em primeiro plano: \(self.ax.isFrontmost ? "sim" : "não")"
            report += "\nExtensão ponte: \(self.extensionConnected ? "conectada" : "desconectada")"
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
            self.note("Diagnóstico de foco copiado para a área de transferência")
            let alert = NSAlert()
            alert.messageText = "Conversa em foco no Cursor"
            alert.informativeText = report + "\n\n(Copiado para a área de transferência.)"
            alert.addButton(withTitle: "OK")
            NSApp.activate()
            alert.runModal()
        }
    }

    func discoverCommands() {
        bridge.listCommands(filter: "composer|chat|agent|aichat|model") { [weak self] list in
            let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Desktop/cursor-commands.txt")
            try? list.sorted().joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
            if list.isEmpty { self?.note("Extensão ponte não respondeu") }
            else { NSWorkspace.shared.open(url); self?.note("\(list.count) comandos salvos em \(url.path)") }
        }
    }

    func openConfig() {
        if !FileManager.default.fileExists(atPath: Paths.config.path) { try? config.save(to: Paths.config) }
        NSWorkspace.shared.open(Paths.config)
    }
}
