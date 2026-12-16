import Foundation
import SMCore

/// Socket Unix local (~/Library/Application Support/SpaceMicro/bridge.sock).
/// Clientes: o script dos hooks do Cursor (uma linha e fecha) e a extensão ponte (fica ligada).
/// Protocolo: uma mensagem JSON por linha.
final class BridgeServer {
    var onHook: (([String: Any]) -> Void)?
    var onExtension: ((Bool) -> Void)?

    private var listenFD: Int32 = -1
    private var acceptSource: DispatchSourceRead?
    private final class Client {
        let fd: Int32
        var source: DispatchSourceRead?
        var buffer = Data()
        var isExtension = false
        var capabilities: Set<String> = []
        var version = ""
        var windowKind = BridgeWindowKind.unknown
        var nativeWindowID: String?
        /// Connection order: the routing is deterministic.
        var sequence = 0
        init(fd: Int32) { self.fd = fd }
    }
    private var clients: [Int32: Client] = [:]
    private var nextID = 1
    private var nextSequence = 0
    /// The Cursor window being driven (from the composer bar's CSS class): requests go to the
    /// extension client of that window, never to "any client".
    var frontKind = BridgeWindowKind.unknown
    private var pending: [Int: ([String: Any]) -> Void] = [:]

    var extensionConnected: Bool { clients.values.contains { $0.isExtension } }

    private var extensionClients: [Client] { clients.values.filter(\.isExtension).sorted { $0.sequence < $1.sequence } }

    private var routedClient: Client? {
        let list = extensionClients
        let infos = list.map { BridgeClientInfo(capabilities: $0.capabilities, windowKind: $0.windowKind,
                                                nativeWindowID: $0.nativeWindowID, version: $0.version) }
        return BridgeRouting.pick(infos, front: frontKind).map { list[$0] }
    }

    /// Native window id the routed extension client announced (sync panel), nil when none.
    var routedWindowID: String? { routedClient?.nativeWindowID }

    /// An extension client exists for the window being driven (false in an Agents window without one).
    var extensionReachable: Bool { routedClient != nil }

    /// Version the connected extension announced in its hello ("" when none or unknown).
    var extensionVersion: String { clients.values.first { $0.isExtension }?.version ?? "" }

    /// The connected extension can run `cycleN` (extension 0.2.0 or newer; older ones ignore it).
    var supportsClassicWindow: Bool { routedClient?.capabilities.contains(ClassicWindowBridge.capability) ?? false }
    var supportsSetModelParams: Bool { routedClient?.capabilities.contains("setModelParams") ?? false }
    var supportsCycleN: Bool { routedClient?.capabilities.contains("cycleN") ?? false }

