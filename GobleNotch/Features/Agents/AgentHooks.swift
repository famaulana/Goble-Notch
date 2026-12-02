import Foundation

/// Connects coding agents to Goble Notch, and disconnects them cleanly.
///
/// - One small shell script, ~/.goble/hooks/goble-agent-hook, posts each event to the
///   local AgentServer with curl. If Goble isn't running, curl fails silently and the
///   agent carries on exactly as if the hook didn't exist.
/// - Claude Code: entries in ~/.claude/settings.json "hooks" (official hooks API).
/// - Codex CLI: the `notify` program in ~/.codex/config.toml (turn finished).
/// Our entries are recognised by the script path, so removing them never touches the
/// user's own hooks.
enum AgentHooks {
    static let marker = "goble-agent-hook"

    static var home: URL { FileManager.default.homeDirectoryForCurrentUser }
    static var scriptURL: URL { home.appendingPathComponent(".goble/hooks/\(marker)") }
    static var claudeSettingsURL: URL { home.appendingPathComponent(".claude/settings.json") }
    static var codexConfigURL: URL { home.appendingPathComponent(".codex/config.toml") }

    /// Claude Code events Goble listens to.
    static let claudeEvents = ["SessionStart", "UserPromptSubmit", "PreToolUse", "PermissionRequest", "Notification",
                               "SubagentStart", "SubagentStop", "Stop", "SessionEnd"]

    // MARK: Script

    static func writeScript(port: UInt16, token: String) throws {
        let dir = scriptURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let script = """
        #!/bin/sh
        # Goble Notch · Agent Island bridge. Safe to delete: Goble Notch recreates it when needed.
        # Usage: goble-agent-hook <agent> <event> [json]   (JSON from stdin when not given)
        AGENT="$1"; EVENT="$2"
        PORT=\(port)
        TOKEN="\(token)"
        if [ -n "$3" ]; then BODY="$3"; else BODY="$(cat)"; fi
        MAXT=3
        [ "$EVENT" = "PermissionRequest" ] && MAXT=590
        RESP=$(printf '%s' "$BODY" | /usr/bin/curl -s --max-time "$MAXT" -X POST \\
          -H "X-Goble-Token: $TOKEN" -H "Content-Type: application/json" \\
          --data-binary @- "http://127.0.0.1:$PORT/hook/$AGENT/$EVENT" 2>/dev/null) || exit 0
        [ -n "$RESP" ] && printf '%s' "$RESP"
        exit 0

        """
        try script.write(to: scriptURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: scriptURL.path)
    }

    private static func command(_ agent: String, _ event: String) -> String {
        "\"\(scriptURL.path)\" \(agent) \(event)"
    }

    // MARK: Claude Code

    static var claudeAvailable: Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(".claude").path)
    }

    static var claudeConnected: Bool {
        guard let text = try? String(contentsOf: claudeSettingsURL, encoding: .utf8) else { return false }
        return text.contains(marker)
    }

    /// Connected, and every event Goble listens to is in the file.
    static var claudeUpToDate: Bool {
        guard let text = try? String(contentsOf: claudeSettingsURL, encoding: .utf8) else { return false }
        // Each of our commands ends with `… claude <Event>"` in the JSON.
        return claudeEvents.allSatisfy { text.contains(" claude \($0)\"") }
    }

    static func connectClaude() throws {
        var root = try readClaudeSettings()
        backupOnce(claudeSettingsURL)
        var hooks = root["hooks"] as? [String: Any] ?? [:]
        for event in claudeEvents {
            var groups = withoutOurs(hooks[event] as? [[String: Any]] ?? [])
            var handler: [String: Any] = ["type": "command", "command": command("claude", event)]
            handler["timeout"] = event == "PermissionRequest" ? 600 : 5
            var group: [String: Any] = ["hooks": [handler]]
            if event == "PermissionRequest" { group["matcher"] = "*" }
            groups.append(group)
            hooks[event] = groups
        }
        root["hooks"] = hooks
        try writeJSON(root, to: claudeSettingsURL)
    }

    static func disconnectClaude() throws {
        guard FileManager.default.fileExists(atPath: claudeSettingsURL.path) else { return }
        var root = try readClaudeSettings()
        guard var hooks = root["hooks"] as? [String: Any] else { return }
        for (event, value) in hooks {
            let kept = withoutOurs(value as? [[String: Any]] ?? [])
            hooks[event] = kept.isEmpty ? nil : kept
        }
        root["hooks"] = hooks.isEmpty ? nil : hooks
        try writeJSON(root, to: claudeSettingsURL)
    }

    private static func withoutOurs(_ groups: [[String: Any]]) -> [[String: Any]] {
        groups.compactMap { group in
            var g = group
            let handlers = (g["hooks"] as? [[String: Any]] ?? []).filter { h in
                !((h["command"] as? String)?.contains(marker) ?? false)
            }
            if handlers.isEmpty { return nil }
            g["hooks"] = handlers
            return g
        }
    }

    private static func readClaudeSettings() throws -> [String: Any] {
        guard let data = try? Data(contentsOf: claudeSettingsURL), !data.isEmpty else { return [:] }
        guard let obj = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)       // never overwrite a file we can't read
        }
        return obj
    }

    private static func writeJSON(_ obj: [String: Any], to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.prettyPrinted, .withoutEscapingSlashes])
        try data.write(to: url, options: .atomic)
    }

    private static func backupOnce(_ url: URL) {
        let backup = url.appendingPathExtension("goble-backup")
        guard FileManager.default.fileExists(atPath: url.path),
              !FileManager.default.fileExists(atPath: backup.path) else { return }
        try? FileManager.default.copyItem(at: url, to: backup)
    }

    // MARK: Codex CLI

    static var codexAvailable: Bool {
        FileManager.default.fileExists(atPath: home.appendingPathComponent(".codex").path)
    }

    static var codexConnected: Bool {
        (try? String(contentsOf: codexConfigURL, encoding: .utf8))?.contains(marker) ?? false
    }

    enum CodexResult { case connected, alreadyHasNotify }

    /// Codex allows one `notify` program. If the user already has their own, we leave it alone.
    static func connectCodex() throws -> CodexResult {
        let text = (try? String(contentsOf: codexConfigURL, encoding: .utf8)) ?? ""
        let lines = text.components(separatedBy: "\n")
        if lines.contains(where: { $0.contains(marker) }) { return .connected }
        if lines.contains(where: { $0.trimmingCharacters(in: .whitespaces).hasPrefix("notify") }) { return .alreadyHasNotify }
        backupOnce(codexConfigURL)
        // `notify` is a top-level key, so it must come before any [table].
        let entry = "notify = [\"\(scriptURL.path)\", \"codex\", \"TurnComplete\"]  # \(marker)"
        try FileManager.default.createDirectory(at: codexConfigURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (entry + "\n" + text).write(to: codexConfigURL, atomically: true, encoding: .utf8)
        return .connected
    }

    static func disconnectCodex() throws {
        guard let text = try? String(contentsOf: codexConfigURL, encoding: .utf8), text.contains(marker) else { return }
        let kept = text.components(separatedBy: "\n").filter { !$0.contains(marker) }
        try kept.joined(separator: "\n").write(to: codexConfigURL, atomically: true, encoding: .utf8)
    }
}
