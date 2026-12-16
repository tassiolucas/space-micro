import AppKit
import SMCore

/// The app's single answer to "which process is the IDE": the Cursor-type IDE resolved from the active
/// profile, `config.json` and the running apps' product.json (`CursorFamilyResolver`), plus the state
/// database it writes. The Accessibility reader, the composer bar observer, the database store, the
/// bridge routing and the status strip all read it from here. Main thread only.
final class IDELocator {
    static let productRelativePath = "Contents/Resources/app/product.json"

    private(set) var resolved = CursorFamilyResolver.resolve(profileIDE: nil, configuredBundleIDs: [], running: [])
    private(set) var dbPath = CursorStore.defaultPath
    private(set) var dbFound = false
    /// product.json by bundle path (nil = the app has none); read once per bundle.
    private var productCache: [String: IDEProductInfo?] = [:]

    /// Resolves again; true when the IDE (bundle, pid, name, reason) or its database changed.
    @discardableResult
    func refresh(profileIDE: IDETarget, configuredBundleIDs: [String]) -> Bool {
        let frontPID = NSWorkspace.shared.frontmostApplication?.processIdentifier
        let running = NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> RunningIDEApp? in
                guard let id = app.bundleIdentifier else { return nil }
                return RunningIDEApp(bundleID: id, name: app.localizedName ?? id, pid: app.processIdentifier,
                                     product: product(of: app.bundleURL), isFrontmost: app.processIdentifier == frontPID)
            }
        let next = CursorFamilyResolver.resolve(profileIDE: profileIDE, configuredBundleIDs: configuredBundleIDs, running: running)
        let product = next.app?.product ?? product(of: NSWorkspace.shared.urlForApplication(withBundleIdentifier: next.bundleID))
        let state = IDEStatePath.resolve(product: product, appName: next.name, applicationSupport: CursorStore.applicationSupport,
                                         exists: { FileManager.default.fileExists(atPath: $0) })
        let changed = Self.identity(next) != Self.identity(resolved) || state.path != dbPath || state.found != dbFound
        resolved = next
        dbPath = state.path
        dbFound = state.found
        return changed
    }

    /// The running IDE's process.
    var pid: pid_t? { resolved.pid }

    /// The IDE's command line tool (`<App>/Contents/Resources/app/bin/<applicationName>`), to install the extension.
    var cliPath: String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: resolved.bundleID) else { return nil }
        let name = product(of: url)?.applicationName ?? "cursor"
        return url.appendingPathComponent("Contents/Resources/app/bin/\(name)").path
    }

    /// One line for the trace.
    var summary: String {
        "\(resolved.name) bundle=\(resolved.bundleID) pid=\(resolved.pid.map { String($0) } ?? "-") reason=\(resolved.reason.rawValue)"
            + " db=\(dbPath) found=\(dbFound)"
    }

    private static func identity(_ r: ResolvedIDE) -> String {
        "\(r.bundleID)|\(r.name)|\(r.pid.map { String($0) } ?? "-")|\(r.reason.rawValue)"
    }

    /// product.json of a bundle, cached.
    func product(of bundleURL: URL?) -> IDEProductInfo? {
        guard let bundleURL else { return nil }
        let key = bundleURL.path
        if let cached = productCache[key] { return cached }
        let file = bundleURL.appendingPathComponent(Self.productRelativePath)
        let info = (try? Data(contentsOf: file)).flatMap(IDEProductInfo.parse)
        productCache[key] = info
        return info
    }
}
