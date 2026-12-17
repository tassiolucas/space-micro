import AppKit
import Combine
import SwiftUI
import SMCore

/// The menu-bar status item and its panel (the SwiftUI `MenuBarPanel`, unchanged), positioned by
/// `MenuPanelPlacement`: right under the item that was clicked, on that item's display, top-aligned and
/// exactly as tall as its content, also when Diagnóstico expands (the top edge stays put).
final class StatusItemController: NSObject {
    /// The live controller, so the panel's actions can close it.
    private(set) static weak var shared: StatusItemController?

    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
    private var panel: MenuPanelWindow?
    private var hosting: FittingHostingView?
    private var anchor: CGRect = .zero
    private weak var anchorScreen: NSScreen?
    private var monitors: [Any] = []
    private var resignObserver: NSObjectProtocol?
    private var closedAt = Date.distantPast
    /// The content size the panel was last placed for (a resize that does not change it is ignored).
    private var placedSize: NSSize?
    private var cancellables: Set<AnyCancellable> = []

    init(model: AppModel) {
        self.model = model
        super.init()
        Self.shared = self
        if let button = statusItem.button {
            button.target = self
            button.action = #selector(toggle(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        }
        model.$device
            .receive(on: RunLoop.main)
            .sink { [weak self] device in self?.updateIcon(connected: device != nil) }
            .store(in: &cancellables)
    }

    private func updateIcon(connected: Bool) {
        let image = NSImage(systemSymbolName: connected ? "keyboard.fill" : "keyboard", accessibilityDescription: "Space Micro")
        image?.isTemplate = true
        statusItem.button?.image = image
    }

    @objc private func toggle(_ sender: Any?) {
        if panel?.isVisible == true { close(); return }
        // The click that closed the panel by taking focus away must not reopen it at once.
        guard Date().timeIntervalSince(closedAt) > 0.25 else { return }
        open()
    }

    func open() {
        guard let button = statusItem.button, let buttonWindow = button.window else { return }
        let panel = self.panel ?? makePanel()
        let buttonFrame = buttonWindow.convertToScreen(button.convert(button.bounds, to: nil))
        // With a menu bar on every display, the click tells which display's item was used.
        anchor = MenuPanelPlacement.anchor(button: buttonFrame, mouse: NSEvent.mouseLocation, screens: NSScreen.screens.map(\.frame))
        anchorScreen = screen(containing: anchor) ?? buttonWindow.screen
        placedSize = nil
        place(panel)
        panel.makeKeyAndOrderFront(nil)
        button.highlight(true)
        installMonitors()
    }

    func close() {
        guard let panel, panel.isVisible else { return }
        panel.orderOut(nil)
        statusItem.button?.highlight(false)
        closedAt = Date()
        removeMonitors()
    }

    // MARK: - Panel

    private func makePanel() -> MenuPanelWindow {
        let view = FittingHostingView(rootView: AnyView(MenuBarPanel().environmentObject(model)))
        view.wantsLayer = true
        view.layer?.cornerRadius = 12
        view.layer?.masksToBounds = true
        view.onFittingSizeChange = { [weak self] size in
            guard let self, let panel = self.panel, panel.isVisible, size != self.placedSize else { return }
            self.place(panel)
        }
        let panel = MenuPanelWindow()
        panel.contentView = view
        hosting = view
        self.panel = panel
        return panel
    }

    /// Sizes the panel to its content and hangs it under the status item.
    private func place(_ panel: NSPanel) {
        guard let hosting, let screen = anchorScreen ?? screen(containing: anchor) else { return }
        let content = hosting.fittingSize
        placedSize = content
        let frame = MenuPanelPlacement.frame(anchor: anchor, content: content, visibleFrame: screen.visibleFrame)
        panel.setFrame(frame, display: true)
    }

    private func screen(containing rect: CGRect) -> NSScreen? {
        let screens = NSScreen.screens
        return MenuPanelPlacement.screenIndex(for: rect, screens: screens.map(\.frame)).map { screens[$0] }
    }

    // MARK: - Closing on outside clicks, Escape and focus loss

    private func installMonitors() {
        removeMonitors()
        if let global = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] _ in
            self?.close()
        }) { monitors.append(global) }
        if let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown], handler: { [weak self] event in
            guard let self, let panel = self.panel else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { self.close(); return nil }   // Escape
                return event
            }
            if event.window !== panel, event.window !== self.statusItem.button?.window { self.close() }
            return event
        }) { monitors.append(local) }
        resignObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: panel,
                                                                queue: .main) { [weak self] _ in self?.close() }
    }

    private func removeMonitors() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
    }
}

/// Borderless, non-activating panel: it takes keyboard focus (⌘, ⌘Q, Escape) without pulling the IDE
/// out of the front, like a menu.
final class MenuPanelWindow: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isFloatingPanel = true
        level = .popUpMenu
        hasShadow = true
        isOpaque = false
        backgroundColor = .clear
        isMovable = false
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        becomesKeyOnlyIfNeeded = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
}

/// A hosting view that reports when its SwiftUI content changes size (Diagnóstico expanding/collapsing).
final class FittingHostingView: NSHostingView<AnyView> {
    var onFittingSizeChange: ((NSSize) -> Void)?

    override func invalidateIntrinsicContentSize() {
        super.invalidateIntrinsicContentSize()
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.onFittingSizeChange?(self.fittingSize)
        }
    }
}

/// The configuration window, opened from the panel (no SwiftUI `Window` scene: the status item is AppKit).
/// It exists only between an explicit "Abrir configuração" and its close: closing drops it, and it is never
/// restored by macOS, so nothing else (the sync panel, an app activation, a relaunch) can bring it back.
final class ConfigWindowController: NSObject, NSWindowDelegate {
    static let shared = ConfigWindowController()
    private var window: NSWindow?

    func show(model: AppModel) {
        if window == nil {
            let w = NSWindow(contentViewController: NSHostingController(rootView: ConfigWindow(app: model)))
            w.title = ConfigStrings.windowTitle
            w.styleMask = [.titled, .closable, .miniaturizable, .resizable]
            w.setContentSize(NSSize(width: 1100, height: 720))
            w.isReleasedWhenClosed = false
            w.isRestorable = false
            w.delegate = self
            w.center()
            window = w
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func windowWillClose(_ notification: Notification) {
        guard (notification.object as? NSWindow) === window else { return }
        window?.delegate = nil
        window = nil
    }
}
