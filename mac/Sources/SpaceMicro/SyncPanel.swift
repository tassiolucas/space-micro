import AppKit
import SwiftUI
import SMCore

/// State of the live sync panel. Kept apart from `AppModel` so the 10 Hz updates only re-render the panel,
/// never the configuration window.
final class SyncPanelModel: ObservableObject {
    static let refreshMs: Int64 = 100

    @Published private(set) var diagnostics = SyncDiagnostics()
    @Published private(set) var now: Int64 = 0
    @Published var visible = false {
        didSet { visible ? SyncPanelWindow.shared.show(self) : SyncPanelWindow.shared.hide() }
    }
    var onCopy: (() -> Void)?

    func update(_ diagnostics: SyncDiagnostics, now: Int64) {
        self.diagnostics = diagnostics
        self.now = now
    }
}

/// Large monospace view of every sync field (the PO films it).
struct SyncPanelView: View {
    @ObservedObject var panel: SyncPanelModel
    @State private var floating = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(SyncDiagnosticsStrings.panelTitle).font(.headline)
                Spacer()
                Toggle(SyncDiagnosticsStrings.floating, isOn: $floating)
                    .onChange(of: floating) { _, on in SyncPanelWindow.shared.setFloating(on) }
                Button(SyncDiagnosticsStrings.copy) { panel.onCopy?() }
            }
            ScrollView {
                Text(panel.diagnostics.lines(now: panel.now).joined(separator: "\n"))
                    .font(.system(size: 15, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(12)
        .frame(minWidth: 760, minHeight: 640)
    }
}

/// The panel's own small window, always on top by default.
final class SyncPanelWindow: NSObject, NSWindowDelegate {
    static let shared = SyncPanelWindow()
    private var window: NSPanel?
    private weak var model: SyncPanelModel?

    func show(_ model: SyncPanelModel) {
        self.model = model
        if window == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 820, height: 760),
                                styleMask: [.titled, .closable, .resizable, .utilityWindow, .nonactivatingPanel],
                                backing: .buffered, defer: false)
            panel.title = SyncDiagnosticsStrings.panelTitle
            panel.isFloatingPanel = true
            panel.level = .floating
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.contentView = NSHostingView(rootView: SyncPanelView(panel: model))
            panel.delegate = self
            panel.center()
            window = panel
        }
        window?.orderFrontRegardless()
    }

    func hide() { window?.orderOut(nil) }

    func setFloating(_ on: Bool) { window?.level = on ? .floating : .normal }

    func windowWillClose(_ notification: Notification) {
        if model?.visible == true { model?.visible = false }
    }
}
