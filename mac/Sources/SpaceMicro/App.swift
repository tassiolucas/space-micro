import SwiftUI
import SMCore

@main
struct SpaceMicroApp: App {
    @StateObject private var model: AppModel = {
        let m = AppModel()
        m.start()
        return m
    }()

    var body: some Scene {
        MenuBarExtra {
            MenuBarPanel().environmentObject(model)
        } label: {
            Image(systemName: model.device == nil ? "keyboard" : "keyboard.fill")
        }
        .menuBarExtraStyle(.window)

        Window(ConfigStrings.windowTitle, id: "config") {
            ConfigWindow(app: model)
        }
        .defaultSize(width: 1100, height: 720)
    }
}
