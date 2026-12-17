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
///   a few for the chip). A tree walk happens only on a real invalidation (`RelocationPolicy`): the cached
///   button died, nothing is located (watchdog with backoff), the selected agent changed (the focused
///   window, then the bar's window), or the focused window is not the bar's and was not searched without
///   a bar in the last 15 s (that window only).
///   It used to re-walk every second whenever the bar lived in another window than the focused one.
/// - An AXObserver on the Cursor application element triggers an immediate read (coalesced) on every
///   relevant notification; a safety poll reads only the cached elements (about 30 Hz while Cursor is in
///   front or the keyboard was just used, about 4 Hz otherwise). The observer's run loop source lives on
///   its own thread, never on the main thread. `AXMenuOpened` elements are kept briefly for the picker route.
/// - Effort changes are published only when two consecutive reads agree, after a short settle around the
///   picker (`EffortReadGate`): a level chosen by hand syncs even while Cursor keeps the picker open.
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
    /// The cached button was not the visible one (off-screen, empty, outside its window) or another composer
    /// near the focused text was found: the reason, delivered on the main queue.
    var onStale: ((String) -> Void)?
    /// Background timings (AX reads, searches) for the sync panel. Set before `start()`.
    var timings: TimingBoard?

    /// A burst of notifications (a streaming answer posts them continuously) reads at most ~40 times a second;
    /// the first one after a quiet moment is read at once.
    static let coalesceMs = 25.0
    static let activePollSeconds = 1.0 / 30.0
    static let idlePollEvery = 8                  // idle poll = every 8th active tick (~4 Hz)
    static let activeWindowMs: Int64 = 3000
    static let watchdogMs: Int64 = 1000
    static let messagingTimeout: Float = 0.15
    static let maxLocateNodes = 5000
    static let maxLocateMs = 400.0
    /// A changed effort is re-read this soon to confirm it (`EffortReadGate`).
    static let confirmReadMs = 30
    /// How long an opened menu is remembered for the picker route.
    static let openedMenuTTLms: Int64 = 3000
    static let heartbeatMs: Int64 = 250
    /// The window containment of the cached button is checked this often (its own frame on every read).
    static let windowCheckMs: Int64 = 500
    static let screensRefreshMs: Int64 = 2000
    /// Walking up from the focused text: at most this many ancestors and nodes.
    static let nearFocusLevels = 10
    static let nearFocusMaxNodes = 400
    static let nearFocusThrottleMs: Int64 = 400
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
    private var sharedRelocations = RateCounter()
    /// Menus Cursor announced with AXMenuOpened (newest last), for the picker route.
    private var sharedOpenedMenus: [(element: AXUIElement, at: Int64)] = []

    /// What the sync panel shows about the observer (copied under `lock`).
    struct Stats: Equatable {
        var attached = false
        var pid: pid_t = 0
        var notifications = 0
        var lastNotificationAt: Int64?
        var located = false
        var relocationsPerMin = 0
    }

    /// A window handle compared with CFEqual (the policy is generic over Equatable).
    struct WindowRef: Equatable {
        let element: AXUIElement
        static func == (a: WindowRef, b: WindowRef) -> Bool { CFEqual(a.element, b.element) }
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
    /// A newly focused window to search (only that one); the cached bar stays if it is not there.
    private var pendingScopedSearch: AXUIElement?
    private var started = false
    private var locateBackoff = RelocateBackoff()
    private var modeDebouncer = ModeDebouncer()
    private var effortGate = EffortReadGate()
    private var relocation = RelocationPolicy<WindowRef>()
    /// The run loop (own thread) the AXObserver's source is attached to.
    private let observerRunLoop = ObserverRunLoop()
    private var lastEnsureAttemptAt: Int64 = -1_000_000
    private var staleThrottle = StaleRelocationThrottle()
    private var lastWindowCheckAt: Int64 = -1_000_000
    private var screens: [ScreenRect] = []
    private var screensAt: Int64 = -1_000_000
    private var lastNearFocusAt: Int64 = -1_000_000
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
        let now = Self.clockMs()
        lock.lock(); defer { lock.unlock() }
        var out = sharedStats
        out.relocationsPerMin = sharedRelocations.count(now: now)
        return out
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

    /// Search again because the selected agent changed (React may have replaced the bar): the focused window
    /// and the bar's own window; the read follows at once. Other windows are walked only when the bar is gone.
    func requestRelocate(_ reason: String) {
        queue.async { [weak self] in
            guard let self else { return }
            self.pendingRelocate = reason
            self.scheduleRead(reason)
        }
    }

    /// Reads the bar right away and again at short offsets (`PressReadBurst`), bypassing the coalescing:
    /// after a press the label change is seen as soon as Cursor shows it, without waiting for a notification.
    func readBurst(_ reason: String) {
        for offset in PressReadBurst.offsetsMs {
            queue.asyncAfter(deadline: .now() + .milliseconds(offset)) { [weak self] in
                _ = self?.performRead(trigger: reason, publish: true)
            }
        }
    }

    /// Checks that the cached button is still the visible composer's (a press changed nothing on it):
    /// first the composer around the focused text, then the cached element's frame.
    func verifyLocation(_ reason: String) {
        queue.async { [weak self] in
            guard let self, self.ensureApp() != nil else { return }
            if self.locateNearFocus(reason: reason) { _ = self.performRead(trigger: reason, publish: true); return }
            self.lastWindowCheckAt = -1_000_000   // the next read checks the window containment too
            _ = self.performRead(trigger: reason, publish: true)
        }
    }

    /// Synchronous read for the picker route's confirmation: the raw reading (not gated: the picker is open
    /// on purpose). Never call it from the observer's queue.
    func readNow(trigger: String) -> ComposerBarReading? {
        queue.sync { self.performRead(trigger: trigger, publish: true)?.raw }
    }

    /// The newest menu Cursor announced (AXMenuOpened) at or after `since` (clock ms) whose label matches.
    func openedMenu(since: Int64, matching: (String) -> Bool) -> AXUIElement? {
        let now = Self.clockMs()
        lock.lock()
        sharedOpenedMenus.removeAll { now - $0.at > Self.openedMenuTTLms }
        let candidates = sharedOpenedMenus.filter { $0.at >= since }.map(\.element)
        lock.unlock()
        for menu in candidates.reversed() {
            let b = AXKit.batch(menu, [kAXDescriptionAttribute, kAXTitleAttribute])
            if b.isDead { continue }
            if matching(b.string(0) ?? b.string(1) ?? "") { return menu }
        }
        return nil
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
        checkFocusedWindow(now: now)
    }

    /// Asks the policy whether the focused window needs a search (only when it is neither the bar's window
    /// nor recently searched without a bar).
    private func checkFocusedWindow(now: Int64) {
        guard let app = appElement else { return }
        let focused: AXUIElement? = AXKit.attr(app, kAXFocusedWindowAttribute)
        let decision = relocation.focused(focused.map(WindowRef.init), located: located?.window.map(WindowRef.init), now: now)
        if case .searchWindow(let window) = decision { pendingScopedSearch = window.element }
    }

    // MARK: - Reading (queue)

    private struct ReadResult {
        /// What was read (for the picker route's confirmation).
        let raw: ComposerBarReading
        let ms: Double
    }

    @discardableResult
    private func performRead(trigger: String, publish: Bool) -> ReadResult? {
        lastReadAt = Date()
        guard ensureApp() != nil else { return nil }
        if let reason = pendingRelocate {
            pendingRelocate = nil
            relocate(reason: reason)
        }
        if let window = pendingScopedSearch {
            pendingScopedSearch = nil
            locate(reason: "window-change", only: window, keepOnMiss: true)
        }
        if located == nil { return nil }   // the watchdog retries the search at its own pace
        let started = DispatchTime.now()
        defer { timings?.record("ax-read", ms: Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000) }
        var outcome = readLocated()
        if outcome == nil, located == nil {   // the cached button died: look once more right now
            locate(reason: "element-invalid")
            DispatchQueue.main.async { [weak self] in self?.onLost?("element-invalid") }
            if located != nil { outcome = readLocated() }
        }
        guard let raw = outcome else { return nil }
        let ms = Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000
        if publish { publishIfNeeded(gated(raw), trigger: trigger, readMs: ms) }
        return ReadResult(raw: raw, ms: ms)
    }

    /// The selected agent changed (or Cursor started). The focused window first when the bar lives in another
    /// one (the new agent's chat is most likely in front, even in a window searched without a bar a moment
    /// ago), then the bar's own window, then every window only when the bar is gone.
    private func relocate(reason: String) {
        if let app = appElement, let barWindow = located?.window,
           let focused: AXUIElement = AXKit.attr(app, kAXFocusedWindowAttribute), !CFEqual(focused, barWindow) {
            locate(reason: reason, only: focused, keepOnMiss: true)
            if let window = located?.window, CFEqual(window, focused) { return }
        }
        if let window = located?.window { locate(reason: reason, only: window, keepOnMiss: false) }
        if located == nil { locate(reason: reason) }
    }

    /// The reading with a transient effort replaced by the last stable one; a doubtful change is re-read soon.
    private func gated(_ raw: ComposerBarReading) -> ComposerBarReading {
        var reading = raw
        switch effortGate.filter(raw.effort, expanded: raw.expanded, now: Self.clockMs()) {
        case .pass(let effort):
            reading.effort = effort
        case .hold(let stable, let confirmSoon):
            if let stable { reading.effort = stable }
            if confirmSoon {
                queue.asyncAfter(deadline: .now() + .milliseconds(Self.confirmReadMs)) { [weak self] in
                    self?.scheduleRead("confirm-effort")
                }
            }
        }
        return reading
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

    private static let readNames = [kAXDescriptionAttribute, kAXTitleAttribute, kAXValueAttribute, AXKit.domClassList,
                                    kAXExpandedAttribute, kAXPositionAttribute, kAXSizeAttribute]

    /// Reads the cached elements. Nil when the button is gone (`located` is cleared) or busy. A button that is
    /// not the visible one is replaced first (see `isFresh`).
    private func readLocated() -> ComposerBarReading? {
        guard let loc = located else { return nil }
        let b = AXKit.batch(loc.button, Self.readNames)
        if b.isDead { located = nil; updateStats { $0.located = false }; return nil }
        if b.isBusy || b.values.isEmpty { return nil }
        let frame = b.values.count == Self.readNames.count ? AXKit.rect(position: b.values[5], size: b.values[6]) : nil
        if !isFresh(loc, frame: frame) { return readAfterRelocation() }
        return parse(b, loc)
    }

    /// Reads the cached button without the freshness check (it was just chosen).
    private func readLocatedUnchecked() -> ComposerBarReading? {
        guard let loc = located else { return nil }
        let b = AXKit.batch(loc.button, Self.readNames)
        if b.isDead { located = nil; updateStats { $0.located = false }; return nil }
        if b.isBusy || b.values.isEmpty { return nil }
        return parse(b, loc)
    }

    private func parse(_ b: AXKit.Batch, _ loc: Located) -> ComposerBarReading {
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

    // MARK: - Freshness (queue)

    /// Is the cached button the one on screen? Its own frame is checked on every read (free: it comes in the
    /// same batch), its window's frame every `windowCheckMs`. A stale button triggers a search (throttled)
    /// that prefers the visible composer; when nothing better exists the cached one stays.
    private func isFresh(_ loc: Located, frame: ScreenRect?) -> Bool {
        let now = Self.clockMs()
        if now - screensAt >= Self.screensRefreshMs {
            screens = AXKit.screenRects()
            screensAt = now
        }
        var window: ScreenRect?
        if now - lastWindowCheckAt >= Self.windowCheckMs, let element = loc.window {
            lastWindowCheckAt = now
            window = AXKit.frame(element)
        }
        guard case .stale(let reason) = BarFreshness.evaluate(frame: frame, window: window, screens: screens) else { return true }
        guard staleThrottle.allow(now: now) else { return true }   // read it anyway; a new search comes soon
        emit(.note("STALE bar: \(reason)"))
        DispatchQueue.main.async { [weak self] in self?.onStale?(reason) }
        let previous = loc.button
        if !locateNearFocus(reason: "stale-\(reason)") {
            locate(reason: "stale-\(reason)", keepOnMiss: true)
        }
        // Keep reading the cached button when nothing better exists; read the new one otherwise.
        guard let current = located else { return false }
        return AXKit.same(current.button, previous)
    }

    /// The read after a search replaced a stale button (nil when nothing is located).
    private func readAfterRelocation() -> ComposerBarReading? {
        guard located != nil else { return nil }
        lastWindowCheckAt = Self.clockMs()   // just chosen as the best candidate: no second check now
        return readLocatedUnchecked()
    }

    /// The composer around the focused text (the one being typed in): walks up from the focused element,
    /// searching each ancestor's other children for the trigger class. Bounded; true when it adopted a
    /// different button than the cached one.
    @discardableResult
    private func locateNearFocus(reason: String) -> Bool {
        guard let app = appElement, let focused: AXUIElement = AXKit.attr(app, kAXFocusedUIElementAttribute) else { return false }
        lastNearFocusAt = Self.clockMs()
        let started = DispatchTime.now()
        defer { timings?.record("ax-near-focus", ms: Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000) }
        var cameFrom = focused
        var ancestor = AXKit.parent(focused)
        var nodes = 0
        var levels = 0
        while let current = ancestor, levels < Self.nearFocusLevels, nodes < Self.nearFocusMaxNodes {
            levels += 1
            if AXKit.role(current) == kAXWindowRole || AXKit.role(current) == kAXApplicationRole { break }
            var hits: [AXUIElement] = []
            var frontier = AXKit.children(current).filter { !AXKit.same($0, cameFrom) }
            var head = 0
            while head < frontier.count, nodes < Self.nearFocusMaxNodes {
                let node = frontier[head]
                head += 1
                nodes += 1
                let b = AXKit.batch(node, [kAXRoleAttribute, AXKit.domClassList])
                if AXKit.isButtonLike(b.string(0) ?? ""), ComposerBarParser.hasTriggerClass(b.strings(1) ?? []) { hits.append(node) }
                frontier.append(contentsOf: AXKit.children(node))
            }
            if !hits.isEmpty { return adoptNearFocus(hits, reason: reason, nodes: nodes, started: started) }
            cameFrom = current
            ancestor = AXKit.parent(current)
        }
        return false
    }

    private func adoptNearFocus(_ hits: [AXUIElement], reason: String, nodes: Int, started: DispatchTime) -> Bool {
        let candidates = hits.map { BarFreshness.Candidate(frame: AXKit.frame($0), inFocusedWindow: true, nearFocus: true) }
        guard let best = BarFreshness.best(candidates, screens: screens) else { return false }
        let button = hits[best]
        if let current = located?.button, AXKit.same(current, button) { return false }
        let window: AXUIElement? = AXKit.attr(button, kAXWindowAttribute)
        let parent = AXKit.parent(button)
        located = Located(button: button, parent: parent, grandparent: parent.flatMap { AXKit.parent($0) },
                          window: window, matchedBy: "near-focus")
        if let window { relocation.found(in: WindowRef(element: window)) }
        effortGate.reset()
        modeDebouncer.reset()
        updateStats { $0.located = true }
        let ms = Int(Double(DispatchTime.now().uptimeNanoseconds - started.uptimeNanoseconds) / 1_000_000)
        emit(.relocate(reason: "\(reason) scope=near-focus", nodes: nodes, ms: ms, matched: "near-focus"))
        DispatchQueue.main.async { [weak self] in self?.onStale?("near-focus: \(reason)") }
        return true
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
            observerRunLoop.remove(AXObserverGetRunLoopSource(observer))
        }
        axObserver = nil
        appElement = nil
        located = nil
        lastPublished = nil
        modeDebouncer.reset()
        effortGate.reset()
        relocation.reset()
        lock.lock(); sharedOpenedMenus.removeAll(); lock.unlock()
        locateBackoff.recordHit()
        pendingScopedSearch = nil   // an element of the old process
        pid = 0
        updateStats { $0 = Stats() }
        emit(.note("composer bar observer reset: \(reason)"))
    }

    private static let callback: AXObserverCallback = { _, element, notification, refcon in
        guard let refcon else { return }
        let me = Unmanaged<ComposerBarObserver>.fromOpaque(refcon).takeUnretainedValue()
        me.notified(notification as String, element: element)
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
        observerRunLoop.add(AXObserverGetRunLoopSource(observer))
        axObserver = observer
        emit(.note("composer bar observer on pid \(pid): notifications=\(added.count) failed=\(failed)"))
    }

    /// Runs on the observer's own run loop thread: hop to the AX queue at once.
    private func notified(_ name: String, element: AXUIElement) {
        let at = Self.clockMs()
        lock.lock()
        sharedStats.notifications += 1
        sharedStats.lastNotificationAt = at
        if name == "AXMenuOpened" {
            sharedOpenedMenus.append((element, at))
            if sharedOpenedMenus.count > 16 { sharedOpenedMenus.removeFirst(sharedOpenedMenus.count - 16) }
        }
        lock.unlock()
        queue.async { [weak self] in
            guard let self else { return }
            if Self.windowNotifications.contains(name) {
                // Only a real change of the focused window can need a search (see `RelocationPolicy`).
                if name != "AXFocusedUIElementChanged" { self.checkFocusedWindow(now: Self.clockMs()) }
                else { self.focusMoved() }
                DispatchQueue.main.async { [weak self] in self?.onWindowEvent?(name) }
            }
            self.scheduleRead(name)
        }
    }

    /// The focused element changed: when it is a text field (the composer being typed in), make sure the
    /// cached button is that composer's (the Agents window keeps other agents' composers mounted). Throttled.
    private func focusMoved() {
        let now = Self.clockMs()
        guard now - lastNearFocusAt >= Self.nearFocusThrottleMs, let app = appElement,
              let focused: AXUIElement = AXKit.attr(app, kAXFocusedUIElementAttribute) else { return }
        let role = AXKit.role(focused)
        guard role == kAXTextAreaRole || role == kAXTextFieldRole else { return }
        locateNearFocus(reason: "focus")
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

    /// Finds the model button: class match first, text fallback second. Among several class matches the
    /// visible one in the focused window wins, then the lowest on screen (`BarFreshness.best`); a window
    /// whose best match is visible ends the walk.
    /// `only` limits the walk to one window; with `keepOnMiss` the cached bar stays when that window has none.
    private func locate(reason: String, only: AXUIElement? = nil, keepOnMiss: Bool = false) {
        let startedMs = Self.clockMs()
        lastLocateAt = startedMs
        lock.lock(); sharedRelocations.record(startedMs); lock.unlock()
        let started = Date()
        var nodes = 0
        var matched = "none"
        defer {
            let scope = only == nil ? "all" : "window"
            let ms = Int(Date().timeIntervalSince(started) * 1000)
            timings?.record("ax-locate", ms: Double(ms))
            emit(.relocate(reason: "\(reason) scope=\(scope)", nodes: nodes, ms: ms, matched: matched))
        }
        guard let app = appElement else { located = nil; return }
        if startedMs - screensAt >= Self.screensRefreshMs {
            screens = AXKit.screenRects()
            screensAt = startedMs
        }
        let models = catalog
        let focusedWindow: AXUIElement? = AXKit.attr(app, kAXFocusedWindowAttribute)
        var classHits: [(button: AXUIElement, window: AXUIElement)] = []
        var candidates: [BarFreshness.Candidate] = []
        var fallbackHit: (button: AXUIElement, window: AXUIElement)?
        let windows = only.map { [$0] } ?? orderedWindows(app)
        for window in windows {
            let windowFrame = AXKit.frame(window)
            let inFocused = focusedWindow.map { AXKit.same($0, window) } ?? false
            let firstInWindow = classHits.count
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
                        classHits.append((node, window))
                        candidates.append(BarFreshness.Candidate(frame: AXKit.frame(node), window: windowFrame, inFocusedWindow: inFocused))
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
            let windowCandidates = Array(candidates[firstInWindow...])
            let visibleHere = windowCandidates.contains {
                BarFreshness.evaluate(frame: $0.frame, window: $0.window, screens: screens) == .fresh
            }
            if visibleHere { break }
            if classHits.isEmpty, fallbackHit == nil, let hit = bestFallback { fallbackHit = (hit.element, window) }
            if windowCandidates.isEmpty, bestFallback == nil, head >= frontier.count {   // walked completely: no bar here
                relocation.noBar(in: WindowRef(element: window), now: Self.clockMs())
            }
            if nodes >= Self.maxLocateNodes { break }
        }
        let classChoice = BarFreshness.best(candidates, screens: screens).map { classHits[$0] }
        guard let chosen = classChoice ?? fallbackHit else {
            if let only { relocation.noBar(in: WindowRef(element: only), now: Self.clockMs()) }
            if keepOnMiss, located != nil { return }
            located = nil
            updateStats { $0.located = false }
            locateBackoff.recordMiss()
            return
        }
        relocation.found(in: WindowRef(element: chosen.window))
        locateBackoff.recordHit()
        matched = classChoice != nil ? "class" : "fallback"
        if let current = located?.button, AXKit.same(current, chosen.button) { return }   // same button: keep its state
        effortGate.reset()
        modeDebouncer.reset()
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
