import Foundation

/// The controller's state as the trace log shows it: level names and indices (never raw guesses).
public struct EffortTraceState: Equatable, Sendable {
    public var levelNames: [String]
    public var applied: Int?
    public var target: Int?
    public var inFlight: Int
    public var retries: Int

    public init(levelNames: [String], applied: Int?, target: Int?, inFlight: Int, retries: Int) {
        self.levelNames = levelNames
        self.applied = applied
        self.target = target
        self.inFlight = inFlight
        self.retries = retries
    }

    /// "1(medium)", "unset", "?" (unknown) or "#7" (outside the list).
    func describe(_ index: Int?) -> String {
        guard let index else { return "?" }
        if index == EffortController.unset { return "unset" }
        guard levelNames.indices.contains(index) else { return "#\(index)" }
        return "\(index)(\(levelNames[index]))"
    }

    var text: String {
        "levels=[\(levelNames.joined(separator: ","))] applied=\(describe(applied)) target=\(describe(target))"
            + " inFlight=\(inFlight) retries=\(retries)"
    }
}

/// One thing worth knowing about the effort path. Plain values only: formatting stays pure.
public enum EffortTraceEvent: Equatable, Sendable {
    /// Knob detent (`delta` > 0 raises) and what the controller made of it.
    case detent(delta: Int, outcome: String)
    /// A burst of forward presses was planned.
    case planned(presses: Int)
    /// How the burst is being delivered ("bridge cycleN" or "keystroke").
    case route(String, presses: Int)
    /// The bridge answered a cycleN request.
    case ack(done: Int, planned: Int, command: String?, error: String?, latencyMs: Int?)
    /// A delivery decision that is not the normal path (fallback to keys, unknown delivery, ...).
    case fallback(String)
    /// A database reading: `raw` is the level index (nil = unreadable), `verdict` what the controller did.
    case reading(raw: Int?, verdict: String, note: String)
    /// The final outcome of a verification ("confirmed", "retry", "gave up", ...).
    case verification(String)
    /// The ring was flashed with this colour.
    case ring(rgb: UInt32, reason: String)
    case note(String)
}

public enum EffortTrace {
    /// `2026-12-15T10:20:30.123-03:00` (milliseconds, the given zone).
    public static func timestamp(_ date: Date, timeZone: TimeZone = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.timeZone = timeZone
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    /// One log line: `<timestamp> <TAG> <detail> | <state>`. Never contains a newline.
    public static func line(_ event: EffortTraceEvent, state: EffortTraceState, at date: Date,
                            timeZone: TimeZone = .current) -> String {
        let (tag, detail) = describe(event, state: state)
        let body = "\(timestamp(date, timeZone: timeZone)) \(tag) \(detail) | \(state.text)"
        return body.replacingOccurrences(of: "\n", with: " ").replacingOccurrences(of: "\r", with: " ")
    }

    static func describe(_ event: EffortTraceEvent, state: EffortTraceState) -> (String, String) {
        switch event {
        case .detent(let delta, let outcome):
            return ("DETENT", "\(delta > 0 ? "+" : "")\(delta) \(outcome)")
        case .planned(let presses):
            return ("PLAN", "presses=\(presses) from=\(state.describe(state.applied)) to=\(state.describe(state.target))")
        case .route(let route, let presses):
            return ("ROUTE", "\(route) presses=\(presses)")
        case .ack(let done, let planned, let command, let error, let latencyMs):
            var parts = ["done=\(done)/\(planned)"]
            if let command { parts.append("command=\(command)") }
            if let latencyMs { parts.append("latency=\(latencyMs)ms") }
            if let error { parts.append("error=\(error)") }
            return ("ACK", parts.joined(separator: " "))
        case .fallback(let reason):
            return ("FALLBACK", reason)
        case .reading(let raw, let verdict, let note):
            let suffix = note.isEmpty ? "" : " (\(note))"
            return ("DB", "value=\(state.describe(raw)) \(verdict)\(suffix)")
        case .verification(let result):
            return ("VERIFY", result)
        case .ring(let rgb, let reason):
            return ("RING", "color=#\(hex6(rgb)) \(reason)")
        case .note(let text):
            return ("NOTE", text)
        }
    }

    static func hex6(_ rgb: UInt32) -> String {
        let digits = String(rgb & 0xFFFFFF, radix: 16, uppercase: true)
        return String(repeating: "0", count: max(0, 6 - digits.count)) + digits
    }

    /// The last `count` non-empty lines of `text`, in order, joined with newlines.
    public static func lastLines(of text: String, count: Int) -> String {
        guard count > 0 else { return "" }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init).filter { !$0.isEmpty }
        return lines.suffix(count).joined(separator: "\n")
    }
}

/// Append-only text log with a size cap: past `maxBytes` the file moves to `<name>.1`
/// (replacing the previous one) and a new file starts. Safe to call from any thread.
public final class EffortLogFile: @unchecked Sendable {
    public static let defaultMaxBytes = 512 * 1024
    public let url: URL
    private let maxBytes: Int
    private let lock = NSLock()

    public init(url: URL, maxBytes: Int = EffortLogFile.defaultMaxBytes) {
        self.url = url
        self.maxBytes = max(1, maxBytes)
    }

    public var rotatedURL: URL { url.appendingPathExtension("1") }

    /// Appends one line (a trailing newline is added). Failures are swallowed: logging must never
    /// disturb the knob.
    public func append(_ line: String) {
        lock.lock()
        defer { lock.unlock() }
        let manager = FileManager.default
        try? manager.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        rotateIfNeeded(manager)
        let data = Data((line + "\n").utf8)
        if !manager.fileExists(atPath: url.path) { manager.createFile(atPath: url.path, contents: data); return }
        guard let handle = try? FileHandle(forWritingTo: url) else { return }
        defer { try? handle.close() }
        _ = try? handle.seekToEnd()
        try? handle.write(contentsOf: data)
    }

    /// The last `count` lines (empty string when there is no log yet).
    public func tail(lines count: Int) -> String {
        lock.lock()
        defer { lock.unlock() }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else { return "" }
        return EffortTrace.lastLines(of: text, count: count)
    }

    private func rotateIfNeeded(_ manager: FileManager) {
        let attributes = try? manager.attributesOfItem(atPath: url.path)
        let size = (attributes?[.size] as? NSNumber)?.intValue ?? 0
        guard size >= maxBytes else { return }
        try? manager.removeItem(at: rotatedURL)
        try? manager.moveItem(at: url, to: rotatedURL)
    }
}

/// pt-BR texts of the diagnostics menu about the effort trace.
public enum EffortDiagnosticsStrings {
    public static let copyLogMenu = "Copiar log do esforço"
    public static let logCopied = "Log do esforço copiado para a área de transferência"
    public static let logEmpty = "O log do esforço ainda está vazio"
}

extension EffortTracker {
    /// Snapshot for the trace log.
    public var traceState: EffortTraceState {
        let names: [String]
        if case .known(let parameter) = support { names = parameter.values } else { names = [] }
        return EffortTraceState(levelNames: names, applied: controller.applied, target: controller.target,
                                inFlight: controller.inFlight, retries: controller.retries)
    }
}
