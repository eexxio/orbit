import Foundation

/// One chat: its own gateway socket, the runtime session it resumed or created, and its turns.
@MainActor
final class HermesConversation {
    /// The stored session key, once the host has one.
    private(set) var storedKey: String?
    private var runtimeID: String?
    private var acceptsReplyEvents = true
    private var socket: URLSessionWebSocketTask?
    private var reader: Task<Void, Never>?
    private var heartbeat: Task<Void, Never>?
    private var connectionID = UUID()
    private var nextID = 0
    private var pending: [Int: CheckedContinuation<JSON, Error>] = [:]

    var onDelta: ((String) -> Void)?
    /// Final text, output-token count, and an error if the host only produced a partial reply.
    var onComplete: ((String?, Int?, String?) -> Void)?
    var onError: ((String) -> Void)?
    var onDisconnect: (() -> Void)?
    var onTitle: ((String) -> Void)?
    /// Reply text sealed before a tool call; `alreadyStreamed` means it came as deltas too.
    var onInterim: ((_ text: String, _ alreadyStreamed: Bool) -> Void)?
    /// Thinking text; `replace` swaps the current block's text instead of appending to it.
    var onReasoning: ((_ text: String, _ replace: Bool) -> Void)?
    var onToolStart: ((HermesToolCall) -> Void)?
    var onToolComplete: ((_ id: String, _ summary: String?) -> Void)?
    /// A dangerous command or a sandbox permission the host is waiting on. Only sent when
    /// `answersServerRequests` is on.
    var onApproval: ((HermesApproval) -> Void)?

    /// Whether this client takes server→client requests. The phone leaves it off: its chat has no
    /// approval card, and a client that never advertised is never asked. The watch turns it on so a
    /// dangerous command can be allowed from the wrist.
    var answersServerRequests = false

    /// Answers an approval. `choice` is one the request offered: once, session, always, or deny.
    func answer(_ approval: HermesApproval, choice: String) {
        let reply: JSON = .object(["jsonrpc": .string("2.0"), "id": approval.frameID,
                                   "result": .object(["choice": .string(choice)])])
        socket?.send(.string(String(decoding: reply.encoded(), as: UTF8.self))) { _ in }
    }


    private let client = HermesClient.shared

    init(storedKey: String?) { self.storedKey = storedKey }

    func close() {
        connectionID = UUID()
        reader?.cancel(); heartbeat?.cancel()
        reader = nil; heartbeat = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil; runtimeID = nil
        failPending(HermesError.socketClosed)
    }

    /// Sends one prompt, opening the socket and session first when needed.
    func send(_ text: String) async throws {
        if socket == nil || runtimeID == nil { try await open() }
        guard let runtimeID else { throw HermesError.unsupported }
        acceptsReplyEvents = true
        _ = try await call("prompt.submit", ["session_id": .string(runtimeID), "text": .string(text), "queued": .bool(true)])
    }

    /// Opens the socket and the session without prompting anything, because an approval may already
    /// be waiting for this chat (the host replays it on resume). Safe to call more than once.
    func attach() async {
        guard socket == nil else { return }
        try? await open()
    }

    func interrupt(timeout: Duration) async -> Bool {
        acceptsReplyEvents = false
        guard let runtimeID else { return false }
        do {
            _ = try await call("session.interrupt", ["session_id": .string(runtimeID)], timeout: timeout)
            return true
        } catch {
            return false
        }
    }

