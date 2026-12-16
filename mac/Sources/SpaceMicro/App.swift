import AppKit
import SwiftUI
import SMCore

/// Menu-bar app: the status item and its panel are AppKit (`StatusItemController`), the configuration
/// window is opened by `ConfigWindowController`. SwiftUI's `MenuBarExtra(.window)` was dropped: it opened
/// the panel on the wrong display, at the bottom, with a blank area above the content.
@main
struct SpaceMicroApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        Settings { EmptyView() }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()
    private var statusItem: StatusItemController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        model.start()
        statusItem = StatusItemController(model: model)
    }
}
