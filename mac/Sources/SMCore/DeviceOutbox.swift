import Foundation

/// What kind of message goes to the keyboard, for coalescing the outgoing queue.
public enum OutboundKind: Equatable, Sendable {
    /// A whole `sm.lights` frame (agents, keys, ring): a newer one makes every pending light message obsolete.
    case fullLights
    /// An `sm.lights` message carrying only the ring (`ambient`): a newer one replaces the pending one.
    case ringLights
    /// Anything else (hello, beep, profile, ...): sent once, in order.
    case ordered

    public static func of(_ json: String) -> OutboundKind {
        guard let data = json.data(using: .utf8),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              object["method"] as? String == "sm.lights" else { return .ordered }
        guard let params = object["params"] as? [String: Any] else { return .ordered }
        return Set(params.keys) == ["ambient"] ? .ringLights : .fullLights
    }
}

/// The keyboard's outgoing queue. HID output reports are synchronous (a full light frame is about ten
/// reports; over Bluetooth each one waits for the link), so they are sent on a background queue, never on
/// the main thread. While the link is slow, light messages are coalesced: only the newest frame and the
/// newest ring step are worth sending. Ordered messages (hello, beep) are never dropped unless the queue
/// overflows. Pure: the app owns the queue and the device.
public struct DeviceOutbox: Equatable, Sendable {
    public static let defaultCapacity = 32

    public struct Item: Equatable, Sendable {
        public var kind: OutboundKind
        public var json: String
    }

    public let capacity: Int
    public private(set) var pending: [Item] = []
    /// Messages dropped because a newer one replaced them (or the queue overflowed).
    public private(set) var coalesced = 0

    public init(capacity: Int = DeviceOutbox.defaultCapacity) { self.capacity = max(1, capacity) }

    public var isEmpty: Bool { pending.isEmpty }
    public var count: Int { pending.count }

    public mutating func enqueue(_ json: String) {
        let kind = OutboundKind.of(json)
        let before = pending.count
        switch kind {
        case .fullLights: pending.removeAll { $0.kind == .fullLights || $0.kind == .ringLights }
        case .ringLights: pending.removeAll { $0.kind == .ringLights }
        case .ordered: break
        }
        coalesced += before - pending.count
        pending.append(Item(kind: kind, json: json))
        if pending.count > capacity {
            coalesced += pending.count - capacity
            pending.removeFirst(pending.count - capacity)
        }
    }

    public mutating func pop() -> String? {
        pending.isEmpty ? nil : pending.removeFirst().json
    }

    public mutating func removeAll() { pending.removeAll() }
}
