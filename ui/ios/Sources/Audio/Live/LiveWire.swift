import Foundation

/// The wire format of OpenAI's Live API (speech in, speech out, over one WebSocket),
/// for the Bridge's live voice session (`BridgeLive`). One JSON text frame per event.
/// A voice model speaks; a delegated backend model thinks and calls the tools.

struct LiveToolCall: @unchecked Sendable {
    let id: String
    let name: String
    let args: [String: Any]
}

enum LiveEvent: @unchecked Sendable {
    case started
    case audio(Data)            // 24 kHz mono 16-bit PCM
    case heard(String)          // the person's speech, as it is transcribed
    case said(String)           // the voice's speech, as it is transcribed
    case text(String)           // the backend's whole answer
    case call(LiveToolCall)
    case responseDone
    case closed(String)
    case error(String)
    case other
}

enum LiveCodec {
    static let url = URL(string: "wss://api.openai.com/v1/live/sessions")!
    static let voiceModel = "gpt-live-1.1", backendModel = "gpt-6-luna"
    static let rate = 24_000.0

    static func start(voice: String, voiceInstructions: String, backendInstructions: String, tools: [[String: Any]]) -> [String: Any] {
        ["type": "session.start", "session": [
            "model": voiceModel, "instructions": voiceInstructions,
            "audio": ["format": ["type": "audio/pcm", "rate": Int(rate)], "output": ["voice": voice]],
            "delegation": ["type": "responses", "responses": ["model": backendModel, "instructions": backendInstructions, "tools": tools]]]]
    }

    static func audio(_ pcm: Data) -> [String: Any] { ["type": "session.input_audio.append", "audio": pcm.base64EncodedString()] }

    /// Something the app saw (text starts with "Event:"): the item, then the request to answer it.
    static func event(_ text: String) -> [[String: Any]] {
        [["type": "response.item.create", "item": ["type": "message", "role": "developer", "content": [["type": "input_text", "text": text]]]],
         ["type": "response.create"]]
    }

    static func result(_ id: String, _ output: String) -> [String: Any] {
        ["type": "response.item.create", "item": ["type": "function_call_output", "call_id": id, "output": output]]
    }
    static let resume: [String: Any] = ["type": "response.create"]
    static let close: [String: Any] = ["type": "session.close"]

    /// The slots a tool call from the model may run with. A delete is never confirmed by
    /// the model, whatever it sends: `confirmed` and the email's key come only from the
    /// person's tap on Delete (`BridgeLive.confirmTrash`).
    static func modelSlots(_ name: String, _ args: [String: Any]) -> [String: Any] {
        guard name == "trash" else { return args }
        var slots = args
        slots["confirmed"] = false
        slots["conversation"] = nil
        return slots
    }

    static func parse(_ data: Data) -> LiveEvent {
        guard let e = try? JSONSerialization.jsonObject(with: data) as? [String: Any], let type = e["type"] as? String else { return .other }
        switch type {
        case "session.started": return .started
        case "session.output_audio.delta": return (e["delta"] as? String).flatMap { Data(base64Encoded: $0) }.map(LiveEvent.audio) ?? .other
        case "session.input_transcript.delta": return .heard(e["delta"] as? String ?? "")
        case "session.output_transcript.delta": return .said(e["delta"] as? String ?? "")
        case "session.closed": return .closed(e["reason"] as? String ?? "closed")
        case "error": return .error((e["error"] as? [String: Any])?["message"] as? String ?? "The voice service reported an error.")
        case "response.event":
            guard let inner = e["event"] as? [String: Any], let t = inner["type"] as? String else { return .other }
            switch t {
            case "response.output_text.done": return .text(inner["text"] as? String ?? "")
            case "response.completed": return .responseDone
            case "response.output_item.done":
                // The call is read here: an arguments event alone does not name it.
                guard let item = inner["item"] as? [String: Any], item["type"] as? String == "function_call",
                      let id = item["call_id"] as? String, let name = item["name"] as? String else { return .other }
                let args = (item["arguments"] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] } ?? [:]
                return .call(LiveToolCall(id: id, name: name, args: args))
            default: return .other
            }
        default: return .other
        }
    }
}

/// The connection to the Live API. The tests pass a fake.
protocol LiveLink: AnyObject, Sendable {
    func send(_ json: [String: Any])
    var events: AsyncStream<LiveEvent> { get }
    func close()
}

final class LiveSocket: LiveLink, @unchecked Sendable {
    let events: AsyncStream<LiveEvent>
    private let out: AsyncStream<LiveEvent>.Continuation
    private let task: URLSessionWebSocketTask

    init(key: String) {
        var request = URLRequest(url: LiveCodec.url)
        request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
        task = URLSession(configuration: .ephemeral).webSocketTask(with: request)
        task.maximumMessageSize = 16 << 20   // a second of speech arrives in one frame
        (events, out) = AsyncStream.makeStream()
        task.resume()
        receive()
    }

    private func receive() {
        task.receive { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(.string(let s)): out.yield(LiveCodec.parse(Data(s.utf8))); receive()
            case .success(.data(let d)): out.yield(LiveCodec.parse(d)); receive()
            case .success: receive()
            case .failure(let error):
                // A wrong key ends the handshake with 401: say that, not "socket is not connected".
                let code = (task.response as? HTTPURLResponse)?.statusCode
                out.yield(.closed(code == 401 ? "OpenAI refused the key. Check it in Settings." : error.localizedDescription))
                out.finish()
            }
        }
    }

    func send(_ json: [String: Any]) {
        guard let data = try? JSONSerialization.data(withJSONObject: json), let text = String(data: data, encoding: .utf8) else { return }
        task.send(.string(text)) { _ in }
    }

    func close() {
        send(LiveCodec.close)
        task.cancel(with: .normalClosure, reason: nil)
        out.finish()
    }
}
