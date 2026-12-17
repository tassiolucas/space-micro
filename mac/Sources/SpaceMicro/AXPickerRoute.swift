import ApplicationServices
import Foundation
import SMCore

/// Route B: choose an effort level in the Agents window's model picker through Accessibility, without
/// mouse clicks. Stages (each bounded by the whole-route budget):
///   1. press the trigger if it is not expanded;
///   2. wait for the root menu (AXMenu whose description ends with " parameters"): announced by Cursor's
///      AXMenuOpened (the observer keeps those), with a bounded tree search every few polls as a fallback;
///   3. wait for its rows to be filled in (React renders them after the menu opens) and look at the whole
///      subtree (depth ≤ 6), not only direct children: rows may sit in groups, be radio items, carry their
///      label in the title, description, value, identifier or static texts, in English or localized
///      (`PickerRowMatch`);
///   4. a row naming the target level right there (inline values) is pressed directly; otherwise the
///      parameter's row is pressed ONCE (it toggles), then "show menu" / select are tried if no submenu
///      appears, and the submenu (or rows that appear inline after the expand) is searched the same way;
///   5. confirm through the composer bar reading;
///   6. ALWAYS close: press the trigger while it is expanded (Escape twice only if Cursor is frontmost), restore focus.
/// When the rows cannot be used, the opened picker is dumped node by node (`PICKER-DUMP`) for the field log.
/// Run it on its own serial queue (it waits); the observer keeps reading on its own queue meanwhile.
final class AXPickerRoute {
    static let budgetMs = 1400
    static let stepWaitMs = 450
    static let rowsWaitMs = 350
    static let pollMs = 10
    /// The tree-search fallback runs only every Nth poll (the AXMenuOpened check is nearly free).
    static let searchEveryPolls = 5
    static let maxAttempts = 2
    static let maxSnapshotNodes = 120
    static let identifierAttribute = "AXIdentifier"
    static let showMenuAction = "AXShowMenu"

    private let observer: ComposerBarObserver
    private let cursorIsFrontmost: () -> Bool

    init(observer: ComposerBarObserver, cursorIsFrontmost: @escaping () -> Bool) {
        self.observer = observer
        self.cursorIsFrontmost = cursorIsFrontmost
    }

    private typealias Context = (app: AXUIElement?, window: AXUIElement?, focused: AXUIElement?)

    /// A menu subtree as plain nodes plus the elements they came from (same indices).
    fileprivate struct Snapshot {
        var nodes: [PickerNode] = []
        var elements: [AXUIElement] = []
    }

    /// The outcome being built and the route's clock (a reference, so helpers can note and fail).
    fileprivate final class Run {
        var out = PickerOutcome()
        let start = Date()

        var elapsed: Int { Int(Date().timeIntervalSince(start) * 1000) }
        var remaining: Int { max(0, AXPickerRoute.budgetMs - elapsed) }

        func note(_ text: String) { out.steps.append("\(text) at \(elapsed) ms") }

        func fail(_ reason: DirectFailReason, _ detail: String, dump: [Snapshot] = []) {
            out.reason = reason
            out.failure = detail
            if !dump.isEmpty { out.dump = PickerDump.lines(dump.flatMap { $0.nodes }) }
            note("FAILED [\(reason.rawValue)]: \(detail)")
        }
    }

    func select(parameter: EffortParameter, index: Int) -> PickerOutcome {
        let run = Run()
        // Locate first: the context holds the window the bar was found in (nil before the first locate).
        guard let button = observer.button() else {
            run.out.reason = .notLocated
            run.out.failure = "model button not located"
            run.note("FAILED: model button not located")
            return run.out
        }
        let context = observer.pickerContext()
        for attempt in 1...Self.maxAttempts {
            run.out.attempts = attempt
            run.out.reason = nil
            run.out.failure = nil
            attemptOnce(button: button, context: context, parameter: parameter, index: index, run: run)
            if run.out.ok || !Self.isRetryable(run.out.reason) || attempt == Self.maxAttempts { break }
            run.note("retrying once after \(run.out.reason?.rawValue ?? "?")")
            cleanup(button, context, restoreFocus: false)
        }
        cleanup(button, context, restoreFocus: true)
        run.note("done ok=\(run.out.ok) confirmed=\(run.out.confirmed) attempts=\(run.out.attempts) path=\(run.out.path ?? "-")")
        return run.out
    }

    /// Menus that did not show up in time are worth a second try; a missing row is dumped instead.
    private static func isRetryable(_ reason: DirectFailReason?) -> Bool {
        switch reason {
        case .rootMenuMissing?, .optionsMenuMissing?, .triggerPress?: return true
        default: return false
        }
    }

