import ApplicationServices
import Foundation
import SMCore

/// Route B: choose an effort level in the Agents window's model picker through Accessibility, without
/// mouse clicks. Stages (each bounded by the whole-route budget):
///   1. press the trigger if it is not expanded;
///   2. wait for the root menu (AXMenu whose description ends with " parameters");
///   3. if no "<Parameter> options" menu exists yet, press the parameter's row ONCE (never again: the row toggles);
///   4. wait for the options menu and press the row whose label equals the target level;
///   5. confirm through the composer bar reading;
///   6. ALWAYS close: press the trigger while it is expanded (Escape twice only if Cursor is frontmost), restore focus.
/// Run it on its own serial queue (it waits); the observer keeps reading on its own queue meanwhile.
/// Unverified on a Mac: the menu roles and descriptions come from Cursor's bundle, so every stage is described.
final class AXPickerRoute {
    static let budgetMs = 900
    static let stepWaitMs = 300
    static let pollMs = 10

    private let observer: ComposerBarObserver
    private let cursorIsFrontmost: () -> Bool

    init(observer: ComposerBarObserver, cursorIsFrontmost: @escaping () -> Bool) {
        self.observer = observer
        self.cursorIsFrontmost = cursorIsFrontmost
    }

    func select(parameter: EffortParameter, index: Int) -> PickerOutcome {
        var out = PickerOutcome()
        let start = Date()
        func elapsed() -> Int { Int(Date().timeIntervalSince(start) * 1000) }
        func remaining() -> Int { max(0, Self.budgetMs - elapsed()) }
        func note(_ text: String) { out.steps.append("\(text) at \(elapsed()) ms") }
        func fail(_ reason: String) { out.failure = reason; note("FAILED: \(reason)") }

        // Locate first: the context holds the window the bar was found in (nil before the first locate).
        guard let button = observer.button() else { fail("model button not located"); return out }
        let context = observer.pickerContext()

        let wasExpanded = AXKit.isExpanded(button) ?? false
        note("trigger expanded=\(wasExpanded)")
        if !wasExpanded {
            guard AXKit.press(button) else { fail("could not press the trigger"); cleanup(button, context); return out }
            note("pressed the trigger")
        }

        deliver: do {
            guard let root = wait(min(Self.stepWaitMs, remaining()), { findMenu(context, { PickerMenuMatch.isRootMenu(description: $0) }) }) else {
                fail("root menu (' parameters') not found"); break deliver
            }
            note("root menu found")

            var options = findMenu(context) { PickerMenuMatch.isOptionsMenu(description: $0, parameter: parameter) }
            if options == nil {
                let rows = AXKit.children(root)
                guard let row = rows.first(where: { PickerMenuMatch.isParameterRow(AXKit.text($0), parameter: parameter) }) else {
                    fail("parameter row not found among \(rows.count) rows: \(rows.prefix(6).map { AXKit.text($0) })"); break deliver
                }
                guard AXKit.press(row) else { fail("could not press the parameter row"); break deliver }
                note("pressed the parameter row once")
                options = wait(min(Self.stepWaitMs, remaining()), { findMenu(context) { PickerMenuMatch.isOptionsMenu(description: $0, parameter: parameter) } })
            }
            guard let optionsMenu = options else { fail("options menu not found"); break deliver }
            note("options menu found")

            let items = AXKit.children(optionsMenu)
            guard let item = items.first(where: { PickerMenuMatch.isValueRow(AXKit.text($0), parameter: parameter, index: index) }) else {
                fail("value row not found among \(items.count) rows: \(items.prefix(8).map { AXKit.text($0) })"); break deliver
            }
            guard AXKit.press(item) else { fail("could not press the value row"); break deliver }
            out.ok = true
            note("pressed the value row")

            let confirmed = wait(min(Self.stepWaitMs, max(remaining(), 120)), { () -> Bool? in
                observer.readNow(trigger: "picker-confirm")?.effort.controllerLevel == index ? true : nil
            })
            out.confirmed = confirmed == true
            note("confirmed by the bar reading: \(out.confirmed)")
        }

        cleanup(button, context)
        note("done ok=\(out.ok) confirmed=\(out.confirmed)")
        return out
    }

    // MARK: - Closing

    /// The picker never closes by itself when a value is chosen, so close it for sure.
    private func cleanup(_ button: AXUIElement, _ context: (app: AXUIElement?, window: AXUIElement?, focused: AXUIElement?)) {
        func isOpen() -> Bool {
            if AXKit.isExpanded(button) == true { return true }
            return findMenu(context, { PickerMenuMatch.isRootMenu(description: $0) }) != nil
        }
        if isOpen() {
            AXKit.press(button)
            if wait(250, { isOpen() ? nil : true }) == nil, cursorIsFrontmost() {
                KeySynth.press("escape")
                usleep(60_000)
                KeySynth.press("escape")
                _ = wait(150, { isOpen() ? nil : true })
            }
        }
        if let focused = context.focused {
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
    private func findMenu(_ context: (app: AXUIElement?, window: AXUIElement?, focused: AXUIElement?),
                          _ matches: (String) -> Bool, maxNodes: Int = 2500) -> AXUIElement? {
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
