import Foundation

/// What a VS Code family build says about itself in `<App>.app/Contents/Resources/app/product.json`.
/// Cursor and renamed Cursor builds (e.g. "Grok Build") ship one too; it names the user-data folder.
public struct IDEProductInfo: Equatable, Sendable {
    public var nameShort: String?
    public var nameLong: String?
    public var applicationName: String?
    public var dataFolderName: String?
    public var darwinBundleIdentifier: String?
    public var urlProtocol: String?
    public var updateURL: String?
    /// Top-level keys of the file (some vendors add their own, e.g. `cursorWebsite`).
    public var keys: [String]

    public init(nameShort: String? = nil, nameLong: String? = nil, applicationName: String? = nil,
                dataFolderName: String? = nil, darwinBundleIdentifier: String? = nil, urlProtocol: String? = nil,
                updateURL: String? = nil, keys: [String] = []) {
        self.nameShort = nameShort; self.nameLong = nameLong; self.applicationName = applicationName
        self.dataFolderName = dataFolderName; self.darwinBundleIdentifier = darwinBundleIdentifier
        self.urlProtocol = urlProtocol; self.updateURL = updateURL; self.keys = keys
    }

    /// Parses product.json; nil when it is not a JSON object.
    public static func parse(_ data: Data) -> IDEProductInfo? {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        func string(_ key: String) -> String? {
            guard let value = object[key] as? String else { return nil }
            let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        return IDEProductInfo(nameShort: string("nameShort"), nameLong: string("nameLong"),
                              applicationName: string("applicationName"), dataFolderName: string("dataFolderName"),
                              darwinBundleIdentifier: string("darwinBundleIdentifier"), urlProtocol: string("urlProtocol"),
                              updateURL: string("updateUrl"), keys: object.keys.sorted())
    }

    static let cursorMarker = "cursor"

    /// True for Cursor and for builds of Cursor under another name: Cursor's bundle id, or "cursor" in
    /// one of the fields a rename usually keeps (data folder, application/CLI name, URL protocol,
    /// update server) or in a vendor key.
    public var isCursorFamily: Bool {
        if darwinBundleIdentifier == IDETarget.cursorBundleID { return true }
        let fields = [nameShort, nameLong, applicationName, dataFolderName, urlProtocol, updateURL].compactMap { $0 } + keys
        return fields.contains { $0.lowercased().contains(Self.cursorMarker) }
    }

    /// Folder names under Application Support that may hold the user data, most likely first.
    /// VS Code family builds use `nameShort` ("Cursor" -> Application Support/Cursor); the others are
    /// tolerated variants (`dataFolderName` is the home dot folder, so its dot is dropped).
    public var userDataFolderCandidates: [String] {
        let dataFolder = dataFolderName.map { $0.hasPrefix(".") ? String($0.dropFirst()) : $0 }
        return IDEStatePath.unique([nameShort, nameLong, applicationName, dataFolder].compactMap { $0 })
    }
}

/// Where the IDE keeps its global state database (`state.vscdb`).
public enum IDEStatePath {
    public static let cursorFolder = "Cursor"
    public static let relativePath = "User/globalStorage/state.vscdb"

    /// Candidate paths in order: the product's folders, then the app's name, then Cursor's (last resort).
    public static func candidates(product: IDEProductInfo?, appName: String?, applicationSupport: String) -> [String] {
        let folders = unique((product?.userDataFolderCandidates ?? []) + [appName].compactMap { $0 } + [cursorFolder])
        let base = applicationSupport.hasSuffix("/") ? String(applicationSupport.dropLast()) : applicationSupport
        return folders.map { "\(base)/\($0)/\(relativePath)" }
    }

    /// The first candidate that exists; Cursor's path (not found) when none does.
    public static func resolve(product: IDEProductInfo?, appName: String?, applicationSupport: String,
                               exists: (String) -> Bool) -> (path: String, found: Bool) {
        let all = candidates(product: product, appName: appName, applicationSupport: applicationSupport)
        if let hit = all.first(where: exists) { return (hit, true) }
        return (all.last ?? "", false)
    }

