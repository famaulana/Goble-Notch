import AppKit
import Observation

enum AgentKind: String, Codable {
    case claude, codex

    var title: String { self == .claude ? "Claude Code" : "Codex" }
    var symbol: String { self == .claude ? "sparkle" : "chevron.left.forwardslash.chevron.right" }
}

struct AgentSession: Identifiable, Equatable {
    enum State: Equatable { case idle, working, needsYou, done }

    let id: String
    var agent: AgentKind
    var cwd: String
    var state: State
    var detail: String
    var updated: Date
    /// Background helper agents (subagents) still running: id → name.
    var helpers: [String: String] = [:]

    var project: String {
        if cwd.isEmpty { return agent.title }
        if cwd == FileManager.default.homeDirectoryForCurrentUser.path { return "Home folder" }
        return (cwd as NSString).lastPathComponent
    }
}

/// A permission request waiting for Allow / Deny in the notch.
struct AgentAsk: Identifiable, Equatable {
    let id = UUID()
    let sessionID: String
    let agent: AgentKind
    let project: String
    let tool: String
    let summary: String
    let asked: Date
}

/// Agent Island (Goble Pro). Sessions and permission requests from Claude Code and Codex,
/// fed by AgentServer. Nothing runs unless the user turned it on and Pro is active.
@Observable
@MainActor
final class AgentHub: NotchFeature {
    private(set) var sessions: [AgentSession] = []
    private(set) var asks: [AgentAsk] = []
    private(set) var port: UInt16?
    private(set) var running = false
    var lastError: String?

    weak var env: AppEnvironment?
    @ObservationIgnored private var server: AgentServer?
    @ObservationIgnored private var waiting: [UUID: CheckedContinuation<Data, Never>] = [:]

    var page: PageID? { .agents }

    var ear: EarState? {
        guard running else { return nil }
        if !asks.isEmpty {
            return EarState(priority: .agentAsk, left: .symbol("hand.raised.fill"), right: .text("Allow?"))
        }
        // Main sessions working + their background helpers, each counted.
        let working = sessions.filter { $0.state == .working }.count + sessions.reduce(0) { $0 + $1.helpers.count }
        if working > 0 {
            return EarState(priority: .agentWorking, left: .symbol("sparkle"), right: .text("\(working)"))
        }
        return nil
    }

    var needsYouCount: Int { asks.count + sessions.filter { $0.state == .needsYou }.count }

    func start() { reconcile() }

    func pageWillAppear() {
        // Finished sessions fade out after a while.
        let cutoff = Date.now.addingTimeInterval(-2 * 3600)
        sessions.removeAll { $0.state != .working && $0.updated < cutoff }
    }

    /// Start or stop to match Settings + Pro. Safe to call any time.
    func reconcile() {
        guard let env else { return }
        // Demo mode: fake sessions in memory. The server (ports 47823+) never starts and
        // ~/.claude / ~/.codex hooks are never read or written.
        if DemoMode.isEnabled {
            running = true
            if sessions.isEmpty { sessions = DemoData.agentSessions() }
            return
        }
        let want = env.settings.agentsEnabled && env.pro.has(.agents)
        if want && server == nil {
            let token = Self.token
            let server = AgentServer(token: token) { [weak self] request in
                await self?.handle(request) ?? Data()
            }
            server.onReady = { [weak self] port in
                self?.port = port
                self?.running = true
                do { try AgentHooks.writeScript(port: port, token: token) }
                catch { self?.lastError = "Couldn't write the hook script: \(error.localizedDescription)" }
            }
            self.server = server
            server.start()
            // Hooks written by an older Goble miss newer events: refresh them (ours only).
            if AgentHooks.claudeConnected && !AgentHooks.claudeUpToDate { try? AgentHooks.connectClaude() }
        } else if !want, let server {
            server.stop()
            self.server = nil
            running = false
            port = nil
            for ask in asks { reply(ask, with: Data()) }
            sessions = []
        }
    }

