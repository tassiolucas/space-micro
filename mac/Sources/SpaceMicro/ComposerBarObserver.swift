import AppKit
import ApplicationServices
import SMCore

/// The single live source for the model, effort and mode Cursor shows, covering the classic window and
/// the Agents window: the composer bar's model button (and the mode chip right before it), read through
/// Accessibility.
///
/// - The button is found structurally (its CSS class `...model-picker__trigger`), never by the model name
///   the app believes is current; a text-based fallback is used only when the class is missing.
/// - Located elements are cached; the hot path only reads those (one batched AX call for the button,
///   a few for the chip). A full tree walk happens only on a miss: the cached element died, the window
///   or the selected agent changed, or the 1 s watchdog finds nothing located.
/// - An AXObserver on the Cursor application element triggers an immediate read (coalesced to one per
///   ~8 ms) on every relevant notification; a safety poll reads only the cached elements (about 30 Hz
///   while Cursor is in front or the keyboard was just used, about 4 Hz otherwise).
///
/// All Accessibility work runs on one serial queue; results are delivered on the main queue.
/// Unverified on a Mac: role/class/label shapes come from reading Cursor's bundle, so every decision is traced.
final class ComposerBarObserver {
    struct Sample {
        let reading: ComposerBarReading
        let trigger: String
        let readMs: Double
        let at: Date
    }

    // Delivered on the main queue.
    var onSample: ((Sample) -> Void)?
    /// A focus/window notification arrived (the selected agent may have changed).
    var onWindowEvent: ((String) -> Void)?
    var onTrace: ((EffortTraceEvent, Date) -> Void)?
    /// The cached button died or nothing could be located.
    var onLost: ((String) -> Void)?

    /// A burst of notifications (a streaming answer posts them continuously) reads at most ~40 times a second;
    /// the first one after a quiet moment is read at once.
    static let coalesceMs = 25.0
    static let activePollSeconds = 1.0 / 30.0
    static let idlePollEvery = 8                  // idle poll = every 8th active tick (~4 Hz)
    static let activeWindowMs: Int64 = 3000
    static let watchdogMs: Int64 = 1000
    static let messagingTimeout: Float = 0.15
    static let maxLocateNodes = 5000
    static let maxLocateMs = 700.0
    static let heartbeatMs: Int64 = 250
    static let notifications = [
        "AXTitleChanged", "AXValueChanged", "AXExpandedChanged", "AXMenuOpened", "AXMenuClosed",
        "AXFocusedUIElementChanged", "AXSelectedChildrenChanged", "AXFocusedWindowChanged", "AXMainWindowChanged",
    ]
    private static let windowNotifications: Set<String> = [
        "AXFocusedUIElementChanged", "AXFocusedWindowChanged", "AXMainWindowChanged",
    ]

    private let queue = DispatchQueue(label: "space-micro.composer-bar", qos: .userInteractive)

    // Thread-shared state (any thread), guarded by `lock`.
    private let lock = NSLock()
    private var sharedCatalog: [CursorModel] = []
    /// The IDE process (from `IDELocator`, the single source); 0 = not running.
    private var sharedTargetPID: pid_t = 0
    private var sharedFrontmost = false
    private var sharedActivityAt: Int64 = -1_000_000
    private var sharedStats = Stats()

    /// What the sync panel shows about the observer (copied under `lock`).
    struct Stats: Equatable {
        var attached = false
        var pid: pid_t = 0
        var notifications = 0
        var lastNotificationAt: Int64?
        var located = false
    }

