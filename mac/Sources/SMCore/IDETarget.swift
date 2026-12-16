import Foundation

/// How much the app can do inside an IDE.
public enum IDEDriver: String, Codable, CaseIterable, Sendable {
    /// Full control: chats and agents (database + bridge extension), model, effort and mode.
    case cursor
    /// VS Code and its forks: the profile's shortcuts, with the keybindings of `ides/`.
    case vscodeFamily
    case zed
    /// Any other app: only the profile's shortcuts.
    case generic

    public var label: String {
        switch self {
        case .cursor: return "Cursor (controle completo)"
        case .vscodeFamily: return "Família VS Code"
        case .zed: return "Zed"
        case .generic: return "Outro app"
        }
    }
}

/// The IDE a profile drives.
public struct IDETarget: Codable, Equatable, Sendable {
    public var name: String
    public var bundleID: String
    public var driver: IDEDriver

    public init(name: String, bundleID: String, driver: IDEDriver) {
        self.name = name; self.bundleID = bundleID; self.driver = driver
    }

    public static let cursorBundleID = "com.todesktop.230313mzl4w4u92"
    public static let cursor = IDETarget(name: "Cursor", bundleID: cursorBundleID, driver: .cursor)

    private static let vscodeFamilyBundleIDs: Set<String> = [
        "com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.vscodium", "com.exafunction.windsurf",
    ]
    private static let zedBundleIDs: Set<String> = ["dev.zed.Zed", "dev.zed.Zed-Preview"]

    /// The target for any app; the driver follows from the bundle id, and a product.json that identifies
    /// a Cursor build (renamed or not) makes it a Cursor-type IDE.
    public static func detect(bundleID: String, name: String, product: IDEProductInfo? = nil) -> IDETarget {
        let driver: IDEDriver
        if bundleID == cursorBundleID || product?.isCursorFamily == true { driver = .cursor }
        else if vscodeFamilyBundleIDs.contains(bundleID) { driver = .vscodeFamily }
        else if zedBundleIDs.contains(bundleID) { driver = .zed }
        else { driver = .generic }
        return IDETarget(name: name, bundleID: bundleID, driver: driver)
    }
}
