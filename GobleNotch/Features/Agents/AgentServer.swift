import Foundation
import Network

/// One hook call from an agent: POST /hook/<agent>/<event> with the agent's JSON as body.
struct AgentRequest: Sendable {
    let agent: String
    let event: String
    let body: Data
}

/// A minimal HTTP/1.1 server on 127.0.0.1 only. The hook script (AgentHooks) posts every
/// event here; the reply body goes back to the agent (used to answer permission requests).
/// Requests without the right X-Goble-Token are refused, so other local apps can't drive it.
final class AgentServer: @unchecked Sendable {
    typealias Handler = @MainActor @Sendable (AgentRequest) async -> Data

    static let firstPort: UInt16 = 47_823
    private let queue = DispatchQueue(label: "app.goble.agents.server")
    private var listener: NWListener?
    private let token: String
    private let handler: Handler
    private var attempt: UInt16 = 0
    /// Called on the main actor with the port that actually bound.
    var onReady: (@MainActor @Sendable (UInt16) -> Void)?

    init(token: String, handler: @escaping Handler) {
        self.token = token
        self.handler = handler
    }

    func start() {
        queue.async { self.bind(port: Self.firstPort) }
    }

    func stop() {
        queue.async {
            self.listener?.cancel()
            self.listener = nil
        }
    }

    private func bind(port: UInt16) {
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        params.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: port)!)
        guard let listener = try? NWListener(using: params) else { retry(after: port); return }
        self.listener = listener
        listener.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                let ready = self.onReady
                Task { @MainActor in ready?(port) }
            case .failed:
                listener.cancel()
                self.retry(after: port)
            default: break
            }
        }
        listener.newConnectionHandler = { [weak self] connection in self?.accept(connection) }
        listener.start(queue: queue)
    }

    /// Port taken (another copy of Goble, or another app): try the next few.
    private func retry(after port: UInt16) {
        attempt += 1
        guard attempt < 8 else { Log.notch.error("Agent server: no free port"); return }
        queue.asyncAfter(deadline: .now() + 0.2) { self.bind(port: port + 1) }
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, done, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.count > 4 * 1024 * 1024 { connection.cancel(); return }   // nobody sends this much
            if let request = Self.parse(buffer) {
                self.handle(request, on: connection)
            } else if done || error != nil {
                connection.cancel()
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    private struct Parsed {
        let path: String
        let token: String?
        let body: Data
    }

    /// Returns nil until the headers and the whole body (Content-Length) have arrived.
    private static func parse(_ data: Data) -> Parsed? {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)),
              let head = String(data: data[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let parts = lines.first?.split(separator: " ") ?? []
        guard parts.count >= 2 else { return Parsed(path: "", token: nil, body: Data()) }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = end.upperBound
        guard data.count - bodyStart >= length else { return nil }
        return Parsed(path: String(parts[1]), token: headers["x-goble-token"],
                      body: data.subdata(in: bodyStart..<(bodyStart + length)))
    }

    private func handle(_ parsed: Parsed, on connection: NWConnection) {
        // /hook/<agent>/<event>
        let segments = parsed.path.split(separator: "?").first?.split(separator: "/").map(String.init) ?? []
        guard parsed.token == token, segments.count == 3, segments[0] == "hook" else {
            respond(connection, status: "403 Forbidden", body: Data())
            return
        }
        let request = AgentRequest(agent: segments[1], event: segments[2], body: parsed.body)
        let handler = self.handler
        Task { @MainActor [weak self] in
            let reply = await handler(request)
            self?.respond(connection, status: "200 OK", body: reply)
        }
    }

    private func respond(_ connection: NWConnection, status: String, body: Data) {
        let head = "HTTP/1.1 \(status)\r\nContent-Type: application/json\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        connection.send(content: Data(head.utf8) + body, completion: .contentProcessed { _ in connection.cancel() })
    }
}
