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
    /// What the keyboard LEDs show now (also while disconnected). Sent to the device and rendered by the UI.
    @Published private(set) var lightFrame = LightFrame.off
    @Published private(set) var modelIndex = 0
    @Published private(set) var currentMode: CursorMode?
    @Published private(set) var currentModelID: String?
    @Published private(set) var effortSummary: String?
    @Published private(set) var activeProfile = 1
    @Published private(set) var profiles = ProfileSet.default
    @Published private(set) var lastMessage = ""
    @Published private(set) var accessibilityOK = AXIsProcessTrusted()
    @Published private(set) var inputMonitoringOK = true
    @Published var config = SMConfig.load(from: Paths.config)
    @Published private(set) var lastExternalApp: ExternalApp?
    @Published private(set) var lastHookNote = "—"

    struct ExternalApp: Equatable {
        let bundleID: String
        let name: String
    }

    let keyboard = HIDKeyboard()
    let bridge = BridgeServer()
    let store = CursorStore()
    private let storeQueue = DispatchQueue(label: "space-micro.cursor-store", qos: .utility)
    lazy var ax = CursorAX()
    /// Which process is the IDE (Cursor or a renamed Cursor build): the single source for AX, the bar
    /// observer, the database and the status strip.
    let ide = IDELocator()
    /// The live sync panel (Diagnóstico); updated at 10 Hz only while it is shown.
    let syncPanel = SyncPanelModel()
    @Published private(set) var ideLinked = false
    @Published private(set) var targetIDEName = "Cursor"
    private var lastIDERefreshAt: Int64 = -1_000_000
    private static let ideRefreshEveryMs: Int64 = 1000
    /// When the knob rests (the authority's confirmation clock starts then).
    private var knob = KnobRest()
    /// The ring eases from one colour to the next (effort or mode change); the published frame carries it.
    private var ringTransition = RingTransition()
    /// The last frame sent to the keyboard (a ring-only change is sent as a small `ambient` message).
    private var lastSentFrame: LightFrame?
    /// How late the 20 ms main loop runs (shown in the sync panel).
    private var loopLag = LoopLagMeter(periodMs: 20)
    /// Where the main thread's time goes, per subsystem, and the background queues' (sync panel).
    private let mainTimings = TimingBoard()
    private let backgroundTimings = TimingBoard()
    /// The effort log is written here, never on the main thread.
    private let logQueue = DispatchQueue(label: "space-micro.effort-log", qos: .utility)
    /// A knob run whose first action (direct selection or press) has not gone out yet.
    private var firstActionPending = false
    /// A model change read from the IDE during a knob session waits for the session to end.
    private var deferredModelChange = false
    private var sync = SyncDiagnostics()
    private var lastSyncPanelAt: Int64 = 0
    private var lastBarReading: ComposerBarReading?

    private var interpreter = InputInterpreter()
    private var picker = LiveModelPicker()
    private var pickerKeys = PacedQueue<PickerAction>(minGapMs: 90, capacity: 40)
    private var pickerSettleUntil: Int64 = 0
    private var lastPickerConfirmAt: Int64 = 0
    private var joystick = JoystickRepeater()
    private var joystickCommand = ProfileCommand.none
    private var modeRefreshToken = 0
    private enum PacedKey { case mode }
    private var pacedKeys = PacedQueue<PacedKey>(minGapMs: 100)
    /// The single live source for model, effort and mode: the composer bar read through Accessibility,
    /// event driven (see `ComposerBarObserver`). The database is only the slow, low-confidence reconciler.
    private lazy var observer = ComposerBarObserver()
    private lazy var pickerRoute = AXPickerRoute(observer: observer, cursorIsFrontmost: { [weak self] in self?.ax.isFrontmost ?? false })
    /// Route B (the picker menus) waits for the UI, so it never runs on the main thread.
    private let pickerQueue = DispatchQueue(label: "space-micro.picker-route", qos: .userInteractive)
    /// The fast selected-agent read has its own queue so it never waits behind the heavy snapshot.
    private let agentQueue = DispatchQueue(label: "space-micro.selected-agent", qos: .userInteractive)
    private var pickerHealth = PickerRouteHealth()
    private var mirror = LiveMirror()
    private var agentPollInFlight = false
    private var lastAgentPollAt: Int64 = 0
    private var lastAgentChangeAt: Int64 = -1_000_000
    private var lastFrontCheckAt: Int64 = 0
    private var cursorFrontSince: Int64?
    /// What the app just did and when, to log how long the screen took to show it.
    private var pendingAction: (name: String, at: Int64)?
    private var lastAXTraceKey = ""
    private var directBusy = false
    /// Bumped whenever a direct selection in flight stops being about the current agent/model: its late
    /// answer is then ignored instead of acting on (or fixing a target for) something else.
    private var directGeneration = 0
    /// The bridge said `setModelParams` is not for this window kind (Agents window): do not ask again
    /// until the window kind changes.
    private var setParamsRefused = false
    /// Parameters of the current model as the database last reported them (for `setModelParams`).
    private var lastParameters: [String: String] = [:]
    @Published private(set) var liveSourceText = EffortDiagnosticsStrings.sourceNone
    private static let agentPollEveryMs: Int64 = 100
    private static let frontCheckEveryMs: Int64 = 100
    private static let pickerFrontMs: Int64 = 250
    private static let effortCommands = ["glass.cycleModelParameter", "composer.cycleModelParameter"]
    private static let effortReadEveryMs: Int64 = 250
    private static let pressTimeoutSeconds = 1.8
    private static let agentConfirmMs: Int64 = 600
    private static let agentConfirmPollMs = 30
    private static let blindPressGapMs = 60
    private var modeGuard = OptimisticValue<String>()
    private var effort = EffortTracker()
    private var bindingSlot: Int?
    private var ringFlash: (rgb: UInt32, until: Int64)?
    private var modelCatalog = CursorModelSettings(enabled: [], catalog: [])
    private var lastInputAt: Int64 = 0
    private var lastLiveSyncAt: Int64 = 0
    /// Database reconciler: only while the bar is not being read, and slow (the database lags anyway).
    private static let dbReconcileEveryMs: Int64 = 1000
    private static let liveSyncQuietMs: Int64 = 800
    private var lastMissingAccessNoteAt: Int64 = 0
    private static let missingAccessNoteEveryMs: Int64 = 3000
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
    private static let pickerOpenSettleMs: Int64 = 220
    private static let afterChangeSyncMs = 250
    private static let effortRingMs = 2000
    private static let pickerFlashWindowMs: Int64 = 3000
    private static let snapshotEveryMs: Int64 = 750
    private var timer: Timer?

    private static func clockMs() -> Int64 { Int64(ProcessInfo.processInfo.systemUptime * 1000) }
    private func now() -> Int64 { Self.clockMs() }

    /// Append-only trace of the whole effort path (~/Library/Logs/SpaceMicro/effort.log).
    private let effortLog = EffortLogFile(url: Paths.effortLog)

    private func trace(_ event: EffortTraceEvent, at date: Date = Date()) {
        let line = EffortTrace.line(event, state: effort.traceState, at: date)
        let log = effortLog
        logQueue.async { log.append(line) }
    }

    func start() {
        loadProfiles()
        refreshIDE(now: now(), force: true)
        loadCursorModels()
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
        keyboard.onMessage = { [weak self] json in self?.mainTimings.measure("device-input") { self?.deviceMessage(json) } }
        let background = backgroundTimings
        keyboard.onSent = { ms in background.record("hid-send", ms: ms) }
        keyboard.onPermissionProblem = { [weak self] in
            self?.inputMonitoringOK = false
            _ = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        }
        keyboard.start()

        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication else { return }
            self?.appActivated(app)
        }

        bridge.onHook = { [weak self] obj in self?.hook(obj) }
        bridge.onExtension = { [weak self] connected in
            guard let self else { return }
            self.extensionConnected = connected
            self.trace(.note(connected
                ? "bridge extension connected, version \(self.bridge.extensionVersion), cycleN \(self.bridge.supportsCycleN)"
                : "bridge extension disconnected"))
        }
        do { try bridge.start(path: Paths.socket) } catch { note("Falha ao abrir o socket da ponte: \(error)") }

        observer.setCatalog(modelCatalog.catalog)
        observer.timings = backgroundTimings
        observer.onSample = { [weak self] sample in self?.mainTimings.measure("bar-sample") { self?.barSample(sample) } }
        observer.onStale = { [weak self] reason in self?.syncEvent(.stale, reason) }
        observer.onWindowEvent = { [weak self] name in self?.pollAgentNow(reason: name) }
        observer.onTrace = { [weak self] event, date in
            self?.trace(event, at: date)
            if case .relocate(let reason, let nodes, let ms, let matched) = event {
                self?.syncEvent(.relocate, "\(reason) matched=\(matched) nodes=\(nodes) \(ms) ms")
            }
        }
        observer.onLost = { [weak self] reason in self?.pollAgentNow(reason: "bar-lost: \(reason)") }
        observer.start()
        syncPanel.onCopy = { [weak self] in self?.copyEffortLog() }

        // .common (not the default mode) so menus, modal alerts and event tracking do not stop the
        // heartbeat; without hello every 1 s the firmware drops back to plug and play after 3 s.
        let t = Timer(timeInterval: 0.02, repeats: true) { [weak self] _ in self?.tick() }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    // MARK: - IDE of the active profile

    /// The IDE the active profile drives.
    private var activeIDE: IDETarget { interpreter.profile.ide }
    var activeIDEName: String { activeIDE.name }
    private var drivesCursor: Bool { activeIDE.driver == .cursor }

    private func appActivated(_ app: NSRunningApplication) {
        guard let id = app.bundleIdentifier else { return }
        if id != Bundle.main.bundleIdentifier {
            lastExternalApp = ExternalApp(bundleID: id, name: app.localizedName ?? id)
        }
        refreshIDE(now: now(), force: true)
        guard ide.resolved.matches(bundleID: id) else {
            cursorFrontSince = nil
            return
        }
        cursorFrontSince = now()
        observer.setFrontmost(true)
        observer.requestRead("app-activated")
        pollAgentNow(reason: "app-activated")
        readSnapshot { [weak self] snap in
            guard let self else { return }
            self.adopt(snap)
            self.syncWithCursor(now: self.now(), force: true)
        }
    }

    /// "Usar o app da frente" in the configuration window: the edited profile now drives that app.
    func frontAppTarget() -> IDETarget? {
        lastExternalApp.map { app in
            let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: app.bundleID)
            return IDETarget.detect(bundleID: app.bundleID, name: app.name, product: ide.product(of: url))
        }
    }

    /// Apps that can be chosen as the IDE of a profile: the ones running now, plus Cursor. A renamed
    /// Cursor build (its product.json says so) is offered as a Cursor-type IDE.
    func runningApps() -> [IDETarget] {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
        let targets = apps.compactMap { app in
            app.bundleIdentifier.map { IDETarget.detect(bundleID: $0, name: app.localizedName ?? $0, product: ide.product(of: app.bundleURL)) }
        }
        let withCursor = targets.contains { $0.driver == .cursor } ? targets : [IDETarget.cursor] + targets
        return withCursor.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private var ideFront: Bool {
        if drivesCursor { return ax.isFrontmost }
        return NSWorkspace.shared.frontmostApplication?.bundleIdentifier == activeIDE.bundleID
    }

    private var canAct: Bool { !config.onlyWhenCursorFrontmost || ideFront }

    /// Runs `work` now, or after bringing the profile's IDE forward when it is not in front.
    private func withIDE(_ work: @escaping () -> Void) {
        guard config.onlyWhenCursorFrontmost, !ideFront else { work(); return }
        guard config.activateIDEOnInput else { return }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: activeIDE.bundleID).first else {
            note("\(activeIDE.name) não está aberta")
            beep(400, 60)
            return
        }
        app.activate()
        waitUntilIDEFront(attempts: 10, work: work)
    }

    private func waitUntilIDEFront(attempts: Int, work: @escaping () -> Void) {
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(120)) { [weak self] in
            guard let self else { return }
            if self.ideFront || attempts <= 1 {
                DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(180), execute: work)
            } else {
                self.waitUntilIDEFront(attempts: attempts - 1, work: work)
            }
        }
    }

    /// Effort, model and mode state live in Cursor's database; other IDEs only get shortcuts.
    private func withCursorDriver(_ work: @escaping () -> Void) {
        guard drivesCursor else {
            note("Esta função só existe no Cursor")
            return
        }
        withIDE(work)
    }

    /// Resolves the IDE again (every second, on app activation and on profile changes) and points every
    /// reader at it. Cheap: product.json files are cached per bundle.
    private func refreshIDE(now t: Int64, force: Bool = false) {
        guard force || t - lastIDERefreshAt >= Self.ideRefreshEveryMs else { return }
        lastIDERefreshAt = t
        let changed = ide.refresh(profileIDE: interpreter.profile.ide, configuredBundleIDs: config.cursorBundleIDs)
        if ideLinked != ide.resolved.isRunning { ideLinked = ide.resolved.isRunning }
        if targetIDEName != ide.resolved.name { targetIDEName = ide.resolved.name }
        guard changed || force else { return }
        ax.setTarget(pid: ide.pid)
        observer.setTarget(pid: ide.pid)
        let dbChanged = store.path != ide.dbPath
        store.setPath(ide.dbPath)
        guard changed else { return }
        trace(.note("IDE resolved: \(ide.summary)"))
        syncEvent(.ide, "\(ide.resolved.name) pid=\(IDELocator.pidText(ide.pid)) db=\(ide.dbFound ? "ok" : "missing")")
        // No relocation here: the observer re-attaches (and searches) by itself only when the pid changes.
        if dbChanged {
            lastSnapshotAt = 0
            loadCursorModels()
        }
    }

    // MARK: - Profiles

    private func loadProfiles() {
        let loaded = ProfileStore.load(try? Data(contentsOf: Paths.profiles))
        profiles = loaded.set
        if loaded.migrated { saveProfiles() }
        interpreter.profile = profiles.profile(number: activeProfile)
    }

    private func saveProfiles() {
        guard let data = try? ProfileStore.encode(profiles) else { return }
        try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
        try? data.write(to: Paths.profiles, options: .atomic)
    }

    /// The firmware reports the profile (sm.hello reply, device.status or sm.profile event): follow it.
    private func adoptProfile(_ n: Int) {
        guard (1...ProfileSet.profileCount).contains(n) else { return }
        guard n != activeProfile else { return }
        activeProfile = n
        interpreter.profile = profiles.profile(number: n)
        refreshIDE(now: now(), force: true)
        lightsDirty = true
        note("Perfil \(n)")
    }

    /// The configuration window edited the profiles: save, and apply at once when the active one changed.
    func updateProfiles(_ set: ProfileSet) {
        guard set != profiles else { return }
        profiles = set
        saveProfiles()
        interpreter.profile = profiles.profile(number: activeProfile)
        refreshIDE(now: now(), force: true)
        lightsDirty = true
    }

    func setStatusColor(_ rgb: UInt32, for status: AgentStatus) {
        config.statusColors[status] = rgb
        persistStatusColors()
    }

    func resetStatusColors() {
        config.statusColors = .default
        persistStatusColors()
    }

    private func persistStatusColors() {
        try? config.save(to: Paths.config)
        lightsDirty = true
    }

    /// Live effort for the status strip: 0-based level and number of levels.
    var effortLevel: (index: Int?, count: Int?) { (effort.levelIndex, effort.levelCount) }
    var effortRGB: UInt32? {
        effort.currentValue.flatMap { config.ringColors.effort($0, model: catalogModelID) } ?? effort.rgb
    }
    /// Configured colour of every level of the model's effort (index = level), for the status strip.
    var effortLevelColors: [UInt32] {
        guard case .known(let parameter) = effort.support else { return [] }
        let count = parameter.values.count
        return parameter.values.enumerated().map { i, value in
            config.ringColors.effort(value, model: catalogModelID) ?? EffortRamp.color(index: i, count: count)
        }
    }
    private var catalogModelID: String? { modelCatalog.model(matching: currentModelID)?.id }

    /// Enabled Cursor models that have an effort parameter (levels already without the blocked ones).
    var effortModels: [CursorModel] {
        modelCatalog.enabled.compactMap { id in modelCatalog.catalog.first { $0.id == id && $0.effort != nil } }
    }
    var modeRGB: UInt32? { currentMode.map { config.ringColors.mode($0.id) } }

    func setModeColor(_ rgb: UInt32, for id: String) {
        config.ringColors.modes[id] = rgb
        persistStatusColors()
    }

    func setEffortColor(_ rgb: UInt32, for value: String, model: String?) {
        config.ringColors.setEffort(rgb, for: value, model: model)
        persistStatusColors()
    }

    func clearEffortColors(model: String) {
        config.ringColors.clearEfforts(model: model)
        persistStatusColors()
    }

    func resetRingColors() {
        config.ringColors = .default
        persistStatusColors()
    }

    /// Name of the model for the status strip (the knob's choice, else what Cursor reports).
    var modelLabel: String? {
        if let other = otherModelName { return other }
        return config.models.indices.contains(modelIndex) ? config.models[modelIndex].label : nil
    }

    /// Asks the keyboard to switch profile ("Usar no teclado" in the configuration window).
    func selectProfile(_ n: Int) {
        guard (1...ProfileSet.profileCount).contains(n) else { return }
        helloID += 1
        keyboard.send(DeviceCodec.profileSet(id: helloID, n: n))
        adoptProfile(n)   // the firmware emits no event after sm.profile.set
    }

    /// Os modelos do knob são os habilitados no Cursor; sem leitura, vale a lista do config.json.
    private func loadCursorModels() {
        guard let settings = store.modelSettings() else { return }
        modelCatalog = settings
        observer.setCatalog(settings.catalog)
        let presets = CursorModelMenu.presets(for: settings)
        if !presets.isEmpty { config.models = presets }
        refreshEffortSupport()
    }

    func applyConfig() {
        interpreter.longPressMs = config.longPressMs
        interpreter.invertEncoder = config.invertEncoder
        joystick.repeatMs = Int64(config.scrollRepeatMs)
        refreshIDE(now: now(), force: true)
        modelIndex = min(modelIndex, max(0, config.models.count - 1))
    }

    func reloadConfig() {
        config = SMConfig.load(from: Paths.config)
        loadCursorModels()
        applyConfig()
        note("Configuração recarregada")
    }

    /// Clears a stale Accessibility entry (a rebuild with another signature keeps the old, now
    /// invalid one checked in System Settings) and asks again, which re-adds the app to the list.
    func requestAccessibility() {
        if !AXIsProcessTrusted(), let id = Bundle.main.bundleIdentifier {
            let reset = Process()
            reset.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
            reset.arguments = ["reset", "Accessibility", id]
            try? reset.run()
            reset.waitUntilExit()
        }
        let opts = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        accessibilityOK = AXIsProcessTrustedWithOptions(opts)
    }

    /// Without Accessibility macOS silently drops every synthesized key, so say so instead of
    /// pretending the action happened.
    private var canSendKeys: Bool {
        if AXIsProcessTrusted() { return true }
        accessibilityOK = false
        let t = now()
        if t - lastMissingAccessNoteAt > Self.missingAccessNoteEveryMs {
            lastMissingAccessNoteAt = t
            note("Sem permissão de Acessibilidade: o Cursor não recebe as teclas. Use o botão do menu.")
            beep(400, 80)
        }
        return false
    }

    // MARK: - Loop

    private func tick() {
        let t = now()
        loopLag.tick(t)
        let m = mainTimings
        if device != nil, t - lastHello >= 1000 {
            lastHello = t
            helloID += 1
            m.measure("hello") { _ = keyboard.send(DeviceCodec.hello(id: helloID, appVersion: Self.version)) }
        }
        m.measure("input") {
            for intent in interpreter.tick(now: t) { perform(intent) }
            if let key = pacedKeys.pop(now: t) {
                sendPaced(key, now: t)
                if pacedKeys.isEmpty { scheduleQuickSync() }
            }
        }
        m.measure("ide") { refreshIDE(now: t) }
        m.measure("effort") {
            effortTick(now: t)
            effortSessionTick(now: t)
        }
        m.measure("picker-joystick") {
            if t >= pickerSettleUntil, let action = pickerKeys.pop(now: t) { sendPicker(action, now: t) }
            confirmPickerIfIdle(now: t)
            if joystick.tick(now: t) != nil { runJoystick(joystickCommand) }
        }
        if t - lastAXPoll >= 700 {
            lastAXPoll = t
            let trusted = m.measure("ax-trusted") { AXIsProcessTrusted() }
            if accessibilityOK != trusted { accessibilityOK = trusted }   // no re-render of every view when unchanged
        }
        m.measure("db-dispatch") {
            if t - lastSnapshotAt >= Self.snapshotEveryMs { refreshSnapshot() }
            if t - lastAgentPollAt >= Self.agentPollEveryMs { pollAgentNow(reason: "poll") }
        }
        m.measure("front") { if t - lastFrontCheckAt >= Self.frontCheckEveryMs { updateFrontmost(now: t) } }
        m.measure("live-source") {
            trackLiveSource(now: t)
            if !mirror.isBarFresh(now: t), t - lastLiveSyncAt >= Self.dbReconcileEveryMs { syncWithCursor(now: t) }
        }
        m.measure("lights") {
            let frameChanged = refreshLightFrame(now: t)
            if device != nil, lightsDirty || frameChanged || t - lastLightsPush >= 2000 { pushLights(now: t) }
        }
        m.measure("sync-panel") { publishSyncPanel(now: t) }
    }

    // MARK: - Cursor database (conversation titles and selection)

    /// Reads state.vscdb off the main thread and delivers the snapshot on the main thread.
    private func readSnapshot(_ done: @escaping (CursorSnapshot) -> Void) {
        let store = self.store
        let boundIDs = slots.slots.compactMap { $0.status != .unbound ? $0.conversationID : nil }
        let background = backgroundTimings
        storeQueue.async {
            let snap = background.measure("db-snapshot") { store.snapshot(boundIDs: boundIDs) }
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
        if snap.selectedAgent != previous { followAgent(snap.selectedAgent, source: "snapshot") }
        var s = slots
        s.reconcile(with: snap.headers)
        s.applyPendingQuestions(snap.pendingQuestionIDs)
        s.applyCompleted(snap.completedIDs, focusedID: ax.isFrontmost ? snap.selectedAgent : nil)
        s.applyPlansReady(snap.planReadyIDs)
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
        refreshLightFrame(now: now())   // the UI shows the new binding in the same turn, not on the next tick
        if let data = try? JSONEncoder().encode(s) {
            try? FileManager.default.createDirectory(at: Paths.support, withIntermediateDirectories: true)
            try? data.write(to: Paths.slots, options: .atomic)
        }
    }

    /// Builds the frame from the live state and publishes it when it changed. Returns true on change.
    /// The ring eases toward its target colour (`RingTransition`, ≤ 30 frames/s), and the published frame
    /// carries the eased colour, so the keyboard, the configuration window and the menu bar show the same.
    @discardableResult
    private func refreshLightFrame(now t: Int64) -> Bool {
        var flashRGB: UInt32?
        if let flash = ringFlash {
            if t < flash.until { flashRGB = flash.rgb } else { ringFlash = nil }
        }
        let target = LightFrameBuilder.frame(LightState(
            profile: interpreter.profile, slots: slots, statusColors: config.statusColors,
            effortRGB: effortRGB, modeRGB: modeRGB, bindingSlot: bindingSlot, ringFlashRGB: flashRGB))
        ringTransition.retarget(target.ring, now: t)
        let frame = target.withRing(ringTransition.light(at: t))
        guard frame != lightFrame else { return false }
        lightFrame = frame
        return true
    }

    /// Sends the current frame. A change of the ring alone (a transition step) goes out as a small
    /// `ambient`-only message; anything else, and the periodic refresh, as the whole frame.
    private func pushLights(now t: Int64) {
        refreshLightFrame(now: t)
        let ringOnly = !lightsDirty && t - lastLightsPush < 2000 && lastSentFrame.map { lightFrame.differsOnlyInRing(from: $0) } == true
        if ringOnly {
            keyboard.send(DeviceCodec.ringLights(lightFrame.ring))
        } else {
            keyboard.send(DeviceCodec.lights(frame: lightFrame))
            lastLightsPush = t
        }
        lightsDirty = false
        lastSentFrame = lightFrame
        sync.ringRGB = lightFrame.ringRGB
        sync.frameSentAtMs = t
    }

    // MARK: - Mensagens do teclado

    private func deviceMessage(_ json: String) {
        switch DeviceCodec.decode(json) {
        case .input(let input):
            lastInputAt = now()
            observer.noteActivity()
            for intent in interpreter.handle(input, now: now()) { perform(intent) }
        case .profile(let n):
            adoptProfile(n)
        case .reply(_, let result, let error):
            if let error { note("Teclado: \(error)") }
            if let p = result?["profile"]?.number { adoptProfile(Int(p)) }
            if let fw = result?["firmware"]?.string { firmware = fw }
            if let b = result?["battery"]?.number { battery = Int(b) }
        case .other:
            break
        }
    }

    private var cursorReady: Bool { !config.onlyWhenCursorFrontmost || ax.isFrontmost }

    private func perform(_ intent: Intent) {
        switch intent {
        case .longPressArmed(let i):
            beep(1400, 40)
            guard drivesCursor else { return }
            bindingSlot = i
            pushLights(now: now())
        case .bindSlot(let i):
            guard drivesCursor else { bindingSlot = nil; note("Vincular conversas só existe no Cursor"); return }
            bind(i)
        case .focusSlot(let i):
            withIDE { [weak self] in self?.focusAgent(i) }
        case .perform(let command):
            performCommand(command)
        case .effortStep(let delta):
            if drivesCursor, bridge.supportsCycleN {
                effortStep(delta)   // goes through the bridge: no need to bring Cursor to the front
            } else {
                withCursorDriver { [weak self] in self?.effortStep(delta) }
            }
        case .knobPress:
            guard canAct else { return }
            if picker.confirm(now: now(), force: true) { confirmPicker() } else { run(config.knobPress) }
        case .joystick(let dir):
            startJoystick(dir)
        case .joystickReleased:
            joystick.release()
        }
    }

    private func performCommand(_ command: ProfileCommand) {
        switch command {
        case .modeNext:
            withIDE { [weak self] in
                guard let self, self.canAct else { return }
                self.pacedKeys.push(.mode)
            }
        case .modelPicker, .panel:
            withIDE { [weak self] in
                guard let self, self.canAct, let action = self.config.action(for: command) else { return }
                self.run(action)
            }
        case .writeChat:
            withIDE { [weak self] in self?.focusChat() }
        case .closeOrEscape:
            withIDE { [weak self] in self?.closeOrEscape() }
        case .enterOrAddToChat:
            withIDE { [weak self] in self?.enterOrAddToChat() }
        case .effort, .focusSlot, .model, .scroll, .arrow, .none:
            break
        default:
            guard canAct, let action = config.action(for: command) else { return }
            run(action)
        }
    }

    // MARK: - Slots

    /// Long press: binds the focused conversation to the key, or unbinds it if it is already there.
    private func bind(_ i: Int) {
        readSnapshot { [weak self] snap in
            guard let self else { return }
            self.bindingSlot = nil
            self.adopt(snap)
            guard let conversation = self.resolveFocus(snap).conversation else {
                self.lightsDirty = true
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

    /// Cursor: the conversation bound to the key. Other IDEs: the key's shortcut (see `ides/`).
    private func focusAgent(_ i: Int) {
        guard drivesCursor else {
            run(.shortcut("ctrl+alt+shift+\(i + 1)"))
            return
        }
        focus(i)
    }

    private func focus(_ i: Int) {
        let slot = slots.slots[i]
        guard slot.status != .unbound else { beep(400, 80); return }
        ax.activate()
        var s = slots
        s.focused(i)
        update(s)
        openConversation(id: slot.conversationID, title: slot.title) { [weak self] ok, detail in
            guard let self else { return }
            if ok { self.note("Tecla \(i + 1): conversa aberta (\(detail))") }
            else {
                self.beep(400, 80)
                self.note("Não consegui abrir \"\(slot.title ?? ConversationTitle.placeholder)\". Tentei: \(detail.isEmpty ? "nada disponível" : detail)")
            }
        }
    }

    private struct NavigationStep {
        let name: String
        let run: (@escaping (Bool) -> Void) -> Void
    }

    /// Tries Accessibility (any window, including the agents window) and then the bridge extension
    /// (which only reaches the classic window). A step only counts when Cursor's own database
    /// shows the conversation selected afterwards. The completion gets (opened, detail).
    private func openConversation(id: String?, title: String?, completion: @escaping (Bool, String) -> Void) {
        var steps: [NavigationStep] = []
        if let id, bridge.extensionConnected {
            steps.append(NavigationStep(name: "extensão") { [weak self] done in
                guard let self else { done(false); return }
                self.bridge.executeFirst(commands: ["glass.openAgentById", "composer.openComposer"], args: [id]) { ok, _ in
                    if ok { done(true); return }
                    self.bridge.execute(command: "composer.openComposerFromNotification", args: [["composerId": id]]) { ok2, _ in done(ok2) }
                }
            })
        }
        if let title, accessibilityOK {
            steps.append(NavigationStep(name: "Acessibilidade") { [weak self] done in done(self?.ax.pressItem(titled: title) ?? false) })
        }
        runNavigation(steps[...], id: id, tried: [], completion: completion)
    }

    private func runNavigation(_ steps: ArraySlice<NavigationStep>, id: String?, tried: [String],
                               completion: @escaping (Bool, String) -> Void) {
        guard let step = steps.first else { completion(false, tried.joined(separator: ", ")); return }
        step.run { [weak self] acted in
            guard let self else { return }
            let attempted = tried + [step.name]
            let next = { self.runNavigation(steps.dropFirst(), id: id, tried: attempted, completion: completion) }
            guard acted else { next(); return }
            self.confirmSelected(id) { confirmed in
                if confirmed { completion(true, step.name) } else { next() }
            }
        }
    }

    /// Confirms an agent switch through the fast selected-agent read (every 30 ms, up to 600 ms), not full snapshots.
    private func confirmSelected(_ id: String?, done: @escaping (Bool) -> Void) {
        guard let id else { done(true); return }
        let deadline = now() + Self.agentConfirmMs
        func check() {
            let store = self.store
            agentQueue.async { [weak self] in
                let read = store.selectedAgent()
                DispatchQueue.main.async {
                    guard let self else { return }
                    if case .value(let current) = read, current == id {
                        self.followAgent(id, source: "confirm")
                        done(true)
                    } else if self.now() < deadline {
                        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(Self.agentConfirmPollMs), execute: check)
                    } else {
                        done(false)
                    }
                }
            }
        }
        check()
    }

    // MARK: - Hooks

    private func hook(_ obj: [String: Any]) {
        guard let event = HookEvent.parse(obj) else { return }
        lastHookNote = [event.event, event.toolName].compactMap { $0 }.joined(separator: " · ") + " (\(now() / 1000)s)"
        if let c = event.conversationID { lastHook = (c, now()) }
        var s = slots
        let focusedID = ax.isFrontmost ? selectedAgentID : nil
        if let i = s.apply(event, focusedID: focusedID) {
            if event.event == "stop", s.slots[i].status == .done { beep(1800, 50) }
        }
        if event.event == "stop" || event.event == "beforeSubmitPrompt" { lastSnapshotAt = 0 }  // refresh titles soon
        update(s)
    }

    // MARK: - Modelo (joystick up/down drives Cursor's own picker)

    private func pickerStep(_ dir: JoyDirection) {
        for action in picker.step(direction: dir, now: now()) { pickerKeys.push(action) }
    }

    private func confirmPicker() {
        pickerKeys.push(.confirm)
    }

    private func confirmPickerIfIdle(now t: Int64) {
        guard pickerKeys.isEmpty, t >= pickerSettleUntil, picker.confirm(now: t) else { return }
        confirmPicker()
    }

    private func sendPicker(_ action: PickerAction, now t: Int64) {
        guard cursorReady, canSendKeys else {
            picker.cancel()
            pickerKeys.clear()
            return
        }
        switch action {
        case .open:
            run(config.openModelPicker)
            pickerSettleUntil = t + Self.pickerOpenSettleMs
        case .arrow(let dir):
            KeySynth.press(dir.rawValue)
        case .confirm:
            KeySynth.press("return")
            lastPickerConfirmAt = t
            scheduleQuickSync()
        }
    }

    /// Re-reads Cursor's database soon after the app changed something, instead of waiting for the next poll.
    private func scheduleQuickSync() {
        for delay in [Self.afterChangeSyncMs, Self.afterChangeSyncMs + 600] {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(delay)) { [weak self] in
                guard let self, !self.mirror.isBarFresh(now: self.now()) else { return }   // the bar is the truth
                self.syncWithCursor(now: self.now(), force: true)
            }
        }
    }

    // MARK: - Esforço e modo

    /// Sends one paced synthesized keystroke (see `pacedKeys`).
    private func sendPaced(_ key: PacedKey, now t: Int64) {
        guard canAct, canSendKeys else { return }
        switch key {
        case .mode:
            if drivesCursor { stepMode() } else { run(config.cycleMode) }
        }
    }

    /// Knob: each detent moves the effort *target* one level (clockwise raises, counter-clockwise
    /// lowers, stopping at both ends). The ring and ⚡ show the target at once; `effortTick` sends
    /// the presses once the knob rests and verifies the result (see `EffortController`).
    private func effortStep(_ delta: Int) {
        guard effort.support != .unsupported else {
            note("Este modelo não tem esforço para trocar")
            beep(400, 60)
            return
        }
        let t = now()
        lastInputAt = t
        let direction = delta > 0 ? 1 : -1
        var needsReading = false
        for _ in 0..<abs(delta) {
            let result = effort.controller.detent(direction, now: t, from: effort.levelIndex)
            trace(.detent(delta: direction, outcome: Self.traceName(of: result)))
            if !effort.authority.isSessionActive { sync.ticks = 0 }
            sync.ticks += 1
            syncEvent(.tick, "\(direction > 0 ? "+1" : "-1") \(Self.traceName(of: result))")
            switch result {
            case .moved(let level):
                // The app owns the level from the first detent: the ring moves to it at once, IDE echoes are ignored.
                effort.authority.knobTick(target: level, now: t)
                knob.detent(level: level, now: t)
                firstActionPending = true
                syncEvent(.target, describeLevel(level))
            case .needsReading: needsReading = true
            case .atEdge: beep(500, 40)
            case .unsupported: break
            }
        }
        effort.controller.directAllowed = config.effortDirectSelect
        pendingAction = ("effort knob", t)
        observer.noteActivity()
        observer.requestRead("knob")   // look at Cursor's label right away
        if needsReading {
            observer.requestRead("needs-reading")
            if !mirror.isBarFresh(now: t) { syncWithCursor(now: t, force: true) }
        }
        effortChanged(flash: false)   // the ring starts moving to the target's colour now
        if device != nil { pushLights(now: t) } else { refreshLightFrame(now: t) }
    }

    /// The knob session's clock: commit when the knob rests, the confirmation timeout.
    private func effortSessionTick(now t: Int64) {
        if let level = knob.advance(now: t) {
            effort.authority.commit(now: t)
            syncEvent(.commit, describeLevel(level))
            if let rgb = effortRGB { trace(.ring(rgb: rgb, reason: "effort committed \(effort.summary ?? "?")")) }
            if let summary = effort.summary { note("Esforço: \(summary)") }
        }
        if let ending = effort.authority.tick(now: t) { sessionEnded(ending) }
    }

    /// The first action of a knob run went out: how long after the knob rested (target ≤ ~100 ms).
    private func restToAction(now t: Int64) -> String {
        guard firstActionPending else { return "" }
        firstActionPending = false
        let ms = max(0, t - (knob.lastDetentAt + EffortController.coalesceMs))
        sync.restToActionMs = ms
        trace(.note("first action \(ms) ms after the knob rested"))
        return " +\(ms) ms after rest"
    }

    /// The IDE never confirmed the target (or the controller gave up): log it, stop acting, follow the IDE again.
    private func sessionEnded(_ ending: EffortAuthority.Ending) {
        let (reason, level): (String, Int) = {
            switch ending {
            case .timedOut(let level): return ("no confirmation from the IDE in \(EffortAuthority.confirmTimeoutMs) ms", level)
            case .gaveUp(let level): return ("the controller stopped before the IDE showed the target", level)
            }
        }()
        trace(.verification("session ended: \(reason) (target \(describeLevel(level))); following the IDE again"))
        syncEvent(.timeout, "\(describeLevel(level)) \(reason)")
        effort.controller.abandon()
        cancelDirect()
        endSessionDeferrals()
        effortChanged(flash: false)
    }

    /// Drops the knob session: the app follows the IDE again.
    private func endKnobSession() {
        effort.authority.cancel()
        knob.cancel()
        firstActionPending = false
        deferredModelChange = false
        lightsDirty = true
    }

    /// A model change read during the session is applied now.
    private func endSessionDeferrals() {
        guard deferredModelChange else { return }
        deferredModelChange = false
        adoptMirroredModel()
    }

    private func describeLevel(_ level: Int?) -> String { effort.traceState.describe(level) }

    private func syncEvent(_ kind: SyncEventKind, _ detail: String) {
        sync.log.append(SyncEvent(atMs: now(), kind: kind, detail: detail))
    }

    private static func traceName(of detent: EffortController.Detent) -> String {
        switch detent {
        case .unsupported: return "unsupported"
        case .atEdge: return "at-edge"
        case .needsReading: return "needs-reading"
        case .moved(let level): return "moved-to=\(level)"
        }
    }

    /// Drives the step-and-observe loop: reads Cursor's label, then decides (direct selection, one
    /// press, finish) from what it sees. Nothing is ever counted as applied without an observed change.
    private func effortTick(now t: Int64) {
        if effort.controller.tick(now: t) == .unknownGaveUp {
            trace(.verification("gave up: level unknown and unreadable"))
            note("Não consegui ler o esforço do Cursor")
            beep(400, 60)
            effortChanged(flash: false)
        }
        guard !directBusy else { return }
        switch effort.controller.next(now: t) {
        case .none:
            break
        case .read:
            observer.requestRead("controller-read")
            if !mirror.isBarFresh(now: t), t - lastLiveSyncAt >= Self.effortReadEveryMs { syncWithCursor(now: t, force: true) }
        case .press:
            // The last press changed nothing on the cached button: make sure it is the visible composer's.
            if effort.controller.consecutiveNoChange > 0 { observer.verifyLocation("press-no-change") }
            sendPress(now: t)
        case .direct(let level):
            attemptDirect(level: level)
        case .finished(let level, let unverified):
            trace(.verification("finished on observed \(level)\(unverified ? " (direct selection, unverified: no readable label)" : "")"))
            if effort.authority.controllerFinished(level: level) {
                syncEvent(.confirm, "\(describeLevel(level))\(unverified ? " (unverified)" : "")")
                endSessionDeferrals()
            }
            effortChanged(flash: false)
        case .gaveUp(let level):
            trace(.verification("gave up after \(effort.controller.maxPresses) presses: observed \(level)"))
            note("Esforço: não consegui chegar ao nível pedido")
            beep(400, 60)
            if let ending = effort.authority.giveUp() { sessionEnded(ending) } else { effortChanged(flash: false) }
        case .blindStop(let level):
            trace(.blindStop("\(EffortController.blindStopPresses) presses in a row changed nothing: observed \(level)"))
            note("Esforço: o Cursor não respondeu aos toques")
            beep(400, 60)
            if let ending = effort.authority.giveUp() { sessionEnded(ending) } else { effortChanged(flash: false) }
        case .blind(let count):
            sendBlind(count: count, now: t)
        }
    }

    /// Only the database is available (no live bar reading): the forward distance is computed once and sent
    /// as one unverified burst. Never retried, never repeated one press at a time.
    private func sendBlind(count: Int, now t: Int64) {
        trace(.fallback("no live bar reading: ONE blind burst of \(count) presses, unverified, no retries"))
        sync.route = "blind"
        syncEvent(.action, "blind burst x\(count)" + restToAction(now: t))
        let target = effort.controller.target
        effort.controller.blindSent(now: t)
        if let target, effort.authority.controllerFinished(level: target) {
            syncEvent(.confirm, "\(describeLevel(target)) (blind, unverified)")
            endSessionDeferrals()
        }
        effortChanged(flash: false)
        guard drivesCursor, count > 0 else { return }
        if bridge.supportsCycleN {
            bridge.cycle(commands: Self.effortCommands, count: count, timeout: Self.pressTimeoutSeconds + 0.4 * Double(count)) { [weak self] reply in
                self?.trace(.ack(done: reply.done, planned: count, command: reply.command, error: reply.error, latencyMs: reply.latencyMs))
            }
            return
        }
        for i in 0..<count {
            DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(i * Self.blindPressGapMs)) { [weak self] in self?.keystrokePress() }
        }
    }

    // MARK: Live mirror (composer bar by events; database as the slow fallback)

    private func handle(_ observation: EffortController.Observation, before: Int?) {
        switch observation {
        case .unreadable, .unchanged:
            break
        case .adopted:
            effortChanged(flash: before != nil && effort.levelIndex != before && !effort.controller.isLooping)
        case .changed(let from, let to, let latency):
            trace(.changeSeen(from: from, to: to, latencyMs: latency))
            effortChanged(flash: false)
        }
    }

    /// A reading of the composer bar arrived (an AX notification or the safety poll): adopt it at once.
    private func barSample(_ sample: ComposerBarObserver.Sample) {
        let t = now()
        lastBarReading = sample.reading
        let change = mirror.apply(bar: sample.reading, catalog: modelCatalog.catalog, now: t)
        if !change.isEmpty {
            trace(.bar(trigger: sample.trigger, detail: Self.describe(sample.reading), readMs: sample.readMs), at: sample.at)
            if let action = pendingAction, change.contains(.mode) || change.contains(.effort) || change.contains(.model) {
                trace(.action(name: action.name, latencyMs: t - action.at))
                pendingAction = nil
            }
        }
        applyMirror(change, fromBar: true, now: t)
        effortTick(now: t)   // decide at once from what the screen shows, not on the next 20 ms tick
    }

    private static func describe(_ r: ComposerBarReading) -> String {
        "model=\(r.model) effort=\(r.effort) mode=\(r.modeID) window=\(r.windowKind.rawValue) expanded=\(r.expanded)"
            + (r.truncated ? " truncated" : "") + (r.maxSuffix ? " MAX" : "") + " text='\(r.text)'"
    }

    /// Takes what the mirror changed into the UI state, the effort controller and the bridge routing.
    private func applyMirror(_ change: LiveMirror.Change, fromBar: Bool, now t: Int64) {
        if change.contains(.windowKind) {
            bridge.frontKind = mirror.windowKind
            setParamsRefused = false   // the refusal is per window kind
            trace(.note("window kind: \(mirror.windowKind.rawValue) (from the model picker's CSS class)"))
        }
        if change.contains(.model) { adoptMirroredModel() }
        if change.contains(.mode) { adoptMirroredMode(fromBar: fromBar, now: t) }
        adoptMirroredEffort(change: change, source: fromBar ? .accessibility : .database, now: t)
    }

    private func adoptMirroredModel() {
        if effort.authority.isSessionActive {
            // One-way authority: the knob session is not re-targeted by what the IDE shows meanwhile.
            deferredModelChange = true
            syncEvent(.echoIgnored, "model \(mirror.modelID ?? "-") (applied after the session)")
            return
        }
        guard let id = mirror.modelID else {
            currentModelID = nil   // unknown model: no levels are guessed
            refreshEffortSupport()
            return
        }
        adopt(modelID: id)
    }

    private func adoptMirroredMode(fromBar: Bool, now t: Int64) {
        guard let id = mirror.modeID else {
            currentMode = nil
            lightsDirty = true
            return
        }
        var shownID = id
        if fromBar {
            modeGuard.reset(id)   // the bar is what the screen shows: no optimistic hold against it
        } else {
            modeGuard.observe(id, now: t)
            shownID = modeGuard.value ?? id
        }
        guard shownID != currentMode?.id else { return }
        let shown = CursorMode.named(shownID)
        let hadMode = currentMode != nil
        currentMode = shown
        lightsDirty = true
        guard hadMode, t - lastAgentChangeAt > 600 else { return }
        flashRing(rgb: config.ringColors.mode(shown.id), ms: 1500)
        note("Modo: \(shown.label)")
    }

    private func adoptMirroredEffort(change: LiveMirror.Change, source: ObservationSource, now t: Int64) {
        guard case .known = effort.support else { return }
        guard let level = mirror.effortLevel else {
            if change.contains(.effort), mirror.effort == nil, !effort.authority.isSessionActive {
                effort.forgetLevel()
                effortChanged(flash: false)
            }
            return
        }
        let before = effort.levelIndex
        let observation = effort.controller.observe(level, now: t, source: source)   // the controller always sees it
        let key = "\(source.rawValue):\(level)"
        let isNew = change.contains(.effort) || key != lastAXTraceKey
        if isNew {
            lastAXTraceKey = key
            trace(.observe(source: source.rawValue, raw: level, detail: Self.traceName(of: observation)))
            recordEffortRead(level, source: source, now: t)
        }
        switch effort.authority.reading(level, now: t) {
        case .ignoredEcho:
            if isNew { syncEvent(.echoIgnored, "\(source.rawValue) \(describeLevel(level))") }
            if case .changed(let from, let to, let latency) = observation { trace(.changeSeen(from: from, to: to, latencyMs: latency)) }
        case .confirmed:
            syncEvent(.confirm, "\(source.rawValue) \(describeLevel(level))")
            trace(.verification("the IDE confirmed the target \(describeLevel(level))"))
            endSessionDeferrals()
            effortChanged(flash: false)
        case .follow:
            handle(observation, before: before)
        }
    }

    private func recordEffortRead(_ level: Int, source: ObservationSource, now t: Int64) {
        syncEvent(.read, "\(source.rawValue) \(describeLevel(level))")
        switch source {
        case .accessibility: sync.ideEffort = describeLevel(level); sync.ideEffortAtMs = t
        case .database: sync.dbEffort = describeLevel(level); sync.dbEffortAtMs = t
        }
    }

    /// The live source line of the Diagnóstico menu; degrades the controller to "blind" when the bar went quiet.
    private func trackLiveSource(now t: Int64) {
        let text = EffortDiagnosticsStrings.source(mirror.source(now: t))
        if liveSourceText != text { liveSourceText = text }
        if !mirror.isBarFresh(now: t) {
            // The agent changed and no bar reading replaced the previous agent's values: drop them.
            let dropped = mirror.expireStale(now: t)
            if !dropped.isEmpty { applyMirror(dropped, fromBar: false, now: t) }
        }
        if !mirror.isBarFresh(now: t), mirror.lastBarAt >= 0, effort.controller.source == .accessibility {
            effort.controller.degradeToDatabase()
            trace(.note("composer bar not read for \(LiveMirror.barFreshMs) ms: the database is the (low confidence) source; presses are never driven by it"))
        }
    }

    // MARK: Selected agent (fast read)

    private var selectedAgentID: String? { mirror.agentID ?? snapshot.selectedAgent }

    /// Reads `cursor/glass.selectedAgent` (one prepared query) off the main thread, at ~10 Hz and at once
    /// on any AX focus/window notification. A change re-locates the bar and adopts its reading in the same pass.
    private func pollAgentNow(reason: String) {
        lastAgentPollAt = now()
        guard drivesCursor, !agentPollInFlight else { return }
        agentPollInFlight = true
        let store = self.store
        let background = backgroundTimings
        agentQueue.async { [weak self] in
            let read = background.measure("db-agent") { store.selectedAgent() }
            DispatchQueue.main.async {
                guard let self else { return }
                self.agentPollInFlight = false
                if case .value(let id) = read, let id { self.followAgent(id, source: reason) }
            }
        }
    }

    /// The selected agent changed. The UI is NOT cleared to blanks: the old values stay until the new bar
    /// reading arrives (usually within milliseconds); `LiveMirror.expireStale` drops them if it never does.
    private func followAgent(_ id: String?, source: String) {
        let t = now()
        let previous = mirror.agentID
        let change = mirror.agentChanged(id, now: t)
        guard change.contains(.agent) else { return }
        lastAgentChangeAt = t
        trace(.agentChange(from: previous, to: id))
        syncEvent(.agent, "\(previous ?? "-") -> \(id ?? "-")")
        effort.controller.abandon()   // a run toward the old agent's target must not continue
        endKnobSession()              // outside a knob session the app follows the IDE again
        cancelDirect()
        lastParameters = [:]
        lastSnapshotAt = 0            // titles and slots follow at once
        pendingAction = ("agent switch (\(source))", t)
        observer.requestRelocate("agent-change")
        effortChanged(flash: false)
        lightsDirty = true
    }

    /// Late answers of direct routes started before this call are dropped.
    private func cancelDirect() {
        directGeneration += 1
        directBusy = false
    }

    private func updateFrontmost(now t: Int64) {
        lastFrontCheckAt = t
        let front = ax.isFrontmost
        observer.setFrontmost(front)
        if !front { cursorFrontSince = nil }
    }

    /// Cursor has been frontmost long enough to accept presses on its picker rows (it swallows clicks
    /// until its window gained focus ~200 ms ago).
    private var cursorFrontLongEnough: Bool {
        guard ax.isFrontmost else { return false }
        guard let since = cursorFrontSince else { return true }
        return now() - since >= Self.pickerFrontMs
    }

    // MARK: Effort: acting

    /// ONE forward cycle. The loop waits for the observed level to change before it decides again,
    /// so a lost or doubled press can never leave the app offset.
    private func sendPress(now t: Int64) {
        guard drivesCursor else { abandonEffort("Esforço só existe no Cursor"); return }
        effort.controller.pressSent(now: t)
        let number = effort.controller.presses
        sync.route = "cycle"
        syncEvent(.action, "press #\(number)" + restToAction(now: t))
        observer.readBurst("press")   // see the label change at once, not on the next notification
        guard bridge.supportsCycleN else {
            trace(.press(number: number, route: "keystroke (extension without cycleN)"))
            keystrokePress()
            return
        }
        trace(.press(number: number, route: "bridge cycleN"))
        bridge.cycle(commands: Self.effortCommands, count: 1, timeout: Self.pressTimeoutSeconds) { [weak self] reply in
            guard let self else { return }
            self.trace(.ack(done: reply.done, planned: 1, command: reply.command, error: reply.error, latencyMs: reply.latencyMs))
            if reply.timedOut {
                self.trace(.fallback("no answer: waiting for the label to change (never replayed)"))
                return
            }
            if reply.done == 0, reply.error != nil {
                self.trace(.fallback("bridge delivered nothing (\(reply.error ?? "?")): keystroke"))
                self.keystrokePress()
            }
        }
    }

    private func keystrokePress() {
        guard canAct, canSendKeys else {
            abandonEffort("Cursor fora de foco: esforço não enviado")
            return
        }
        if drivesCursor, bridge.extensionReachable {
            bridge.executeFirst(commands: Self.effortCommands) { [weak self] ok, error in
                guard let self, !ok else { return }
                // A timeout may still run the command later: pressing the key too would cycle twice.
                guard error != "timeout" else {
                    self.trace(.fallback("executeFirst timed out: no extra keystroke (the command may still run)"))
                    return
                }
                self.trace(.fallback("executeFirst failed (\(error ?? "?")): keystroke"))
                self.run(self.config.cycleParameter)
            }
        } else {
            run(config.cycleParameter)
        }
    }

    // MARK: Effort: direct selection (primary), step-and-observe is the fallback

    private func attemptDirect(level: Int) {
        guard case .known(let parameter) = effort.support, parameter.values.indices.contains(level),
              let modelID = currentModelID else {
            trace(.direct(route: "none", detail: "model or parameter unknown: stepping"))
            syncEvent(.directFail, DirectFailReason.modelUnknown.rawValue)
            effort.controller.directFailed()
            return
        }
        let t = now()
        let pickerDisabled = pickerHealth.isDisabled(now: t)
        let frontLongEnough = cursorFrontLongEnough
        let routes = EffortRoutePlan.routes(
            directEnabled: config.effortDirectSelect, bridgeSupportsSetParams: bridge.supportsSetModelParams,
            setParamsRefused: setParamsRefused, hasSelectedChat: selectedAgentID != nil, axReachable: ax.isReachable,
            axPickerDisabled: pickerDisabled, cursorFrontLongEnough: frontLongEnough)
        trace(.direct(route: "plan", detail: "routes=\(routes.map(\.rawValue)) target=\(level)(\(parameter.values[level])) enabled=\(config.effortDirectSelect)"
                      + " window=\(mirror.windowKind.rawValue) pickerDisabled=\(pickerDisabled) frontLongEnough=\(frontLongEnough)"))
        if let excluded = EffortRoutePlan.pickerExclusion(directEnabled: config.effortDirectSelect, axReachable: ax.isReachable,
                                                          axPickerDisabled: pickerDisabled, cursorFrontLongEnough: frontLongEnough) {
            syncEvent(.directFail, "\(excluded.rawValue) (picker route left out)")
        }
        directBusy = true
        sync.route = "direct (" + routes.map(\.rawValue).joined(separator: " > ") + ")"
        syncEvent(.action, "direct \(describeLevel(level)) routes=\(routes.map(\.rawValue))" + restToAction(now: t))
        runDirect(routes, level: level, parameter: parameter, modelID: modelID, generation: directGeneration)
    }

    private func runDirect(_ routes: [EffortRoute], level: Int, parameter: EffortParameter, modelID: String, generation: Int) {
        guard generation == directGeneration else { return }   // the agent or model changed meanwhile
        guard let route = routes.first, route != .step else {
            sync.route = "cycle"
            directBusy = false
            trace(.direct(route: "step", detail: "no direct route worked: one press at a time"))
            syncEvent(.directFail, "\(DirectFailReason.noRoute.rawValue): cycling one press at a time (last resort)")
            effort.controller.directFailed()
            return
        }
        let rest = Array(routes.dropFirst())
        let started = now()
        switch route {
        case .setParams:
            let params = ModelParams.list(current: lastParameters, effortID: parameter.id, value: parameter.values[level])
            trace(.direct(route: "setParams", detail: "model=\(modelID) params=\(params)"))
            bridge.setModelParams(modelID: modelID, params: params) { [weak self] handled, ok, error in
                guard let self, generation == self.directGeneration else { return }
                let latency = self.now() - started
                if !handled {
                    self.setParamsRefused = true
                    self.trace(.direct(route: "setParams", detail: "refused (Agents window), \(latency) ms"))
                    self.syncEvent(.directFail, DirectFailReason.setParamsRefused.rawValue)
                    self.runDirect(rest, level: level, parameter: parameter, modelID: modelID, generation: generation)
                } else if ok {
                    self.directDelivered(route: "setParams", level: level, latency: latency)
                } else {
                    self.trace(.direct(route: "setParams", detail: "failed (\(error ?? "?")), \(latency) ms"))
                    self.syncEvent(.directFail, "\(DirectFailReason.setParamsFailed.rawValue) \(error ?? "?")")
                    self.runDirect(rest, level: level, parameter: parameter, modelID: modelID, generation: generation)
                }
            }
        case .axPicker:
            trace(.direct(route: "axPicker", detail: "driving the model picker menus (no mouse clicks)"))
            let route = pickerRoute
            pickerQueue.async { [weak self] in
                let outcome = route.select(parameter: parameter, index: level)
                DispatchQueue.main.async {
                    guard let self else { return }
                    for step in outcome.steps { self.trace(.direct(route: "axPicker", detail: step)) }
                    if !outcome.dump.isEmpty { self.recordPickerDump(outcome) }
                    guard generation == self.directGeneration else {
                        self.trace(.direct(route: "axPicker", detail: "answer dropped: the agent or model changed while it ran"))
                        return
                    }
                    if let reason = outcome.reason {
                        self.syncEvent(.directFail, "\(reason.rawValue) attempts=\(outcome.attempts) \(self.now() - started) ms")
                    }
                    // Delivered (the value row was pressed) counts as healthy even before the bar confirms it.
                    if outcome.ok {
                        self.pickerHealth.recordSuccess()
                    } else if self.pickerHealth.recordFailure(now: self.now()) {
                        self.trace(.direct(route: "axPicker", detail: "resting for \(PickerRouteHealth.cooldownMs) ms after \(PickerRouteHealth.maxConsecutiveFailures) failures in a row (last: \(outcome.failure ?? "?"))"))
                    }
                    if outcome.ok {
                        self.directDelivered(route: "axPicker", level: level, latency: self.now() - started)
                    } else {
                        self.runDirect(rest, level: level, parameter: parameter, modelID: modelID, generation: generation)
                    }
                }
            }
        case .step:
            break
        }
    }

    /// The picker's rows could not be used: keep the dump for the sync panel ("Copiar") and the log.
    private func recordPickerDump(_ outcome: PickerOutcome) {
        sync.pickerDump = outcome.dump
        syncEvent(.pickerDump, "\(outcome.reason?.rawValue ?? "?"): \(outcome.dump.count) nodes (seção PICKER-DUMP)")
        for line in outcome.dump { trace(.direct(route: "axPicker", detail: "PICKER-DUMP " + line)) }
    }

    /// A direct route reported success: now confirm it by watching the label (a mismatch falls to presses).
    private func directDelivered(route: String, level: Int, latency: Int64) {
        directBusy = false
        if effort.controller.observed == level {
            trace(.direct(route: route, detail: "delivered in \(latency) ms: the bar already shows the target"))
            effort.controller.directConfirmed()
        } else {
            trace(.direct(route: route, detail: "delivered in \(latency) ms: waiting for the bar to confirm"))
            effort.controller.directSent(now: now())
            observer.requestRead("direct-delivered")
        }
    }

    /// Presses that were not sent never move the tracker.
    private func abandonEffort(_ message: String) {
        effort.controller.abandon()
        endKnobSession()   // nothing was sent: the keyboard follows the IDE again
        effortChanged(flash: false)
        note(message)
        beep(400, 60)
    }

    private func flashRing(rgb: UInt32, ms: Int) {
        ringFlash = (rgb, now() + Int64(ms))
        pushLights(now: now())
        DispatchQueue.main.asyncAfter(deadline: .now() + .milliseconds(ms + 50)) { [weak self] in
            self?.lightsDirty = true
        }
    }

    /// The effort shown changed: the ring eases to the new level's colour on the next frame (it always
    /// shows the current effort, so there is no separate flash). `flash` = a change made in the IDE: noted.
    private func effortChanged(flash: Bool) {
        let summary = effort.summary
        if effortSummary != summary { effortSummary = summary }   // no re-render of every view when unchanged
        lightsDirty = true
        guard flash, let rgb = effortRGB else { return }
        trace(.ring(rgb: rgb, reason: "effort \(effort.summary ?? "?")"))
        if let summary = effort.summary { note("Esforço: \(summary)") }
    }

    /// The model in use changed (knob or database): its catalog entry says which parameter ⚡ cycles.
    /// Name of the model Cursor is using when it is not one of the knob's presets.
    var otherModelName: String? {
        guard let id = currentModelID,
              ModelIDMatcher.index(of: id, in: config.models.map { $0.id ?? "" }) == nil else { return nil }
        return modelCatalog.model(matching: id)?.displayName ?? id
    }

    private func setCurrentModel(_ id: String) {
        guard id != currentModelID else { return }
        if effort.controller.isLooping, directBusy { cancelDirect() }
        endKnobSession()   // a level kept for the previous model does not apply to this one
        currentModelID = id
        refreshEffortSupport()
    }

    private func refreshEffortSupport() {
        let support: EffortTracker.Support
        if currentModelID != nil, !modelCatalog.catalog.isEmpty {
            if let model = modelCatalog.model(matching: currentModelID) {
                support = model.effort.map { .known($0) } ?? .unsupported
            } else {
                support = .unknown
            }
        } else {
            support = .unknown
        }
        effort.setSupport(support)
        effortChanged(flash: false)
    }

    private func closeOrEscape() {
        guard canAct, canSendKeys else { return }
        if picker.isOpen {
            picker.cancel()
            pickerKeys.clear()
            run(.shortcut("escape"))
            return
        }
        guard drivesCursor else {
            run(.shortcut("cmd+w"))
            return
        }
        if accessibilityOK, ax.listIsOpen() {
            run(.shortcut("escape"))
        } else if accessibilityOK, ax.isFocusInEditor() {
            if bridge.extensionConnected {
                bridge.closeActiveEditor { [weak self] closed in
                    guard let self, !closed else { return }
                    self.run(.shortcut("escape"))
                }
            } else {
                run(.shortcut("cmd+w"))
            }
        } else {
            run(.shortcut("escape"))
        }
    }

    /// ✎: only focuses the chat input. Cmd+L toggles the panel in the classic window, so the bridge
    /// (when it is in that window) focuses the chat with a command that never closes it.
    private func focusChat() {
        guard canAct else { return }
        let fallback = { [weak self] in
            guard let self, let action = self.config.action(for: .writeChat) else { return }
            self.run(action)
        }
        guard drivesCursor, bridge.supportsClassicWindow else { fallback(); return }
        bridge.classicWindow("classicFocusChat") { [weak self] handled, ok in
            guard let self else { return }
            switch ClassicWindowBridge.outcome(handled: handled, ok: ok) {
            case .done: break
            case .failed:
                self.note("Não consegui focar o chat na janela clássica")
                self.beep(400, 80)
            case .useDefaultPath: fallback()
            }
        }
    }

    private func enterOrAddToChat() {
        guard canAct, canSendKeys else { return }
        if drivesCursor, accessibilityOK, ax.hasSelectedText() {
            run(config.focusChat)
        } else {
            run(.shortcut("cmd+return"))
        }
    }

    private func stepMode() {
        let previous = currentMode
        let next = CursorMode.next(after: currentMode?.id)
        modeGuard.setLocal(nil, now: now())
        if bridge.supportsClassicWindow {
            bridge.classicWindow("classicCycleMode") { [weak self] handled, ok in
                guard let self else { return }
                switch ClassicWindowBridge.outcome(handled: handled, ok: ok) {
                case .done: self.afterModeChange(previous: previous)
                case .failed:
                    self.note("Não consegui trocar o modo na janela clássica")
                    self.beep(400, 80)
                case .useDefaultPath: self.stepModeDefault(previous: previous, next: next)
                }
            }
        } else {
            stepModeDefault(previous: previous, next: next)
        }
    }

    private func stepModeDefault(previous: CursorMode?, next: CursorMode) {
        if bridge.extensionReachable, !next.commands.isEmpty {
            bridge.executeFirst(commands: next.commands) { [weak self] ok, _ in
                guard let self else { return }
                if !ok { self.run(self.config.cycleMode) }
                self.afterModeChange(previous: previous)
            }
        } else {
            run(config.cycleMode)
            afterModeChange(previous: previous)
        }
    }

    /// With the bar observable the screen reports the new mode within milliseconds: nothing to poll.
    /// Only without a live bar reading does the old database refresh chain still run.
    private func afterModeChange(previous: CursorMode?) {
        pendingAction = ("mode step", now())
        observer.noteActivity()
        observer.requestRead("mode-action")
        guard !mirror.isBarFresh(now: now()) else { return }
        scheduleModeRefresh(changedFrom: previous)
    }

    private func scheduleModeRefresh(changedFrom previous: CursorMode?) {
        modeRefreshToken += 1
        let token = modeRefreshToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.18) { [weak self] in
            guard let self, token == self.modeRefreshToken else { return }
            self.refreshMode(changedFrom: previous, attempts: 6, flash: true)
        }
    }

    /// Reads the focused conversation's mode from Cursor's database, retrying while it still equals `previous`.
    private func refreshMode(changedFrom previous: CursorMode?, attempts: Int, flash: Bool) {
        guard let id = selectedAgentID else { return }
        let store = self.store
        storeQueue.async { [weak self] in
            let mode = store.mode(ofConversation: id)
            DispatchQueue.main.async {
                guard let self else { return }
                if mode == previous, mode != nil, attempts > 1 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                        self.refreshMode(changedFrom: previous, attempts: attempts - 1, flash: flash)
                    }
                    return
                }
                guard let mode else { return }
                let change = self.mirror.apply(database: DatabaseMirrorReading(modeID: mode.id), now: self.now())
                self.applyMirror(change, fromBar: false, now: self.now())
            }
        }
    }

    /// Database reconciler (slow, low confidence): only used while the composer bar is not being read.
    private func syncWithCursor(now t: Int64, force: Bool = false) {
        lastLiveSyncAt = t
        guard drivesCursor, force || t - lastInputAt >= Self.liveSyncQuietMs, let id = selectedAgentID else { return }
        let store = self.store
        let catalog = modelCatalog.catalog
        storeQueue.async { [weak self] in
            let live = store.liveState(ofConversation: id)
            DispatchQueue.main.async {
                guard let self, self.mirror.agentID == nil || self.mirror.agentID == id else { return }
                let reading = DatabaseMirrorReading.make(modeID: live.mode?.id, modelID: live.modelID,
                                                         parameters: live.parameters, catalog: catalog)
                if !live.parameters.isEmpty { self.lastParameters = live.parameters }
                let change = self.mirror.apply(database: reading, now: self.now())
                self.applyMirror(change, fromBar: false, now: self.now())
            }
        }
    }

    private func adopt(modelID: String) {
        setCurrentModel(modelID)
        // Variant ids (-thinking, -max, -low…) still map to the base model in the knob list.
        guard let i = ModelIDMatcher.index(of: modelID, in: config.models.map { $0.id ?? "" }),
              i != modelIndex else { return }
        modelIndex = i
        guard now() - lastPickerConfirmAt < Self.pickerFlashWindowMs else { return }
        flashRing(rgb: config.models[i].rgb, ms: Self.effortRingMs)
    }

    private static func traceName(of observation: EffortController.Observation) -> String {
        switch observation {
        case .unreadable: return "unreadable"
        case .unchanged: return "unchanged"
        case .adopted(let level): return "adopted=\(level)"
        case .changed(let from, let to, let latency): return "changed \(from)->\(to) in \(latency) ms"
        }
    }

    // MARK: - Joystick

    /// What a direction does now: the profile's choice, plain arrows while touch is held, and arrows
    /// instead of panels/models while a list or menu needs them.
    private func resolveJoystick(_ dir: JoyDirection) -> ProfileCommand {
        if interpreter.touchHeld { return .arrow(dir) }
        let command = interpreter.profile.joystickCommand(dir)
        switch command {
        case .panel, .model:
            let listNeedsArrows = !picker.isOpen && accessibilityOK && ax.listIsOpen()
            return listNeedsArrows ? .arrow(dir) : command
        default:
            return command
        }
    }

    private func startJoystick(_ dir: JoyDirection) {
        let command = resolveJoystick(dir)
        let work: (@escaping () -> Void) -> Void
        switch command {
        case .model: work = withCursorDriver
        case .panel, .modeNext, .modelPicker: work = withIDE
        default: work = { $0() }
        }
        work { [weak self] in
            guard let self else { return }
            self.joystickCommand = command
            self.runJoystick(command)
            switch command {
            case .model, .scroll, .arrow: _ = self.joystick.press(dir, now: self.now())
            default: break
            }
        }
    }

    private func runJoystick(_ command: ProfileCommand) {
        switch command {
        case .model(let d):
            guard cursorReady else { return }
            pickerStep(d)
        case .scroll(let d):
            guard canAct, canSendKeys else { return }
            KeySynth.scroll(lines: Int32(config.scrollLinesPerTick) * (d == .up ? 1 : -1), at: ax.chatScrollPoint())
        case .arrow(let d):
            guard canAct, canSendKeys else { return }
            KeySynth.press(d.rawValue)
        default:
            performCommand(command)
        }
    }

    // MARK: - Ações

    func run(_ action: Action) {
        switch action {
        case .none: break
        case .shortcut(let s):
            guard canAct, canSendKeys else { return }
            KeySynth.press(s)
        case .type(let text):
            guard canAct, canSendKeys else { return }
            KeySynth.type(text)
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
        ExtensionInstaller.install(cli: ide.cliPath) { [weak self] ok, out in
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

    /// Every field of the sync panel, from the live state (the panel and the copied log use the same).
    private func makeSyncDiagnostics(now t: Int64) -> SyncDiagnostics {
        var d = sync
        let resolved = ide.resolved
        d.ideName = resolved.name
        d.ideBundleID = resolved.bundleID
        d.idePID = resolved.pid
        d.ideReason = resolved.reason.rawValue
        d.dbPath = ide.dbPath
        d.dbFound = ide.dbFound
        d.extensionConnected = extensionConnected
        d.extensionWindowID = bridge.routedWindowID
        let stats = observer.stats()
        d.axAttached = stats.attached && stats.located
        d.relocationsPerMin = stats.relocationsPerMin
        d.mainLagMs = loopLag.maxLagMs(now: t)
        d.mainSections = mainTimings.summary()
        d.offMainSections = backgroundTimings.summary()
        let outbox = keyboard.outboxStats
        d.outboxPending = outbox.pending
        d.outboxCoalesced = outbox.coalesced
        d.plannedPresses = effort.controller.plannedPresses
        d.pressTimeoutMs = effort.controller.pacing.timeoutMs
        d.axNotifications = stats.notifications
        d.lastNotificationAtMs = stats.lastNotificationAt
        d.pollHz = observer.pollHz
        if let bar = lastBarReading {
            d.barText = bar.text
            d.barModel = "\(bar.model)"
            d.barEffort = "\(bar.effort)"
            d.barMode = bar.modeID
            d.pickerOpen = bar.expanded == true
        }
        d.selectedAgentID = selectedAgentID
        d.sessionActive = effort.authority.isSessionActive
        d.targetLevel = (effort.authority.target ?? effort.controller.target).map { describeLevel($0) }
        d.knobTurning = knob.isTurning
        d.authority = effort.authority.owner.rawValue
        d.presses = effort.controller.presses
        d.ignoredEchoes = effort.authority.ignoredEchoes
        return d
    }

    /// Refreshes the sync panel at 10 Hz while it is shown.
    private func publishSyncPanel(now t: Int64) {
        guard syncPanel.visible, t - lastSyncPanelAt >= SyncPanelModel.refreshMs else { return }
        lastSyncPanelAt = t
        syncPanel.update(makeSyncDiagnostics(now: t), now: t)
    }

    /// Diagnóstico: copies the sync panel's fields and the last lines of the effort trace to the clipboard.
    func copyEffortLog() {
        let t = now()
        let log = effortLog
        let tail = logQueue.sync { log.tail(lines: 200) }   // after the lines still queued
        let text = makeSyncDiagnostics(now: t).logText(now: t, traceTail: tail)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        note(EffortDiagnosticsStrings.logCopied)
    }

    func openConfig() {
        if !FileManager.default.fileExists(atPath: Paths.config.path) { try? config.save(to: Paths.config) }
        NSWorkspace.shared.open(Paths.config)
    }
}
