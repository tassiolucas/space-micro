import Foundation

/// What the bridge knows about one connected extension client (one Cursor window).
public struct BridgeClientInfo: Equatable, Sendable {
    public var capabilities: Set<String>
    public var windowKind: BridgeWindowKind
    public var nativeWindowID: String?
    public var version: String

    public init(capabilities: Set<String> = [], windowKind: BridgeWindowKind = .unknown,
                nativeWindowID: String? = nil, version: String = "") {
        self.capabilities = capabilities
        self.windowKind = windowKind
        self.nativeWindowID = nativeWindowID
        self.version = version
    }
}

/// Which extension client receives a request. Capabilities belong to the client that announced them,
/// never to "any client": the Agents window must not be answered by the classic window's extension.
public enum BridgeRouting {
    /// The window kind from the extension's hello (`windowKind`, else `isGlass`).
    public static func kind(windowKind: String?, isGlass: Bool?) -> BridgeWindowKind {
        if let windowKind, let kind = BridgeWindowKind(rawValue: windowKind) { return kind }
        if let isGlass { return isGlass ? .agents : .classic }
        return .unknown
    }

    /// Index of the client to use while `front` is the window being driven. A known window kind only
    /// matches clients of that kind (no client = nil, so the caller falls back to keystrokes); an unknown
    /// front uses the first client.
    public static func pick(_ clients: [BridgeClientInfo], front: BridgeWindowKind) -> Int? {
        guard !clients.isEmpty else { return nil }
        switch front {
        case .unknown:
            return clients.firstIndex { $0.windowKind != .agents } ?? 0
        case .classic, .agents:
            return clients.firstIndex { $0.windowKind == front }
                ?? clients.firstIndex { $0.windowKind == .unknown }
        }
    }

    public static func supports(_ capability: String, clients: [BridgeClientInfo], front: BridgeWindowKind) -> Bool {
        pick(clients, front: front).map { clients[$0].capabilities.contains(capability) } ?? false
    }
}