    private func open() async throws {
        close()
        let opening = connectionID
        let (upgrade, session) = try await client.gatewayUpgrade()
        guard connectionID == opening else { throw HermesError.socketClosed }
        let task = session.webSocketTask(with: upgrade)
        task.maximumMessageSize = 16 * 1024 * 1024
        task.resume()
        socket = task

        // Handshake: the host's first frame is the `gateway.ready` event.
        let ready = try await Self.receive(task)
        guard socket === task else { throw HermesError.socketClosed }
        guard ready["method"].text == "event", ready["params"]["type"].text == "gateway.ready" else {
            throw HermesError.unsupported
        }
        startReader(task)
        startHeartbeat(task)
        if answersServerRequests { await declareCapabilities() }

        let profile = client.profile
        if let storedKey {
            let reply = try await call("session.resume", ["profile": .string(profile), "session_id": .string(storedKey),
                                                          "close_on_disconnect": .bool(false), "source": .string("gui"),
                                                          "omit_messages": .bool(true)])
            guard socket === task else { throw HermesError.socketClosed }
            guard let runtime = reply["session_id"].text, !runtime.isEmpty else { throw HermesError.unsupported }
            runtimeID = runtime
            surfaceOpenRequests(reply["open_requests"].list ?? [])
        } else {
            let reply = try await call("session.create", ["profile": .string(profile), "source": .string("gui")])
            guard socket === task else { throw HermesError.socketClosed }
            guard let runtime = reply["session_id"].text, !runtime.isEmpty else { throw HermesError.unsupported }
            runtimeID = runtime
            storedKey = reply["stored_session_id"].text ?? reply["info"]["stored_session_id"].text
        }
    }