    static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for name in names {
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, !trimmed.contains("/"), seen.insert(trimmed.lowercased()).inserted else { continue }
            out.append(trimmed)
        }
        return out
    }
}

/// One running app as the resolver sees it (no AppKit types).
public struct RunningIDEApp: Equatable, Sendable {
    public var bundleID: String
    public var name: String
    public var pid: Int32
    public var product: IDEProductInfo?
    public var isFrontmost: Bool

    public init(bundleID: String, name: String, pid: Int32, product: IDEProductInfo? = nil, isFrontmost: Bool = false) {
        self.bundleID = bundleID; self.name = name; self.pid = pid; self.product = product; self.isFrontmost = isFrontmost
    }
}

/// The Cursor-type IDE the app drives: the single answer to "which process is the IDE", used by the
/// Accessibility reader, the composer bar observer, the state database, the bridge and the status strip.
public struct ResolvedIDE: Equatable, Sendable {
    public enum Reason: String, Equatable, Sendable {
        /// The active profile binds a Cursor-type IDE.
        case profile
        /// A bundle id from `config.json` (`cursorBundleIDs`).
        case configured
        /// Its product.json identifies a Cursor build under another name.
        case product
    }

    public var bundleID: String
    public var name: String
    /// The running instance, nil when the IDE is not open.
    public var app: RunningIDEApp?
    public var reason: Reason

    public init(bundleID: String, name: String, app: RunningIDEApp?, reason: Reason) {
        self.bundleID = bundleID; self.name = name; self.app = app; self.reason = reason
    }

    public var isRunning: Bool { app != nil }
    public var pid: Int32? { app?.pid }

    /// True when `bundleID` is this IDE (frontmost checks, app activation).
    public func matches(bundleID other: String?) -> Bool { other == bundleID }
}

public enum CursorFamilyResolver {
    /// Picks the Cursor-type IDE:
    /// 1. the active profile's IDE when it is bound as Cursor-type (the user said so), running or not;
    ///    the factory binding (stock Cursor) only while Cursor runs, so a profile nobody re-bound still
    ///    finds a renamed build through 2 and 3;
    /// 2. a running app whose bundle id is configured (`cursorBundleIDs`, in that order);
    /// 3. a running app whose product.json identifies a Cursor build;
    /// 4. not running: the profile's IDE, else the first configured bundle id (status "Abra o Cursor").
    /// Among several instances the frontmost wins.
    public static func resolve(profileIDE: IDETarget?, configuredBundleIDs: [String], running: [RunningIDEApp]) -> ResolvedIDE {
        var profileFallback: ResolvedIDE?
        if let ide = profileIDE, ide.driver == .cursor, !ide.bundleID.isEmpty {
            let app = pick(running.filter { $0.bundleID == ide.bundleID })
            let resolved = ResolvedIDE(bundleID: ide.bundleID, name: app?.name ?? ide.name, app: app, reason: .profile)
            if app != nil || ide.bundleID != IDETarget.cursorBundleID { return resolved }
            profileFallback = resolved
        }
        for id in configuredBundleIDs {
            if let app = pick(running.filter { $0.bundleID == id }) {
                return ResolvedIDE(bundleID: id, name: app.name, app: app, reason: .configured)
            }
        }
        if let app = pick(running.filter { $0.product?.isCursorFamily == true }) {
            return ResolvedIDE(bundleID: app.bundleID, name: app.name, app: app, reason: .product)
        }
        if let profileFallback { return profileFallback }
        let id = configuredBundleIDs.first ?? IDETarget.cursorBundleID
        return ResolvedIDE(bundleID: id, name: IDETarget.cursor.name, app: nil, reason: .configured)
    }

    private static func pick(_ apps: [RunningIDEApp]) -> RunningIDEApp? {
        apps.first { $0.isFrontmost } ?? apps.first
    }
}
