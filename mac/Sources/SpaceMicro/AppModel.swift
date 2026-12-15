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
    lazy var ax = CursorAX(bundleIDs: config.cursorBundleIDs)

    private var interpreter = InputInterpreter()
    private var selector = ModelSelector(count: 1)
    private var joystick = JoystickRepeater()
    private var joystickScrolls = false
    private var touchHeld = false
    private var helloID = 1
    private var lastHello: Int64 = 0
    private var lastAXPoll: Int64 = 0
    private var lastLightsPush: Int64 = 0
    private var lightsDirty = true
    private var selectedTitle: String?
    private var lastHookAt: [String: Int64] = [:]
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
            if accessibilityOK, ax.isFrontmost { pollCursor() }
        }
        if device != nil, lightsDirty || t - lastLightsPush >= 2000 { pushLights(now: t) }
    }

    private func pollCursor() {
        let title = ax.selectedChatTitle()
        guard title != selectedTitle else { return }
        selectedTitle = title
        var s = slots
        s.selectedTabChanged(title: title)
        // Renomeação automática: a conversa com hook recente é a da aba em foco.
        if let title, let latest = lastHookAt.max(by: { $0.value < $1.value }), now() - latest.value < 4000 {
            s.retitle(conversationID: latest.key, to: title)
        }
        update(s)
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

    private func bind(_ i: Int) {
        var s = slots
        let title = accessibilityOK ? ax.selectedChatTitle() : nil
        if let title, s.slots[i].title == title {
            s.unbind(i)  // toque longo na mesma aba = desvincular
            beep(600, 120)
            note("Tecla \(i + 1) desvinculada")
        } else {
            s.bind(i, title: title)
            beep(2000, 60)
            note(title.map { "Tecla \(i + 1) → \"\($0)\"" } ?? "Tecla \(i + 1) vinculada (aba será aprendida no próximo prompt)")
        }
        update(s)
    }

    private func focus(_ i: Int) {
        guard slots.slots[i].status != .unbound else { beep(400, 80); return }
        ax.activate()
        var ok = false
        if let title = slots.slots[i].title { ok = ax.focusTab(title: title) }
        if !ok { beep(400, 80); note("Não achei a aba \"\(slots.slots[i].title ?? "?")\" no Cursor") }
        var s = slots
        s.focused(i)
        update(s)
    }

    // MARK: - Hooks

    private func hook(_ obj: [String: Any]) {
        guard let event = HookEvent.parse(obj) else { return }
        if let c = event.conversationID { lastHookAt[c] = now() }
        var s = slots
        let title = ax.isFrontmost && accessibilityOK ? ax.selectedChatTitle() : selectedTitle
        if let i = s.apply(event, selectedTitle: title) {
            if event.event == "stop", s.slots[i].status == .done { beep(1800, 50) }
        }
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
