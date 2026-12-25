import Foundation

/// What `Undertone --mcp` asks the running app, over the app's socket: one JSON object a line.
public enum AgentRequest: Sendable, Equatable {
    /// The note being taken, if there is one.
    case status
    case open(id: String)
    case start(title: String?, client: String?)
    case stop(recording: String)
    case edit(id: String, NoteEdits.Edit)

    public static let version = 1

    public var json: JSON {
        var out: [String: JSON] = ["v": .int(Self.version)]
        switch self {
        case .status: out["do"] = "status"
        case .open(let id): out.merge(["do": "open", "id": .string(id)]) { _, new in new }
        case .start(let title, let client):
            out["do"] = "start"
            out["title"] = title.map(JSON.string)
            out["client"] = client.map(JSON.string)
        case .stop(let recording): out.merge(["do": "stop", "recording": .string(recording)]) { _, new in new }
        case .edit(let id, let edit):
            out["id"] = .string(id)
            switch edit {
            case .summary(let summary): out.merge(["do": "summary", "summary": .string(summary)]) { _, new in new }
            case .title(let title): out.merge(["do": "title", "title": .string(title)]) { _, new in new }
            case .tags(let tags): out.merge(["do": "tags", "tags": .array(tags.map(JSON.string))]) { _, new in new }
            }
        }
        return .object(out)
    }

    public init?(_ json: JSON) {
        let id = json["id"]?.string
        switch json["do"]?.string {
        case "status": self = .status
        case "open": guard let id else { return nil }; self = .open(id: id)
        case "start": self = .start(title: json["title"]?.string, client: json["client"]?.string)
        case "stop": guard let recording = json["recording"]?.string else { return nil }; self = .stop(recording: recording)
        case "summary": guard let id, let summary = json["summary"]?.string else { return nil }; self = .edit(id: id, .summary(summary))
        case "title": guard let id, let title = json["title"]?.string else { return nil }; self = .edit(id: id, .title(title))
        case "tags": guard let id, let tags = json["tags"]?.list else { return nil }; self = .edit(id: id, .tags(tags.compactMap(\.string)))
        default: return nil
        }
    }
}

public enum AgentReply: Sendable, Equatable {
    case done(JSON)
    /// `later`: it may work in a moment, as while the app is still loading.
    case refused(String, later: Bool = false)

    var json: JSON {
        switch self {
        case .done(let value): ["v": .int(AgentRequest.version), "ok": true, "value": value]
        case .refused(let why, let later): ["v": .int(AgentRequest.version), "ok": false, "error": .string(why), "later": .bool(later)]
        }
    }

    init?(_ json: JSON) {
        switch json["ok"]?.bool {
        case true?: self = .done(json["value"] ?? [:])
        case false?: self = .refused(json["error"]?.string ?? "Undertone refused.", later: json["later"]?.bool ?? false)
        case nil: return nil
        }
    }
}