    /// Random per-install secret shared with the hook script.
    private static var token: String {
        if let t = UserDefaults.standard.string(forKey: "agents.token") { return t }
        let t = (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
        UserDefaults.standard.set(t, forKey: "agents.token")
        return t
    }

    // MARK: Answers from the notch

    func allow(_ ask: AgentAsk) {
        reply(ask, with: Self.decision(allow: true))
    }

    func deny(_ ask: AgentAsk) {
        reply(ask, with: Self.decision(allow: false))
    }

    /// No decision: the agent shows its own permission prompt in the terminal.
    func answerInTerminal(_ ask: AgentAsk) {
        reply(ask, with: Data())
    }

    private func reply(_ ask: AgentAsk, with body: Data) {
        asks.removeAll { $0.id == ask.id }
        if let c = waiting.removeValue(forKey: ask.id) { c.resume(returning: body) }
        update(ask.sessionID) { $0.state = body.isEmpty ? .needsYou : .working }
    }

    private static func decision(allow: Bool) -> Data {
        var decision: [String: Any] = ["behavior": allow ? "allow" : "deny"]
        if !allow { decision["message"] = "Denied from Goble Notch." }
        let out: [String: Any] = ["hookSpecificOutput": ["hookEventName": "PermissionRequest", "decision": decision]]
        return (try? JSONSerialization.data(withJSONObject: out)) ?? Data()
    }

    // MARK: Events

    private func handle(_ request: AgentRequest) async -> Data {
        let json = (try? JSONSerialization.jsonObject(with: request.body) as? [String: Any]) ?? [:]
        switch request.agent {
        case "claude": return await handleClaude(request.event, json)
        case "codex": handleCodex(json); return Data()
        default: return Data()
        }
    }

    private func handleClaude(_ event: String, _ json: [String: Any]) async -> Data {
        let id = json["session_id"] as? String ?? "claude"
        let cwd = json["cwd"] as? String ?? ""
        switch event {
        case "SessionStart":
            upsert(id, .claude, cwd: cwd, state: .idle, detail: "Ready")
        case "UserPromptSubmit":
            let prompt = (json["prompt"] as? String ?? "").replacingOccurrences(of: "\n", with: " ")
            upsert(id, .claude, cwd: cwd, state: .working, detail: String(prompt.prefix(120)))
        case "Notification":
            let type = json["notification_type"] as? String ?? ""
            let busy = sessions.first(where: { $0.id == id }).map { !$0.helpers.isEmpty } ?? false
            if !busy && (type == "idle_prompt" || type == "agent_needs_input" || type == "elicitation_dialog") {
                upsert(id, .claude, cwd: cwd, state: .needsYou, detail: json["message"] as? String ?? "Waiting for you")
                chime("Tink")
            }
        case "PreToolUse":
            // Keeps the row live ("Running a command · npm test"), and picks up sessions that
            // were already running before Goble connected (they never sent SessionStart).
            let tool = json["tool_name"] as? String ?? ""
            guard !Self.terminalOnlyTools.contains(tool) else { break }
            // Launching a helper agent (Task/Agent tool): list it now, even on Claude Code
            // versions that don't send SubagentStart. SubagentStop removes it again.
            if tool == "Task" || tool == "Agent" {
                let input = json["tool_input"] as? [String: Any] ?? [:]
                let name = input["subagent_type"] as? String ?? input["description"] as? String ?? "helper"
                let key = json["tool_use_id"] as? String ?? UUID().uuidString
                upsert(id, .claude, cwd: cwd, state: .working, detail: "Started \(name)")
                update(id) { s in if !s.helpers.values.contains(name) || s.helpers[key] == nil { s.helpers[key] = name } }
                break
            }
            let what = Self.describe(tool: tool, input: json["tool_input"] as? [String: Any] ?? [:])
            let line = what.detail.isEmpty ? what.action : "\(what.action) · \(what.detail)"
            upsert(id, .claude, cwd: cwd, state: .working,
                   detail: String(line.prefix(1).uppercased() + line.dropFirst().prefix(140)))
        case "SubagentStart":
            let helper = json["agent_id"] as? String ?? UUID().uuidString
            let name = json["agent_type"] as? String ?? json["subagent_type"] as? String ?? "helper"
            upsert(id, .claude, cwd: cwd, state: .working, detail: "Started \(name)")
            update(id) { s in
                // Already listed from the Task/Agent tool call? Swap that entry for the real id.
                if let early = s.helpers.first(where: { $0.value == name && $0.key.hasPrefix("toolu_") })?.key {
                    s.helpers[early] = nil
                }
                s.helpers[helper] = name
            }
        case "SubagentStop":
            let helper = json["agent_id"] as? String
            var finishedAll = false
            update(id) { s in
                let name = json["agent_type"] as? String ?? json["subagent_type"] as? String
                if let helper, s.helpers[helper] != nil {
                    s.helpers[helper] = nil
                } else if let key = s.helpers.first(where: { $0.value == name })?.key ?? s.helpers.keys.sorted().first {
                    s.helpers[key] = nil
                }
                // The main turn already ended while it waited: this was the last helper.
                if s.helpers.isEmpty && s.detail.hasPrefix("Waiting for") {
                    s.state = .done; s.detail = "Finished"; finishedAll = true
                }
            }
            if finishedAll { finished(id) }
        case "Stop":
            // The main turn can end while background helpers keep working (Claude Code shows
            // "Waiting for 1 background agent"): stay "Working" until the last one stops.
            if let s = sessions.first(where: { $0.id == id }), !s.helpers.isEmpty {
                let names = Set(s.helpers.values).sorted().joined(separator: ", ")
                upsert(id, .claude, cwd: cwd, state: .working,
                       detail: "Waiting for \(s.helpers.count) background agent\(s.helpers.count == 1 ? "" : "s") · \(names)")
            } else {
                upsert(id, .claude, cwd: cwd, state: .done, detail: "Finished")
                finished(id)
            }
        case "SessionEnd":
            sessions.removeAll { $0.id == id }
        case "PermissionRequest":
            return await ask(id: id, cwd: cwd, json: json)
        default: break
        }
        return Data()
    }

    private func ask(id: String, cwd: String, json: [String: Any]) async -> Data {
        let tool = json["tool_name"] as? String ?? "a tool"
        let input = json["tool_input"] as? [String: Any] ?? [:]

        // Questions with answer choices (AskUserQuestion) aren't a yes/no permission: Allow/Deny
        // would be meaningless. Hand them straight back to the terminal and just tell the user.
        if Self.terminalOnlyTools.contains(tool) {
            let question = Self.firstQuestion(input) ?? "Claude Code has a question for you"
            upsert(id, .claude, cwd: cwd, state: .needsYou, detail: question)
            chime("Tink")
            env?.showToast("Claude Code is asking: \(question.prefix(60))")
            return Data()
        }

        let summary = Self.describe(tool: tool, input: input)
        upsert(id, .claude, cwd: cwd, state: .needsYou, detail: "Wants to \(summary.action)")
        let ask = AgentAsk(sessionID: id, agent: .claude, project: sessions.first { $0.id == id }?.project ?? "",
                           tool: summary.action, summary: summary.detail, asked: .now)
        asks.append(ask)
        chime("Tink")
        if env?.settings.agentAutoOpen == true { env?.onAgentNeedsYou?() }

        // No answer in time → hand the question back to the terminal.
        let wait = env?.settings.agentWaitSeconds ?? 45
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(wait))
            guard let self, self.asks.contains(where: { $0.id == ask.id }) else { return }
            self.answerInTerminal(ask)
        }
        return await withCheckedContinuation { continuation in
            // The body runs synchronously on the caller (the main actor); say so for older compilers.
            MainActor.assumeIsolated { self.waiting[ask.id] = continuation }
        }
    }

    /// Tools whose "permission" is really a question with choices: answered in the terminal.
    private static let terminalOnlyTools: Set<String> = ["AskUserQuestion"]

    private static func firstQuestion(_ input: [String: Any]) -> String? {
        let questions = input["questions"] as? [[String: Any]]
        return (questions?.first?["question"] as? String) ?? (input["question"] as? String)
    }

    /// Plain words for what the agent wants to do, plus the detail to show in the card.
    static func describe(tool: String, input: [String: Any]) -> (action: String, detail: String) {
        func path(_ key: String = "file_path") -> String {
            ((input[key] as? String) ?? (input["path"] as? String) ?? "").replacingOccurrences(
                of: FileManager.default.homeDirectoryForCurrentUser.path, with: "~")
        }
        switch tool {
        case "Bash":
            return ("run a command", input["command"] as? String ?? "")
        case "Edit", "MultiEdit":
            return ("edit a file", path())
        case "Write":
            return ("create a file", path())
        case "NotebookEdit":
            return ("edit a notebook", path("notebook_path"))
        case "Read":
            return ("read a file", path())
        case "WebFetch":
            return ("open a web page", input["url"] as? String ?? "")
        case "WebSearch":
            return ("search the web", input["query"] as? String ?? "")
        case "Task":
            return ("start a helper agent", input["description"] as? String ?? input["prompt"] as? String ?? "")
        case "ExitPlanMode":
            let plan = (input["plan"] as? String ?? "").split(separator: "\n").prefix(3).joined(separator: "\n")
            return ("start on its plan", plan)
        default:
            // MCP tools look like mcp__server__tool_name.
            if tool.hasPrefix("mcp__") {
                let parts = tool.split(separator: "_", omittingEmptySubsequences: true)
                let server = parts.count > 1 ? String(parts[1]) : "a server"
                let name = parts.dropFirst(2).joined(separator: " ")
                return ("use \(name.isEmpty ? tool : name) (\(server))", compact(input))
            }
            return ("use \(tool)", compact(input))
        }
    }

    /// Short one-line JSON of the tool's arguments, for tools we don't know.
    private static func compact(_ input: [String: Any]) -> String {
        guard !input.isEmpty, let data = try? JSONSerialization.data(withJSONObject: input, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "" }
        return String(text.prefix(300))
    }

    private func handleCodex(_ json: [String: Any]) {
        guard (json["type"] as? String) == "agent-turn-complete" else { return }
        let id = json["thread-id"] as? String ?? json["turn-id"] as? String ?? "codex"
        let message = (json["last-assistant-message"] as? String ?? "Finished").replacingOccurrences(of: "\n", with: " ")
        upsert(id, .codex, cwd: json["cwd"] as? String ?? "", state: .done, detail: String(message.prefix(120)))
        finished(id)
    }

    private func finished(_ id: String) {
        guard let s = sessions.first(where: { $0.id == id }) else { return }
        env?.showToast("\(s.agent.title) finished · \(s.project)")
        chime("Glass")
    }

    private func chime(_ name: String) {
        guard env?.settings.agentSounds ?? true else { return }
        NSSound(named: NSSound.Name(name))?.play()
    }

    // MARK: Sessions

    private func upsert(_ id: String, _ agent: AgentKind, cwd: String, state: AgentSession.State, detail: String) {
        if let i = sessions.firstIndex(where: { $0.id == id }) {
            sessions[i].state = state
            if !detail.isEmpty { sessions[i].detail = detail }
            if !cwd.isEmpty { sessions[i].cwd = cwd }
            sessions[i].updated = .now
        } else {
            sessions.append(AgentSession(id: id, agent: agent, cwd: cwd, state: state, detail: detail, updated: .now))
        }
        sessions.sort { $0.updated > $1.updated }
    }

    private func update(_ id: String, _ change: (inout AgentSession) -> Void) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        change(&sessions[i])
        sessions[i].updated = .now
    }

    // MARK: Demo mode

    static let demoHooksMessage = "Demo mode: Claude Code and Codex hooks are left untouched."

    /// ⌃⌥⌘A in demo mode: the working Claude Code session asks to run a command.
    func demoAsk() {
        guard DemoMode.isEnabled, asks.isEmpty else { return }
        let id = DemoData.claudeSessionID
        if !sessions.contains(where: { $0.id == id }) { sessions = DemoData.agentSessions() + sessions }
        let what = Self.describe(tool: "Bash", input: ["command": DemoData.agentAskCommand])
        update(id) { s in s.state = .needsYou; s.detail = "Wants to \(what.action)" }
        sessions.sort { $0.updated > $1.updated }
        asks.append(AgentAsk(sessionID: id, agent: .claude, project: sessions.first { $0.id == id }?.project ?? "",
                             tool: what.action, summary: what.detail, asked: .now))
        chime("Tink")
        if env?.settings.agentAutoOpen == true { env?.onAgentNeedsYou?() }
    }

    /// Demo mode, every few seconds: the working session moves on to its next step.
    func demoAdvance(step: Int) {
        guard DemoMode.isEnabled, asks.isEmpty,
              let s = sessions.first(where: { $0.id == DemoData.claudeSessionID }) else { return }
        let steps = DemoData.agentSteps
        update(s.id) { $0.state = .working; $0.detail = steps[step % steps.count] }
    }

    // MARK: Connect / disconnect (Settings → Agent Island)

    func connectClaude() {
        guard !DemoMode.isEnabled else { lastError = Self.demoHooksMessage; return }
        do { try AgentHooks.connectClaude(); lastError = nil }
        catch { lastError = "Couldn't update ~/.claude/settings.json (\(error.localizedDescription)). Nothing was changed." }
    }

    func disconnectClaude() {
        guard !DemoMode.isEnabled else { lastError = Self.demoHooksMessage; return }
        do { try AgentHooks.disconnectClaude() } catch { lastError = error.localizedDescription }
    }

    func connectCodex() {
        guard !DemoMode.isEnabled else { lastError = Self.demoHooksMessage; return }
        do {
            if try AgentHooks.connectCodex() == .alreadyHasNotify {
                lastError = "Codex already runs another notify program, so Goble left ~/.codex/config.toml alone."
            } else { lastError = nil }
        } catch { lastError = error.localizedDescription }
    }

    func disconnectCodex() {
        guard !DemoMode.isEnabled else { lastError = Self.demoHooksMessage; return }
        do { try AgentHooks.disconnectCodex() } catch { lastError = error.localizedDescription }
    }
}