    func start(path: String) throws {
        try FileManager.default.createDirectory(atPath: (path as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EIO) }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else { close(fd); throw POSIXError(.ENAMETOOLONG) }
        withUnsafeMutableBytes(of: &addr.sun_path) { raw in
            raw.copyBytes(from: bytes)
            raw[bytes.count] = 0
        }
        let size = socklen_t(MemoryLayout<sockaddr_un>.size)
        let bound = withUnsafePointer(to: &addr) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, size) } }
        guard bound == 0, listen(fd, 8) == 0 else { close(fd); throw POSIXError(.EADDRINUSE) }
        chmod(path, 0o600)  // só o seu usuário
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        listenFD = fd
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        src.setEventHandler { [weak self] in self?.accept() }
        src.resume()
        acceptSource = src
    }

    private func accept() {
        let fd = Darwin.accept(listenFD, nil, nil)
        guard fd >= 0 else { return }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        let client = Client(fd: fd)
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .main)
        src.setEventHandler { [weak self, weak client] in
            guard let self, let client else { return }
            self.read(client)
        }
        client.source = src
        clients[fd] = client
        src.resume()
    }

    private func read(_ c: Client) {
        var chunk = [UInt8](repeating: 0, count: 65536)
        let n = Darwin.read(c.fd, &chunk, chunk.count)
        if n <= 0 { drop(c); return }
        c.buffer.append(contentsOf: chunk[0..<n])
        if c.buffer.count > 1_000_000 { drop(c); return }
        while let nl = c.buffer.firstIndex(of: 0x0A) {
            let line = c.buffer[c.buffer.startIndex..<nl]
            c.buffer.removeSubrange(c.buffer.startIndex...nl)
            guard let obj = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any] else { continue }
            handle(obj, from: c)
        }
    }

    private func drop(_ c: Client) {
        c.source?.cancel()
        close(c.fd)
        clients[c.fd] = nil
        if c.isExtension { onExtension?(extensionConnected) }
    }

    private func handle(_ obj: [String: Any], from c: Client) {
        switch obj["type"] as? String {
        case "hook": onHook?(obj)
        case "hello":
            if obj["client"] as? String == "cursor-extension" {
                c.isExtension = true
                c.capabilities = Set(obj["capabilities"] as? [String] ?? [])
                c.version = obj["version"] as? String ?? ""
                c.windowKind = BridgeRouting.kind(windowKind: obj["windowKind"] as? String, isGlass: obj["isGlass"] as? Bool)
                c.nativeWindowID = (obj["nativeWindowId"] as? String) ?? (obj["nativeWindowId"] as? NSNumber)?.stringValue
                nextSequence += 1
                c.sequence = nextSequence
                onExtension?(true)
            }
        case "result":
            if let id = obj["id"] as? Int, let cb = pending.removeValue(forKey: id) { cb(obj) }
        default: break
        }
    }

    private func write(_ obj: [String: Any], to c: Client) -> Bool {
        guard var data = try? JSONSerialization.data(withJSONObject: obj) else { return false }
        data.append(0x0A)
        return data.withUnsafeBytes { Darwin.write(c.fd, $0.baseAddress, data.count) } == data.count
    }

    /// Pede à extensão para executar um comando do Cursor/VS Code.
    func execute(command: String, args: [Any] = [], completion: ((Bool, String?) -> Void)? = nil) {
        request(["type": "exec", "command": command, "args": args]) { reply in
            completion?(reply["ok"] as? Bool ?? false, reply["error"] as? String)
        } fail: { completion?(false, "extensão ponte não conectada") }
    }

    func executeFirst(commands: [String], args: [Any] = [], completion: ((Bool, String?) -> Void)? = nil) {
        request(["type": "execFirst", "commands": commands, "args": args]) { reply in
            completion?(reply["ok"] as? Bool ?? false, reply["error"] as? String)
        } fail: { completion?(false, "extensão ponte não conectada") }
    }

    /// The extension's answer to a `cycleN` request.
    struct CycleReply {
        /// Runs that finished (a partial count is possible).
        let done: Int
        /// "timeout" means the answer never came: the commands may or may not have run.
        /// "expired" means the extension skipped the request because the app had given up on it.
        let error: String?
        /// The command that ran (reported by the extension).
        let command: String?
        /// Time from sending the request to the answer, as the app saw it.
        let latencyMs: Int
        /// The answer is late or the request was dropped for being late: treat the delivery as unknown.
        var timedOut: Bool { error == "timeout" || error == "expired" }
    }

    /// Runs the first available command `count` times back to back inside Cursor (no focus needed).
    /// The request carries a time-to-live a little shorter than the app's timeout, so a request the
    /// app gave up on is never run late (that would press twice).
    func cycle(commands: [String], count: Int, timeout timeoutOverride: TimeInterval? = nil,
               completion: @escaping (CycleReply) -> Void) {
        let timeout = timeoutOverride ?? (4.0 + 0.4 * Double(count))
        let started = ProcessInfo.processInfo.systemUptime
        func elapsedMs() -> Int { Int((ProcessInfo.processInfo.systemUptime - started) * 1000) }
        let body: [String: Any] = ["type": "cycleN", "commands": commands, "count": count,
                                   "ttlMs": Int((timeout - 0.3) * 1000)]
        request(body, timeout: timeout) { reply in
            completion(CycleReply(done: reply["done"] as? Int ?? 0, error: reply["error"] as? String,
                                  command: reply["command"] as? String, latencyMs: elapsedMs()))
        } fail: { completion(CycleReply(done: 0, error: "extensão ponte não conectada", command: nil, latencyMs: 0)) }
    }

    /// Sets the selected chat's model parameters directly (classic window only). `handled` is false in
    /// the Agents window (the same command would create a new agent there).
    func setModelParams(modelID: String, params: [[String: String]],
                        completion: @escaping (_ handled: Bool, _ ok: Bool, _ error: String?) -> Void) {
        request(["type": "setModelParams", "modelId": modelID, "params": params], timeout: 2) { reply in
            completion(reply["handled"] as? Bool ?? (reply["error"] as? String == "timeout"),
                       reply["ok"] as? Bool ?? false, reply["error"] as? String)
        } fail: { completion(true, false, "extensão ponte não conectada") }
    }

    /// Classic-window chat commands that never toggle the panel (`cycleMode`, `focusChat`).
    /// `handled` is false when the extension is in the Agents window.
    func classicWindow(_ type: String, completion: @escaping (_ handled: Bool, _ ok: Bool) -> Void) {
        request(["type": type]) { reply in
            completion(reply["handled"] as? Bool ?? false, reply["ok"] as? Bool ?? false)
        } fail: { completion(false, false) }
    }

    func closeActiveEditor(completion: @escaping (Bool) -> Void) {
        request(["type": "closeActiveEditor"]) { reply in
            completion(reply["closed"] as? Bool ?? false)
        } fail: { completion(false) }
    }

    /// Lista comandos registrados no Cursor que contêm `filter` (para descobrir IDs).
    func listCommands(filter: String, completion: @escaping ([String]) -> Void) {
        request(["type": "listCommands", "filter": filter]) { reply in
            completion(reply["commands"] as? [String] ?? [])
        } fail: { completion([]) }
    }

    private func request(_ body: [String: Any], timeout: TimeInterval = 3,
                         reply: @escaping ([String: Any]) -> Void, fail: () -> Void) {
        guard let ext = routedClient else { fail(); return }
        let id = nextID
        nextID += 1
        var msg = body
        msg["id"] = id
        pending[id] = reply
        if !write(msg, to: ext) { pending[id] = nil; fail(); return }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout) { [weak self] in
            if let cb = self?.pending.removeValue(forKey: id) { cb(["ok": false, "error": "timeout"]) }
        }
    }
}
