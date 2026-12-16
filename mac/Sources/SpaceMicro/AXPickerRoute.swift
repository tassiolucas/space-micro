import ApplicationServices
import Foundation
import SMCore

/// Route B: choose an effort level in the Agents window's model picker through Accessibility, without
/// mouse clicks. Stages (each bounded by the whole-route budget):
///   1. press the trigger if it is not expanded;
///   2. wait for the root menu (AXMenu whose description ends with " parameters"): announced by Cursor's
///      AXMenuOpened (the observer keeps those), with a bounded tree search every few polls as a fallback;
///   3. if no "<Parameter> options" menu exists yet, press the parameter's row ONCE (never again: the row toggles);
///   4. wait for the options menu (same way) and press the row whose label equals the target level;
///   5. confirm through the composer bar reading;
///   6. ALWAYS close: press the trigger while it is expanded (Escape twice only if Cursor is frontmost), restore focus.
/// A menu that did not open is retried once (close, open again) before the route reports a failure, so a
/// slow first open no longer sends the knob to the visible forward cycle.
/// Run it on its own serial queue (it waits); the observer keeps reading on its own queue meanwhile.
/// Unverified on a Mac: the menu roles and descriptions come from Cursor's bundle, so every stage is described.
final class AXPickerRoute {
    static let budgetMs = 1400
    static let stepWaitMs = 450
    static let pollMs = 10
    /// The tree-search fallback runs only every Nth poll (the AXMenuOpened check is nearly free).
    static let searchEveryPolls = 5
    static let maxAttempts = 2

    private let observer: ComposerBarObserver
    private let cursorIsFrontmost: () -> Bool

    init(observer: ComposerBarObserver, cursorIsFrontmost: @escaping () -> Bool) {
        self.observer = observer
        self.cursorIsFrontmost = cursorIsFrontmost
    }

    private typealias Context = (app: AXUIElement?, window: AXUIElement?, focused: AXUIElement?)

    func select(parameter: EffortParameter, index: Int) -> PickerOutcome {
        var out = PickerOutcome()
        let start = Date()
        func elapsed() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        func note(_ text: String) { out.steps.append("\(text) at \(elapsed()) ms") }

        // Locate first: the context holds the window the bar was found in (nil before the first locate).
        guard let button = observer.button() else {
            out.reason = .notLocated
            out.failure = "model button not located"
            note("FAILED: \(out.failure ?? "")")
            return out
        }
        let context = observer.pickerContext()
        for attempt in 1...Self.maxAttempts {
            out.attempts = attempt
            out.reason = nil
            out.failure = nil
            attemptOnce(button: button, context: context, parameter: parameter, index: index, start: start, out: &out)
            if out.ok || !Self.isRetryable(out.reason) || attempt == Self.maxAttempts { break }
            note("retrying once after \(out.reason?.rawValue ?? "?")")
            cleanup(button, context, restoreFocus: false)
        }
        cleanup(button, context, restoreFocus: true)
        note("done ok=\(out.ok) confirmed=\(out.confirmed) attempts=\(out.attempts)")
        return out
    }

    /// Menus that did not show up in time are worth a second try; a missing row is not.
    private static func isRetryable(_ reason: DirectFailReason?) -> Bool {
        switch reason {
        case .rootMenuMissing?, .optionsMenuMissing?, .triggerPress?: return true
        default: return false
        }
    }