    private func attemptOnce(button: AXUIElement, context: Context, parameter: EffortParameter, index: Int, run: Run) {
        let openedSince = ComposerBarObserver.clockMs()
        let wasExpanded = AXKit.isExpanded(button) ?? false
        run.note("trigger expanded=\(wasExpanded)")
        if !wasExpanded {
            guard AXKit.press(button) else { run.fail(.triggerPress, "could not press the trigger"); return }
            run.note("pressed the trigger")
        }
        let isRoot: (String) -> Bool = { PickerMenuMatch.isRootMenu(description: $0) }
        let isOptions: (String) -> Bool = { PickerMenuMatch.isOptionsMenu(description: $0, parameter: parameter) }

        guard let root = awaitMenu(context, since: openedSince, ms: min(Self.stepWaitMs, run.remaining), matches: isRoot) else {
            run.fail(.rootMenuMissing, "root menu (' parameters') not found"); return
        }
        run.note("root menu found")

        // An options menu may already be open (the previous run left it, or Cursor opens it on hover).
        if let options = observer.openedMenu(since: openedSince, matching: isOptions) ?? findMenu(context, isOptions) {
            pressValue(in: options, parameter: parameter, index: index, path: "submenu", run: run)
            if run.out.ok { confirm(index: index, run: run) }
            return
        }

        // Wait until the rows are there: the value itself (inline) or the parameter's row.
        var rootSnapshot = Snapshot()
        let found = wait(min(Self.rowsWaitMs, run.remaining)) { () -> (value: Int?, parameter: Int?)? in
            rootSnapshot = snapshot(root)
            let value = PickerRowMatch.valueRow(in: rootSnapshot.nodes, parameter: parameter, index: index)
            let row = PickerRowMatch.parameterRow(in: rootSnapshot.nodes, parameter: parameter)
            return value != nil || row != nil ? (value: value, parameter: row) : nil
        }
        run.note("root menu rows: \(rootSnapshot.nodes.count) nodes")
        if let value = found?.value {
            press(rootSnapshot, at: value, path: "inline", run: run)
            if run.out.ok { confirm(index: index, run: run) }
            return
        }
        guard let rowIndex = found?.parameter else {
            run.fail(.parameterRowMissing, "parameter row not found among \(rootSnapshot.nodes.count) nodes", dump: [rootSnapshot])
            return
        }
        let row = rootSnapshot.elements[rowIndex]
        let rowSince = ComposerBarObserver.clockMs()
        guard pressOrAncestor(row) else {
            run.fail(.parameterRowMissing, "could not press the parameter row", dump: [rootSnapshot]); return
        }
        run.note("pressed the parameter row once (\(rootSnapshot.nodes[rowIndex].role))")

        // The values show up as a submenu, or inline in the root menu after the expand.
        var triedAlternatives = false
        var latestRoot = rootSnapshot
        var polls = 0
        let deadline = min(Self.stepWaitMs, run.remaining)
        let reached = wait(deadline) { () -> (menu: AXUIElement?, inline: Int?)? in
            polls += 1
            if let menu = observer.openedMenu(since: rowSince, matching: isOptions) { return (menu: menu, inline: nil) }
            guard polls % Self.searchEveryPolls == 1 else { return nil }
            if let menu = findMenu(context, isOptions) ?? findMenu(below: root, isOptions) { return (menu: menu, inline: nil) }
            latestRoot = snapshot(root)
            if let value = PickerRowMatch.valueRow(in: latestRoot.nodes, parameter: parameter, index: index) {
                return (menu: nil, inline: value)
            }
            // No submenu after a while: some menus open it on "show menu" or on selection (hover), not on press.
            if !triedAlternatives, ComposerBarObserver.clockMs() - rowSince >= Int64(deadline / 2) {
                triedAlternatives = true
                let shown = AXUIElementPerformAction(row, Self.showMenuAction as CFString) == .success
                let selected = AXUIElementSetAttributeValue(row, kAXSelectedAttribute as CFString, kCFBooleanTrue) == .success
                run.note("no submenu yet: show-menu=\(shown) select=\(selected)")
            }
            return nil
        }
        if let inline = reached?.inline {
            press(latestRoot, at: inline, path: "inline-after-expand", run: run)
        } else if let menu = reached?.menu {
            run.note("options menu found")
            pressValue(in: menu, parameter: parameter, index: index, path: "submenu", run: run)
        } else {
            run.fail(.optionsMenuMissing, "options menu not found", dump: [snapshot(root)])
            return
        }
        if run.out.ok { confirm(index: index, run: run) }
    }

