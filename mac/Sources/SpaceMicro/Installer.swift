import Foundation

enum Paths {
    static let support = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Application Support/SpaceMicro", isDirectory: true)
    static let socket = support.appendingPathComponent("bridge.sock").path
    static let config = support.appendingPathComponent("config.json")
    static let slots = support.appendingPathComponent("slots.json")
    static let profiles = support.appendingPathComponent("profiles.json")
    static let effortLog = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/Logs/SpaceMicro/effort.log")
    static let cursorDir = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".cursor", isDirectory: true)
    static let hooksJSON = cursorDir.appendingPathComponent("hooks.json")
    static let hookScript = cursorDir.appendingPathComponent("hooks/space-micro-hook.sh")
    static let cursorCLI = "/Applications/Cursor.app/Contents/Resources/app/bin/cursor"
}

/// Instala o script e as entradas em ~/.cursor/hooks.json sem apagar hooks que você já tenha.
enum HookInstaller {
    static let events = ["sessionStart", "beforeSubmitPrompt", "preToolUse", "postToolUse", "afterAgentResponse", "stop", "sessionEnd"]
    static let marker = "space-micro-hook.sh"

    static let script = """
    #!/bin/sh
    # Space Micro: encaminha eventos dos hooks do Cursor para o app da barra de menus.
    # Nunca bloqueia nem altera o agente: responde na hora e envia em segundo plano.
    EVENT="$1"
    SOCK="$HOME/Library/Application Support/SpaceMicro/bridge.sock"
    PAYLOAD=$(cat)
    [ -z "$PAYLOAD" ] && PAYLOAD='{}'
    if [ -S "$SOCK" ]; then
      ( printf '{"type":"hook","event":"%s","data":%s}\\n' "$EVENT" "$PAYLOAD" | nc -U -w 1 "$SOCK" >/dev/null 2>&1 ) &
    fi
    case "$EVENT" in
      beforeSubmitPrompt) echo '{"continue":true}' ;;
      *) echo '{}' ;;
    esac
    exit 0
    """

    static var isInstalled: Bool {
        guard let data = try? Data(contentsOf: Paths.hooksJSON),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let hooks = root["hooks"] as? [String: Any] else { return false }
        let registered = events.allSatisfy { event in
            (hooks[event] as? [[String: Any]] ?? []).contains { (($0["command"] as? String) ?? "").contains(marker) }
        }
        return registered && FileManager.default.isExecutableFile(atPath: Paths.hookScript.path)
    }

    static func install() throws {
        let fm = FileManager.default
        try fm.createDirectory(at: Paths.hookScript.deletingLastPathComponent(), withIntermediateDirectories: true)
        try script.write(to: Paths.hookScript, atomically: true, encoding: .utf8)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: Paths.hookScript.path)

        var root: [String: Any] = ["version": 1, "hooks": [String: Any]()]
        if let data = try? Data(contentsOf: Paths.hooksJSON) {
            guard let existing = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                throw NSError(domain: "SM", code: 2, userInfo: [NSLocalizedDescriptionKey: "~/.cursor/hooks.json não é um objeto JSON; não alterei nada."])
            }
            root = existing
            // Backup antes da primeira alteração.
            let backup = Paths.hooksJSON.appendingPathExtension("bak-space-micro")
            if !fm.fileExists(atPath: backup.path) { try data.write(to: backup) }
        }
        root["version"] = root["version"] ?? 1
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in events {
            var list = hooks[event] as? [[String: Any]] ?? []
            list.removeAll { ($0["command"] as? String)?.contains(marker) == true }
            list.append(["command": "\"\(Paths.hookScript.path)\" \(event)"])
            hooks[event] = list
        }
        root["hooks"] = hooks
        let out = try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys])
        try out.write(to: Paths.hooksJSON, options: .atomic)
    }

    static func uninstall() throws {
        guard let data = try? Data(contentsOf: Paths.hooksJSON),
              var root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              var hooks = root["hooks"] as? [String: Any] else { return }
        for (event, value) in hooks {
            guard var list = value as? [[String: Any]] else { continue }
            list.removeAll { ($0["command"] as? String)?.contains(marker) == true }
            hooks[event] = list.isEmpty ? nil : list
        }
        root["hooks"] = hooks
        try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]).write(to: Paths.hooksJSON, options: .atomic)
    }
}

/// Instala a extensão ponte (.vsix embutido no app) com o CLI do Cursor.
enum ExtensionInstaller {
    static func vsixURL() -> URL? { Bundle.main.url(forResource: "space-micro-bridge", withExtension: "vsix") }

    /// `cli` is the resolved IDE's command line tool (a renamed Cursor build has its own); Cursor's by default.
    static func install(cli: String? = nil, completion: @escaping (Bool, String) -> Void) {
        guard let vsix = vsixURL() else { completion(false, "VSIX não encontrado no app (rode scripts/build-app.sh)"); return }
        // Only the resolved IDE's own tool: falling back to Cursor's would install into another app.
        let tool = cli ?? Paths.cursorCLI
        guard FileManager.default.isExecutableFile(atPath: tool) else {
            completion(false, "CLI da IDE não encontrado em \(tool)"); return
        }
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = ["--install-extension", vsix.path, "--force"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        p.terminationHandler = { proc in
            let out = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            DispatchQueue.main.async { completion(proc.terminationStatus == 0, out.trimmingCharacters(in: .whitespacesAndNewlines)) }
        }
        do { try p.run() } catch { completion(false, error.localizedDescription) }
    }
}