    private func attemptOnce(button: AXUIElement, context: Context, parameter: EffortParameter, index: Int,
                             start: Date, out: inout PickerOutcome) {
        func elapsed() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        func remaining() -> Int { max(0, Self.budgetMs - elapsed()) }
        func note(_ text: String) { out.steps.append("\(text) at \(elapsed()) ms") }
        func fail(_ reason: DirectFailReason, _ detail: String) {
            out.reason = reason
            out.failure = detail
            note("FAILED [\(reason.rawValue)]: \(detail)")
        }
        let openedSince = ComposerBarObserver.clockMs()
        let wasExpanded = AXKit.isExpanded(button) ?? false
        note("trigger expanded=\(wasExpanded)")
        if !wasExpanded {
            guard AXKit.press(button) else { fail(.triggerPress, "could not press the trigger"); return }
            note("pressed the trigger")
        }
        let isRoot: (String) -> Bool = { PickerMenuMatch.isRootMenu(description: $0) }
        let isOptions: (String) -> Bool = { PickerMenuMatch.isOptionsMenu(description: $0, parameter: parameter) }

        guard let root = awaitMenu(context, since: openedSince, ms: min(Self.stepWaitMs, remaining()), matches: isRoot) else {
            fail(.rootMenuMissing, "root menu (' parameters') not found"); return
        }
        note("root menu found")

        var options = observer.openedMenu(since: openedSince, matching: isOptions) ?? findMenu(context, isOptions)
        if options == nil {
            let rows = AXKit.children(root)
            guard let row = rows.first(where: { PickerMenuMatch.isParameterRow(AXKit.text($0), parameter: parameter) }) else {
                fail(.parameterRowMissing, "parameter row not found among \(rows.count) rows: \(rows.prefix(6).map { AXKit.text($0) })"); return
            }
            let rowSince = ComposerBarObserver.clockMs()
            guard AXKit.press(row) else { fail(.parameterRowMissing, "could not press the parameter row"); return }
            note("pressed the parameter row once")
            options = awaitMenu(context, since: rowSince, ms: min(Self.stepWaitMs, remaining()), matches: isOptions)
        }
        guard let optionsMenu = options else { fail(.optionsMenuMissing, "options menu not found"); return }
        note("options menu found")

        let items = AXKit.children(optionsMenu)
        guard let item = items.first(where: { PickerMenuMatch.isValueRow(AXKit.text($0), parameter: parameter, index: index) }) else {
            fail(.valueRowMissing, "value row not found among \(items.count) rows: \(items.prefix(8).map { AXKit.text($0) })"); return
        }
        guard AXKit.press(item) else { fail(.valuePress, "could not press the value row"); return }
        out.ok = true
        note("pressed the value row")

        let confirmed = wait(min(Self.stepWaitMs, max(remaining(), 120)), { () -> Bool? in
            observer.readNow(trigger: "picker-confirm")?.effort.controllerLevel == index ? true : nil
        })
        out.confirmed = confirmed == true
        if !out.confirmed { out.reason = .notConfirmed }
        note("confirmed by the bar reading: \(out.confirmed)")
    }

    /// Waits for a menu: Cursor's AXMenuOpened first (nearly free), a bounded tree search every few polls.
    private func awaitMenu(_ context: Context, since: Int64, ms: Int, matches: @escaping (String) -> Bool) -> AXUIElement? {
        var polls = 0
        return wait(ms) { () -> AXUIElement? in
            polls += 1
            if let menu = observer.openedMenu(since: since, matching: matches) { return menu }
            return polls % Self.searchEveryPolls == 1 ? findMenu(context, matches) : nil
        }
    }

    // MARK: - Closing

    /// The picker never closes by itself when a value is chosen, so close it for sure.
    private func cleanup(_ button: AXUIElement, _ context: Context, restoreFocus: Bool) {
        // One bounded search to see whether a menu is up; the waits below only read the trigger's state.
        func isOpen() -> Bool { AXKit.isExpanded(button) == true }
        if isOpen() || findMenu(context, { PickerMenuMatch.isRootMenu(description: $0) }) != nil {
            AXKit.press(button)
            if wait(250, { isOpen() ? nil : true }) == nil, cursorIsFrontmost() {
                KeySynth.press("escape")
                usleep(60_000)
                KeySynth.press("escape")
                _ = wait(150, { isOpen() ? nil : true })
            }
        }
        if restoreFocus, let focused = context.focused {
            AXUIElementSetAttributeValue(focused, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        }
    }

    // MARK: - Searching

    /// Polls `check` every `pollMs` until it returns a value or `ms` passed.
    private func wait<T>(_ ms: Int, _ check: () -> T?) -> T? {
        let deadline = Date().addingTimeInterval(Double(ms) / 1000)
        repeat {
            if let value = check() { return value }
            usleep(UInt32(Self.pollMs * 1000))
        } while Date() < deadline
        return check()
    }

    /// The newest AXMenu whose description satisfies `matches`: the application's own menus first, then
    /// the window, children visited last-first (popups are appended at the end of the page). Bounded.
    private func findMenu(_ context: Context, _ matches: (String) -> Bool, maxNodes: Int = 1200) -> AXUIElement? {
        var roots: [AXUIElement] = []
        if let window = context.window { roots.append(window) }
        if let app = context.app { roots.append(contentsOf: AXKit.children(app).filter { AXKit.role($0) == kAXMenuRole }) }
        var visited = 0
        // `roots` is popped from the back: application-level menus (appended last) are looked at first.
        var stack = roots
        while let node = stack.popLast(), visited < maxNodes {
            visited += 1
            if AXKit.role(node) == kAXMenuRole {
                let b = AXKit.batch(node, [kAXDescriptionAttribute, kAXTitleAttribute])
                let label = b.string(0) ?? b.string(1) ?? ""
                if matches(label) { return node }
            }
            stack.append(contentsOf: AXKit.children(node))
        }
        return nil
    }
}