    private func pressValue(in menu: AXUIElement, parameter: EffortParameter, index: Int, path: String, run: Run) {
        var options = Snapshot()
        let hit = wait(min(Self.rowsWaitMs, max(run.remaining, 60))) { () -> Int? in
            options = snapshot(menu)
            return PickerRowMatch.valueRow(in: options.nodes, parameter: parameter, index: index)
        }
        guard let hit else {
            run.fail(.valueRowMissing, "value row not found among \(options.nodes.count) nodes", dump: [options]); return
        }
        press(options, at: hit, path: path, run: run)
    }

    private func press(_ snapshot: Snapshot, at index: Int, path: String, run: Run) {
        guard pressOrAncestor(snapshot.elements[index]) else {
            run.fail(.valuePress, "could not press the value row", dump: [snapshot]); return
        }
        run.out.ok = true
        run.out.path = path
        run.note("pressed the value row (\(snapshot.nodes[index].role), \(path))")
    }

    private func confirm(index: Int, run: Run) {
        let confirmed = wait(min(Self.stepWaitMs, max(run.remaining, 120)), { () -> Bool? in
            observer.readNow(trigger: "picker-confirm")?.effort.controllerLevel == index ? true : nil
        })
        run.out.confirmed = confirmed == true
        if !run.out.confirmed { run.out.reason = .notConfirmed }
        run.note("confirmed by the bar reading: \(run.out.confirmed)")
    }

    /// Presses the element, or its parent / grandparent when the element itself has no press action
    /// (a static text inside the real row).
    private func pressOrAncestor(_ element: AXUIElement) -> Bool {
        var current: AXUIElement? = element
        for _ in 0..<3 {
            guard let el = current else { return false }
            if AXKit.press(el) { return true }
            current = AXKit.parent(el)
        }
        return false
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

    /// The menu's subtree, breadth first, depth ≤ `PickerDump.maxDepth`, at most `maxSnapshotNodes` nodes.
    private func snapshot(_ root: AXUIElement) -> Snapshot {
        var out = Snapshot()
        var queue: [(element: AXUIElement, depth: Int, parent: Int?)] = [(root, 0, nil)]
        var head = 0
        let names = [kAXRoleAttribute, kAXSubroleAttribute, kAXTitleAttribute, kAXDescriptionAttribute, kAXValueAttribute,
                     Self.identifierAttribute, kAXChildrenAttribute]
        while head < queue.count, out.nodes.count < Self.maxSnapshotNodes {
            let (element, depth, parent) = queue[head]
            head += 1
            let b = AXKit.batch(element, names)
            if b.isDead || b.values.isEmpty { continue }
            var node = PickerNode(role: b.string(0) ?? "", subrole: b.string(1) ?? "", title: b.string(2) ?? "",
                                  description: b.string(3) ?? "", value: b.string(4) ?? "", identifier: b.string(5) ?? "",
                                  depth: depth, parent: parent)
            let children = (b.values.indices.contains(6) ? b.values[6] as? [AXUIElement] : nil) ?? []
            if node.role != kAXStaticTextRole, node.title.isEmpty, node.description.isEmpty, node.value.isEmpty {
                node.texts = AXKit.staticTexts(element, depth: 2)
            }
            let index = out.nodes.count
            out.nodes.append(node)
            out.elements.append(element)
            if depth < PickerDump.maxDepth {
                queue.append(contentsOf: children.map { (element: $0, depth: depth + 1, parent: Optional(index)) })
            }
        }
        return out
    }

    /// The newest AXMenu whose description satisfies `matches`: the application's own menus first, then
    /// the window, children visited last-first (popups are appended at the end of the page). Bounded.
    private func findMenu(_ context: Context, _ matches: (String) -> Bool, maxNodes: Int = 1200) -> AXUIElement? {
        var roots: [AXUIElement] = []
        if let window = context.window { roots.append(window) }
        if let app = context.app { roots.append(contentsOf: AXKit.children(app).filter { AXKit.role($0) == kAXMenuRole }) }
        return findMenu(in: roots, matches, maxNodes: maxNodes)
    }

    /// The same search below one element (a submenu nested inside the root menu).
    private func findMenu(below root: AXUIElement, _ matches: (String) -> Bool, maxNodes: Int = 200) -> AXUIElement? {
        findMenu(in: AXKit.children(root), matches, maxNodes: maxNodes)
    }

    private func findMenu(in roots: [AXUIElement], _ matches: (String) -> Bool, maxNodes: Int) -> AXUIElement? {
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