    // Queue-confined state.
    private struct Located {
        let button: AXUIElement
        let parent: AXUIElement?
        let grandparent: AXUIElement?
        let window: AXUIElement?
        let matchedBy: String
    }
    private var pid: pid_t = 0
    private var appElement: AXUIElement?
    private var axObserver: AXObserver?
    private var located: Located?
    private var timer: DispatchSourceTimer?
    private var tickCount = 0
    private var pendingTrigger: String?
    private var lastReadAt = Date.distantPast
    private var lastPublished: ComposerBarReading?
    private var lastPublishedAt: Int64 = -1_000_000
    private var lastWatchdogAt: Int64 = 0
    private var lastLocateAt: Int64 = -1_000_000
    private var pendingRelocate: String?
    private var started = false
    private var locateBackoff = RelocateBackoff()
    private var modeDebouncer = ModeDebouncer()
    private var lastEnsureAttemptAt: Int64 = -1_000_000
    static let notRunningRetryMs: Int64 = 500
    static let locateCapMs: Int64 = 8000

    init() {}

    // MARK: - Control (any thread)

    func start() {
        queue.async { [weak self] in
            guard let self, !self.started else { return }
            self.started = true
            let t = DispatchSource.makeTimerSource(queue: self.queue)
            t.schedule(deadline: .now() + Self.activePollSeconds, repeating: Self.activePollSeconds, leeway: .milliseconds(2))
            t.setEventHandler { [weak self] in self?.pollTick() }
            t.resume()
            self.timer = t
        }
    }

    /// The IDE process to observe (Cursor or a renamed Cursor build); nil = not running. A new pid
    /// re-attaches the AXObserver on the next read.
    func setTarget(pid: pid_t?) {
        lock.lock(); sharedTargetPID = pid ?? 0; lock.unlock()
    }

    func stats() -> Stats {
        lock.lock(); defer { lock.unlock() }
        return sharedStats
    }

    /// Reads per second of the safety poll right now (the AX notifications come on top).
    var pollHz: Double { isActive() ? 1 / Self.activePollSeconds : 1 / (Self.activePollSeconds * Double(Self.idlePollEvery)) }

    private func updateStats(_ change: (inout Stats) -> Void) {
        lock.lock(); change(&sharedStats); lock.unlock()
    }

    func setCatalog(_ catalog: [CursorModel]) {
        lock.lock(); sharedCatalog = catalog; lock.unlock()
    }

    func setFrontmost(_ value: Bool) {
        lock.lock(); sharedFrontmost = value; lock.unlock()
    }

    /// Keyboard or knob activity: keep polling fast for a while.
    func noteActivity() {
        let now = Self.clockMs()
        lock.lock(); sharedActivityAt = now; lock.unlock()
    }

    /// Read the bar now (coalesced).
    func requestRead(_ reason: String) {
        queue.async { [weak self] in self?.scheduleRead(reason) }
    }

