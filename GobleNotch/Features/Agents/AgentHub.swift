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

    var project: String { cwd.isEmpty ? agent.title : (cwd as NSString).lastPathComponent }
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
        let working = sessions.filter { $0.state == .working }.count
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
            if type == "idle_prompt" || type == "agent_needs_input" || type == "elicitation_dialog" {
                upsert(id, .claude, cwd: cwd, state: .needsYou, detail: json["message"] as? String ?? "Waiting for you")
                chime("Tink")
            }
        case "Stop":
            upsert(id, .claude, cwd: cwd, state: .done, detail: "Finished")
            finished(id)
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
        let summary = (input["command"] as? String)
            ?? (input["file_path"] as? String).map { ($0 as NSString).abbreviatingWithTildeInPath }
            ?? (input["url"] as? String)
            ?? (input["description"] as? String)
            ?? tool
        upsert(id, .claude, cwd: cwd, state: .needsYou, detail: "Wants to use \(tool)")
        let ask = AgentAsk(sessionID: id, agent: .claude, project: sessions.first { $0.id == id }?.project ?? "",
                           tool: tool, summary: summary, asked: .now)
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

    // MARK: Connect / disconnect (Settings → Agent Island)

    func connectClaude() {
        do { try AgentHooks.connectClaude(); lastError = nil }
        catch { lastError = "Couldn't update ~/.claude/settings.json (\(error.localizedDescription)). Nothing was changed." }
    }

    func disconnectClaude() {
        do { try AgentHooks.disconnectClaude() } catch { lastError = error.localizedDescription }
    }

    func connectCodex() {
        do {
            if try AgentHooks.connectCodex() == .alreadyHasNotify {
                lastError = "Codex already runs another notify program, so Goble left ~/.codex/config.toml alone."
            } else { lastError = nil }
        } catch { lastError = error.localizedDescription }
    }

    func disconnectCodex() {
        do { try AgentHooks.disconnectCodex() } catch { lastError = error.localizedDescription }
    }
}
