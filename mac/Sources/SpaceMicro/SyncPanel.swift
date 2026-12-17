import AppKit
import SwiftUI
import SMCore

/// State of the live sync panel. Kept apart from `AppModel` so the 10 Hz updates only re-render the panel,
/// never the configuration window. Only the rendered text is published, and only when it changed.
final class SyncPanelModel: ObservableObject {
    static let refreshMs: Int64 = 100

    @Published private(set) var text = ""
    @Published var visible = false {
        didSet { visible ? SyncPanelWindow.shared.show(self) : SyncPanelWindow.shared.hide() }
    }
    var onCopy: (() -> Void)?

    func update(_ diagnostics: SyncDiagnostics, now: Int64) {
        let next = diagnostics.lines(now: now).joined(separator: "\n")
        if next != text { text = next }
    }
}

/// Large monospace view of every sync field (the PO films it). The text lives in an AppKit text view:
/// replacing its string 10 times a second is far cheaper than SwiftUI laying out a selectable `Text`.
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
            SyncPanelTextView(text: panel.text)
        }
        .padding(12)
        .frame(minWidth: 760, minHeight: 640)
    }
}

/// A read-only, selectable, scrolling NSTextView that only touches its storage when the text changed.
struct SyncPanelTextView: NSViewRepresentable {
    let text: String
    static let font = NSFont.monospacedSystemFont(ofSize: 15, weight: .regular)

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSTextView.scrollableTextView()
        if let view = scroll.documentView as? NSTextView {
            view.isEditable = false
            view.isSelectable = true
            view.drawsBackground = false
            view.font = Self.font
            view.textContainerInset = .zero
        }
        scroll.drawsBackground = false
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let view = scroll.documentView as? NSTextView, view.string != text else { return }
        // Keep a selection the user is making (to copy a line) instead of resetting it 10 times a second.
        guard view.selectedRange().length == 0 else { return }
        view.textStorage?.setAttributedString(NSAttributedString(string: text, attributes: [
            .font: Self.font, .foregroundColor: NSColor.labelColor,
        ]))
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