    /// Search for the bar again (selected agent changed, ...); the read follows at once.
    func requestRelocate(_ reason: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pendingRelocate = reason
            self.scheduleRead(reason)
        }
    }

    /// Synchronous read for the picker route's confirmation. Never call it from the observer's queue.
    func readNow(trigger: String) -> ComposerBarReading? {
        queue.sync { self.performRead(trigger: trigger, publish: true)?.reading }
    }

    /// The located model button (relocating when needed), for the picker route.
    func button() -> AXUIElement? {
        queue.sync {
            if self.located == nil { self.locate(reason: "picker-route") }
            return self.located?.button
        }
    }

    /// The window the bar lives in, the application element and the focused element, for the picker route.
    func pickerContext() -> (app: AXUIElement?, window: AXUIElement?, focused: AXUIElement?) {
        queue.sync {
            let focused: AXUIElement? = self.appElement.flatMap { AXKit.attr($0, kAXFocusedUIElementAttribute) }
            return (self.appElement, self.located?.window, focused)
        }
    }

    static func clockMs() -> Int64 { Int64(ProcessInfo.processInfo.systemUptime * 1000) }

    private var catalog: [CursorModel] {
        lock.lock(); defer { lock.unlock() }
        return sharedCatalog
    }

    private func isActive() -> Bool {
        lock.lock()
        let front = sharedFrontmost
        let activity = sharedActivityAt
        lock.unlock()
        return front || Self.clockMs() - activity <= Self.activeWindowMs
    }

    // MARK: - Polling and scheduling (queue)

    private func pollTick() {
        tickCount += 1
        if !isActive(), tickCount % Self.idlePollEvery != 0 { return }
        let now = Self.clockMs()
        if now - lastWatchdogAt >= Self.watchdogMs {
            lastWatchdogAt = now
            watchdog(now: now)
        }
        _ = performRead(trigger: "poll", publish: true)
    }

    private func scheduleRead(_ reason: String) {
        let sinceMs = Date().timeIntervalSince(lastReadAt) * 1000
        if pendingTrigger != nil { return }   // a read is already scheduled: it picks up everything
        pendingTrigger = reason
        let delay = max(0, Self.coalesceMs - sinceMs)
        queue.asyncAfter(deadline: .now() + .milliseconds(Int(delay))) { [weak self] in
            guard let self else { return }
            let trigger = self.pendingTrigger ?? "poll"
            self.pendingTrigger = nil
            _ = self.performRead(trigger: trigger, publish: true)
        }
    }

    private func watchdog(now: Int64) {
        guard ensureApp() != nil else { return }
        guard located != nil else {
            // Nothing located: look again, at most once per second while active, every 3 s otherwise.
            let base: Int64 = isActive() ? 1000 : 3000
            if now - lastLocateAt >= locateBackoff.intervalMs(base: base, capMs: Self.locateCapMs) { locate(reason: "watchdog-not-located") }
            return
        }
        if let window = located?.window, let app = appElement {
            let focused: AXUIElement? = AXKit.attr(app, kAXFocusedWindowAttribute)
            if let focused, !AXKit.same(focused, window) { pendingRelocate = "window-change" }
        }
    }

    // MARK: - Reading (queue)

    private struct ReadResult {
        let reading: ComposerBarReading
        let ms: Double
    }

    @discardableResult
    private func performRead(trigger: String, publish: Bool) -> ReadResult? {
        lastReadAt = Date()
        guard ensureApp() != nil else { return nil }
        if let reason = pendingRelocate {
            pendingRelocate = nil
            locate(reason: reason)
        }
        if located == nil { return nil }   // the watchdog retries the search at its own pace
        let started = DispatchTime.now()
        var outcome = readLocated()
        if outcome == nil, located == nil {   // the cached button died: look once more right now
            locate(reason: "element-invalid")
            DispatchQueue.main.async { [weak self] in self?.onLost?("element-invalid") }
            if located != nil { outcome = readLocated() }
        }
        guard let reading = outcome else { return nil }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
        if publish { publishIfNeeded(reading, trigger: trigger, readMs: ms) }
        return ReadResult(reading: reading, ms: ms)
    }

    private func publishIfNeeded(_ reading: ComposerBarReading, trigger: String, readMs: Double) {
        let now = Self.clockMs()
        let changed = reading != lastPublished
        guard changed || now - lastPublishedAt >= Self.heartbeatMs else { return }
        lastPublished = reading
        lastPublishedAt = now
        let sample = Sample(reading: reading, trigger: trigger, readMs: readMs, at: Date())
        DispatchQueue.main.async { [weak self] in self?.onSample?(sample) }
    }

    /// Reads the cached elements. Nil when the button is gone (`located` is cleared) or busy.
    private func readLocated() -> ComposerBarReading? {
        guard let loc = located else { return nil }
        let names = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, AXKit.domClassList, kAXExpandedAttribute]
        let b = AXKit.batch(loc.button, names)
        if b.isDead { located = nil; updateStats { $0.located = false }; return nil }
        if b.isBusy || b.values.isEmpty { return nil }
        var raw = ComposerBarRaw(classList: b.strings(3) ?? [], description: b.string(0) ?? "", title: b.string(1) ?? "",
                                 value: b.string(2) ?? "", expanded: b.bool(4))
        if raw.description.isEmpty, raw.title.isEmpty, raw.value.isEmpty {
            raw.staticTexts = AXKit.staticTexts(loc.button, depth: 3)
        }
        raw.siblingTexts = siblingTexts(loc)
        var reading = ComposerBarParser.parse(raw, catalog: catalog)
        reading.modeID = modeDebouncer.filter(reading.modeID)
        return reading
    }

    /// Texts of the elements right before the model button, nearest first (the mode chip is one of them).
    /// The chip is created and destroyed by React with no notification, so the sibling list is re-read each time.
    private func siblingTexts(_ loc: Located) -> [String] {
        func previous(of element: AXUIElement, in container: AXUIElement?) -> [String] {
            guard let container else { return [] }
            let all = AXKit.children(container)
            guard let index = all.firstIndex(where: { AXKit.same($0, element) }), index > 0 else { return [] }
            return all[max(0, index - 3)..<index].reversed().map { AXKit.text($0, staticDepth: 2) }.filter { !$0.isEmpty }
        }
        let level1 = previous(of: loc.button, in: loc.parent)
        if !level1.isEmpty { return level1 }
        guard let parent = loc.parent else { return [] }
        return previous(of: parent, in: loc.grandparent)
    }

    // MARK: - Application and notifications (queue)

    private var targetPID: pid_t {
        lock.lock(); defer { lock.unlock() }
        return sharedTargetPID
    }

    private func findCursor() -> NSRunningApplication? {
        let target = targetPID
        return target == 0 ? nil : NSRunningApplication(processIdentifier: target)
    }

    /// The Cursor application element; (re)creates the AXObserver when Cursor (re)launches or its pid changes.
    @discardableResult
    private func ensureApp() -> AXUIElement? {
        if let element = appElement, pid != 0, pid == targetPID, kill(pid, 0) == 0 { return element }
        // Cursor is not running: look for it twice a second, not on every 30 Hz tick.
        let attemptAt = Self.clockMs()
        if appElement == nil, attemptAt - lastEnsureAttemptAt < Self.notRunningRetryMs { return nil }
        lastEnsureAttemptAt = attemptAt
        guard AXIsProcessTrusted(), let app = findCursor() else {
            if appElement != nil { tearDown(reason: "cursor not running") }
            return nil
        }
        if appElement != nil { tearDown(reason: "pid change") }
        pid = app.processIdentifier
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, Self.messagingTimeout)
        AXUIElementSetAttributeValue(element, "AXManualAccessibility" as CFString, kCFBooleanTrue)
        AXUIElementSetAttributeValue(element, "AXEnhancedUserInterface" as CFString, kCFBooleanTrue)
        appElement = element
        installObserver(for: element)
        pendingRelocate = "cursor-started"
        let attachedPID = pid
        let attached = axObserver != nil
        updateStats { $0 = Stats(attached: attached, pid: attachedPID) }
        return element
    }

    private func tearDown(reason: String) {
        if let observer = axObserver {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        axObserver = nil
        appElement = nil
        located = nil
        lastPublished = nil
        modeDebouncer.reset()
        locateBackoff.recordHit()
        pid = 0
        updateStats { $0 = Stats() }
        emit(.note("composer bar observer reset: \(reason)"))
    }

    private static let callback: AXObserverCallback = { _, _, notification, refcon in
        guard let refcon else { return }
        let me = Unmanaged<ComposerBarObserver>.fromOpaque(refcon).takeUnretainedValue()
        me.notified(notification as String)
    }

    private func installObserver(for element: AXUIElement) {
        var created: AXObserver?
        guard AXObserverCreate(pid, Self.callback, &created) == .success, let observer = created else {
            emit(.note("AXObserverCreate failed for pid \(pid): the safety poll covers it"))
            return
        }
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        var added: [String] = []
        var failed: [String] = []
        for name in Self.notifications {
            if AXObserverAddNotification(observer, element, name as CFString, refcon) == .success { added.append(name) }
            else { failed.append(name) }
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        axObserver = observer
        emit(.note("composer bar observer on pid \(pid): notifications=\(added.count) failed=\(failed)"))
    }

    /// Runs on the main run loop (where the observer's source lives): hop to the AX queue at once.
    private func notified(_ name: String) {
        let at = Self.clockMs()
        updateStats { $0.notifications += 1; $0.lastNotificationAt = at }
        queue.async { [weak self] in
            guard let self else { return }
            if Self.windowNotifications.contains(name) {
                if name != "AXFocusedUIElementChanged" { self.pendingRelocate = "window-change" }
                DispatchQueue.main.async { [weak self] in self?.onWindowEvent?(name) }
            }
            self.scheduleRead(name)
        }
    }

    // MARK: - Locating (queue)

    private func orderedWindows(_ app: AXUIElement) -> [AXUIElement] {
        var out: [AXUIElement] = []
        func add(_ element: AXUIElement?) {
            guard let element, !out.contains(where: { AXKit.same($0, element) }) else { return }
            out.append(element)
        }
        add(AXKit.attr(app, kAXFocusedWindowAttribute))
        add(AXKit.attr(app, kAXMainWindowAttribute))
        let all: [AXUIElement] = AXKit.attr(app, kAXWindowsAttribute) ?? []
        all.forEach { add($0) }
        return out
    }

    /// Finds the model button: class match first (lowest on screen when several), text fallback second.
    private func locate(reason: String) {
        lastLocateAt = Self.clockMs()
        let started = Date()
        var nodes = 0
        var matched = "none"
        defer {
            emit(.relocate(reason: reason, nodes: nodes, ms: Int(Date().timeIntervalSince(started) * 1000), matched: matched))
        }
        guard let app = appElement else { located = nil; return }
        let models = catalog
        var classHit: (button: AXUIElement, window: AXUIElement)?
        var fallbackHit: (button: AXUIElement, window: AXUIElement)?
        for window in orderedWindows(app) {
            var bestClass: (element: AXUIElement, y: CGFloat)?
            var bestFallback: (element: AXUIElement, y: CGFloat)?
            var frontier = [window]
            var head = 0
            while head < frontier.count, nodes < Self.maxLocateNodes,
                  Date().timeIntervalSince(started) * 1000 < Self.maxLocateMs {
                let node = frontier[head]
                head += 1
                nodes += 1
                let b = AXKit.batch(node, [kAXRoleAttribute, AXKit.domClassList])
                let role = b.string(0) ?? ""
                if AXKit.isButtonLike(role) {
                    if ComposerBarParser.hasTriggerClass(b.strings(1) ?? []) {
                        let y = AXKit.topY(node)
                        if bestClass == nil || y > bestClass!.y { bestClass = (node, y) }
                    } else if fallbackHit == nil {
                        let text = AXKit.text(node, staticDepth: 2)
                        if !text.isEmpty, ComposerBarParser.looksLikeModelTrigger(text, catalog: models) {
                            let y = AXKit.topY(node)
                            if bestFallback == nil || y > bestFallback!.y { bestFallback = (node, y) }
                        }
                    }
                }
                frontier.append(contentsOf: AXKit.children(node))
            }
            if let hit = bestClass { classHit = (hit.element, window); break }
            if fallbackHit == nil, let hit = bestFallback { fallbackHit = (hit.element, window) }
            if nodes >= Self.maxLocateNodes { break }
        }
        guard let chosen = classHit ?? fallbackHit else {
            located = nil
            updateStats { $0.located = false }
            locateBackoff.recordMiss()
            return
        }
        locateBackoff.recordHit()
        modeDebouncer.reset()
        matched = classHit != nil ? "class" : "fallback"
        let parent = AXKit.parent(chosen.button)
        located = Located(button: chosen.button, parent: parent, grandparent: parent.flatMap { AXKit.parent($0) },
                          window: chosen.window, matchedBy: matched)
        updateStats { $0.located = true }
    }

    private func emit(_ event: EffortTraceEvent) {
        let date = Date()
        DispatchQueue.main.async { [weak self] in self?.onTrace?(event, date) }
    }
}
