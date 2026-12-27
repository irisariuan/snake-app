import Foundation

/// Snake's extension in Safari. It hands its messages to the native
/// extension inside the app (browser/safari), which passes them on through
/// a socket in the app group: to the Mac app, or on the iPhone to the tunnel
/// extension. Each one ends in one call of the helper, POST /v1/browser
/// (snake-core's daemon/browser.go), and in no other. Chrome and Firefox
/// use the snake program instead (snake-core's internal/browserlink), with
/// the same messages.
public enum BrowserLink {
    static let socket = "browser.sock"
    /// An add waits until the tunnels are open, up to a save's time
    /// (HelperClient.saveTimeout).
    static let patience = 95
    public static let path = "/v1/browser"

    /// What pages loaded: it comes about every second and changes nothing.
    public static func isReport(_ question: Data) -> Bool {
        (try? JSONSerialization.jsonObject(with: question) as? [String: Any])?["do"] as? String == "report"
    }

    /// Why there is no view, as browser/src/popup.js tells them apart.
    public enum Trouble: String, Sendable {
        case helper, off, old, refused
    }

    /// {"code":"off","error":"…"}
    public static func failure(_ trouble: Trouble, _ reason: String = "") -> Data {
        (try? JSONSerialization.data(withJSONObject: ["code": trouble.rawValue, "error": reason])) ?? Data()
    }

    /// The helper's answer: {"view":{…}}, or why there is none.
    public static func answer(status: Int, body: Data) -> Data {
        switch status {
        case 200:
            guard let view = try? JSONSerialization.jsonObject(with: body),
                  let all = try? JSONSerialization.data(withJSONObject: ["view": view]) else { return failure(.refused) }
            return all
        case 503: return failure(.off)
        case 404: return failure(.old)
        default:
            let said = (try? JSONSerialization.jsonObject(with: body)) as? [String: Any]
            return failure(.refused, said?["error"] as? String ?? "")
        }
    }

    /// The question in a message {"id":1,"ask":{…}}, for the helper. Which
    /// browser asks is not for the extension's page to say: the helper takes
    /// a key in any case, so every spelling of "app" goes.
    static func question(_ message: Any?, app: String?) -> Data? {
        guard var ask = (message as? [String: Any])?["ask"] as? [String: Any] else { return nil }
        for key in ask.keys where key.lowercased() == "app" { ask[key] = nil }
        if let app { ask["app"] = app }
        guard JSONSerialization.isValidJSONObject(ask) else { return nil }
        return try? JSONSerialization.data(withJSONObject: ask)
    }

    #if canImport(Darwin)
    /// Answers a message of the extension's page. Blocks.
    /// - silent: what it means that nobody listens.
    public static func reply(to message: Any?, in folder: URL?, app: String?, silent: Trouble) -> [String: Any] {
        var said = failure(silent)
        if let question = question(message, app: app) {
            if let folder, let data = try? WidgetWire.exchange(question, in: folder, socket: socket, patience: patience) {
                // Somebody took the question, and may have done it.
                said = data.isEmpty ? failure(.refused) : data
            }
        } else {
            said = failure(.refused)
        }
        var reply = (try? JSONSerialization.jsonObject(with: said)) as? [String: Any] ?? ["code": Trouble.refused.rawValue]
        if let id = (message as? [String: Any])?["id"] { reply["id"] = id }
        return reply
    }

    /// The other side.
    public static func listen(in folder: URL, answer: @escaping @Sendable (Data) async -> Data) -> WireListener? {
        WireListener(folder: folder, socket: socket, answer: answer)
    }

    public static func answers(in folder: URL) -> Bool { WidgetWire.listens(in: folder, socket: socket) }
    #endif
}
