import Foundation

struct HermesSession: Identifiable, Hashable, Codable, Sendable {
    let id: String
    let title: String
    let lastActive: Double?
}

/// One transcript item. `role` is "user" or "assistant" for chat text, "reasoning" for the
/// agent's thinking, and "tool" for a tool call (described by `tool`).
struct HermesMessage: Codable, Hashable, Sendable {
    var role: String
    var text: String
    /// Optional so conversations cached before tool calls were shown still decode.
    var tool: HermesToolCall? = nil
    /// How fast this reply streamed. Only the device saw that, so it lives in the cache alone;
    /// optional so older cached conversations still decode.
    var rate: TokenRate? = nil

    var isUser: Bool { role == "user" }
}

struct HermesToolCall: Codable, Hashable, Sendable {
    var id: String
    var name: String
    /// A short argument preview, such as the command or path.
    var context: String
    /// The server's one-line result summary, when it gives one.
    var summary: String?
    var isDone: Bool
}

extension HermesToolCall {
    /// A stored OpenAI-style call, `{id, function: {name, arguments}}`. The arguments are a JSON
    /// string; stored transcripts carry no server-made preview, so pick one telling string from them.
    init?(stored call: JSON) {
        let function = call["function"]
        guard let name = function["name"].text ?? call["name"].text, !name.isEmpty else { return nil }
        var arguments = function["arguments"]
        if let raw = arguments.text { arguments = JSON.decode(Data(raw.utf8)) ?? .null }
        self.init(id: call["id"].text ?? "", name: name, context: Self.preview(of: arguments),
                  summary: nil, isDone: true)
    }

    private static func preview(of arguments: JSON) -> String {
        let preferred = ["command", "cmd", "path", "file_path", "url", "query", "pattern", "name"]
        var value = preferred.lazy.compactMap { arguments[$0].text }.first { !$0.isEmpty }
        if value == nil, case .object(let fields) = arguments {
            value = fields.keys.sorted().lazy.compactMap { fields[$0]?.text }.first { !$0.isEmpty }
        }
        let line = (value ?? "").split(whereSeparator: \.isNewline).first.map(String.init) ?? ""
        return line.count > 80 ? String(line.prefix(79)) + "…" : line
    }
}

/// A dangerous command the agent stopped on, or a sandbox folder/site it asked for, waiting for an
/// answer. Only a client that answers server→client requests ever sees one; see
/// `HermesConversation.answersServerRequests`.
struct HermesApproval: Identifiable, Equatable, Sendable {
    /// The JSON-RPC id of the request frame: how the answer is sent back.
    let frameID: JSON
    /// The approval's own id, echoed in `approval.respond` and in `approval.received`.
    let requestID: String
    /// "command" (the default when the host sends none), "access" for a folder, "network" for a site.
    let kind: String
    let command: String
    let description: String
    let risk: String?
    let tool: String?
    /// What the host offers, in its own order: any of once / session / always / deny.
    let choices: [String]

    var id: String { requestID }

    /// The line the card leads with.
    var headline: String {
        switch kind {
        case "access": return command.isEmpty ? "Folder access" : command
        case "network": return command.isEmpty ? "Network access" : command
        default: return command.isEmpty ? description : command
        }
    }

    /// Server parameters to this card. Tolerant: older hosts send only a command and a description.
    init?(params: JSON, frameID: JSON) {
        guard let requestID = params["request_id"].text ?? params["requestId"].text, !requestID.isEmpty else { return nil }
        let kind = params["kind"].text.flatMap { $0.isEmpty ? nil : $0 } ?? "command"
        // A sandbox folder or site names itself; a command arrives in `command`.
        let command = params["command"].text ?? params[kind == "network" ? "host" : "path"].text ?? ""
        let description = params["description"].text ?? params["label"].text ?? ""
        let offered = (params["choices"].list ?? []).compactMap(\.text)
        self.init(frameID: frameID, requestID: requestID, kind: kind, command: command,
                  description: description, risk: params["risk"].text, tool: params["tool_name"].text,
                  choices: offered.isEmpty ? ["once", "deny"] : offered)
    }

    init(frameID: JSON, requestID: String, kind: String, command: String, description: String,
         risk: String?, tool: String?, choices: [String]) {
        self.frameID = frameID
        self.requestID = requestID
        self.kind = kind
        self.command = command
        self.description = description
        self.risk = risk
        self.tool = tool
        self.choices = choices
    }
}