    private func call(_ method: String, _ params: [String: JSON], timeout: Duration? = nil) async throws -> JSON {
        guard let socket else { throw HermesError.socketClosed }
        nextID += 1
        let id = nextID
        let frame: JSON = .object(["jsonrpc": .string("2.0"), "id": .number(Double(id)),
                                   "method": .string(method), "params": .object(params)])
        var timer: Task<Void, Never>?
        defer { timer?.cancel() }
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = continuation
            if let timeout {
                timer = Task { [weak self] in
                    do { try await Task.sleep(for: timeout) } catch { return }
                    self?.pending.removeValue(forKey: id)?.resume(throwing: HermesError.socketClosed)
                }
            }
            let data = String(decoding: frame.encoded(), as: UTF8.self)
            socket.send(.string(data)) { [weak self] error in
                guard let error else { return }
                Task { @MainActor in self?.pending.removeValue(forKey: id)?.resume(throwing: error) }
            }
        }
    }

    /// Tells the host this client takes its questions, so a dangerous command can stop here. Failure
    /// is not fatal: without it the host simply never asks us.
    private func declareCapabilities() async {
        _ = try? await call("client.capabilities", [
            "client": .object(["name": .string("orbit-watch"), "version": .string("1.0"), "kind": .string("mobile")]),
            "server_requests": .bool(true)
        ])
    }

    /// A server→client request: an approval, a clarify question, a sudo password. The watch answers
    /// approvals; everything else gets the host's "not shown here" code, which hands the question to a
    /// surface that can show it instead of leaving the agent waiting out its deadline.
    private func answer(request frame: JSON) {
        if answersServerRequests, frame["method"].text == "approval",
           let approval = HermesApproval(params: frame["params"], frameID: frame["id"]) {
            onApproval?(approval)
            return
        }
        // Nothing advertised (the phone): keep the old empty result for a host that sends one anyway.
        let reply: JSON
        if answersServerRequests {
            reply = .object(["jsonrpc": .string("2.0"), "id": frame["id"],
                             "error": .object(["code": .number(4404),
                                               "message": .string("Orbit Watch can't show this request.")])])
        } else {
            reply = .object(["jsonrpc": .string("2.0"), "id": frame["id"], "result": .object([:])])
        }
        socket?.send(.string(String(decoding: reply.encoded(), as: UTF8.self))) { _ in }
    }

    /// Approvals still open when we attach: a resume replays them, so a card the watch missed while
    /// it was closed shows up instead of hanging the turn until it times out.
    private func surfaceOpenRequests(_ frames: [JSON]) {
        guard answersServerRequests else { return }
        for frame in frames where frame["method"].text == "approval" {
            if let approval = HermesApproval(params: frame["params"], frameID: frame["id"]) { onApproval?(approval) }
        }
    }

    private func startReader(_ task: URLSessionWebSocketTask) {
        reader = Task { [weak self] in
            do {
                while !Task.isCancelled {
                    let frame = try await Self.receive(task)
                    guard let self, self.socket === task else { return }
                    self.consume(frame)
                }
            } catch {
                guard let self, self.socket === task else { return }
                self.close()
                if self.acceptsReplyEvents { self.onDisconnect?() }
            }
        }
    }

    private func startHeartbeat(_ task: URLSessionWebSocketTask) {
        heartbeat = Task {
            var beat = 0
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(15)) } catch { return }
                beat += 1
                try? await task.send(.string(#"{"jsonrpc":"2.0","id":"heartbeat-\#(beat)","method":"gateway.ping","params":{}}"#))
            }
        }
    }

    private func consume(_ frame: JSON) {
        if frame["method"].text == "event" { apply(frame["params"]); return }
        // A server→client request (approvals, questions): this client doesn't advertise
        // `server_requests`, so the host shouldn't send any; answer empty to be safe.
        // JSON-RPC tells requests from responses by `method`; echo the request's id unchanged.
        if frame["method"].text != nil {
            guard frame["id"] != .null else { return }
            answer(request: frame)
            return
        }
        guard let id = frame["id"].int, let continuation = pending.removeValue(forKey: id) else { return }
        if frame["error"] != .null {
            continuation.resume(throwing: HermesError.server(frame["error"]["message"].text ?? "The server refused the request."))
        } else {
            continuation.resume(returning: frame["result"])
        }
    }

    private func apply(_ event: JSON) {
        if let session = event["session_id"].text, let runtimeID, session != runtimeID { return }
        guard acceptsReplyEvents || ["session.info", "session.title"].contains(event["type"].text ?? "") else { return }
        let payload = event["payload"]
        switch event["type"].text ?? "" {
        case "message.delta":
            if let text = payload["text"].text, !text.isEmpty { onDelta?(text) }
        case "message.interim":
            if let text = payload["text"].text, !text.isEmpty { onInterim?(text, payload["already_streamed"].flag == true) }
        // `thinking.delta` is spinner and wait-notice text, not the model's reasoning: left out.
        case "reasoning.delta", "reasoning.available":
            if let text = payload["text"].text, !text.isEmpty { onReasoning?(text, event["type"].text == "reasoning.available") }
        case "tool.start":
            guard let id = payload["tool_id"].text, let name = payload["name"].text else { return }
            onToolStart?(HermesToolCall(id: id, name: name, context: payload["context"].text ?? "",
                                        summary: nil, isDone: false))
        case "tool.complete":
            if let id = payload["tool_id"].text { onToolComplete?(id, payload["summary"].text) }
        case "message.complete":
            if event["admission_id"].text != nil, event["execution_generation"] == .null { return }
            if payload["status"].text == "error" {
                if payload["partial"].flag == true {
                    onComplete?(payload["text"].text, Self.outputTokens(payload),
                                payload["error"].text ?? "The server couldn't finish the reply.")
                } else {
                    onError?(payload["text"].text ?? payload["error"].text ?? "The turn failed.")
                }
            } else {
                onComplete?(payload["text"].text, Self.outputTokens(payload), nil)
            }
        case "error":
            onError?(payload["message"].text ?? "The turn failed.")
        case "session.title":
            if let title = payload["title"].text, !title.isEmpty { onTitle?(title) }
        case "session.info":
            if let key = payload["stored_session_id"].text, !key.isEmpty, storedKey == nil { storedKey = key }
        default:
            break
        }
    }

    /// Output tokens for the turn, if the host says. Hermes releases and providers name
    /// this differently (OpenAI- vs Anthropic-style usage), so try the common spellings.
    private static func outputTokens(_ payload: JSON) -> Int? {
        for usage in [payload["usage"], payload["info"]["usage"], payload] {
            for key in ["output_tokens", "completion_tokens", "outputTokens", "completionTokens"] {
                if let n = usage[key].int, n > 0 { return n }
            }
        }
        return nil
    }

    private func failPending(_ error: Error) {
        let all = pending.values
        pending.removeAll()
        all.forEach { $0.resume(throwing: error) }
    }

    nonisolated private static func receive(_ task: URLSessionWebSocketTask) async throws -> JSON {
        switch try await task.receive() {
        case .string(let s): return JSON.decode(Data(s.utf8)) ?? .null
        case .data(let d): return JSON.decode(d) ?? .null
        @unknown default: return .null
        }
    }
}
