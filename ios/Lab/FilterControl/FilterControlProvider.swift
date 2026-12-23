import AppMatch
import Network
import NetworkExtension

/// The filter's helper: writes which app each connection belongs to
/// into the app group's folder, where the tunnel reads it. It allows
/// every connection, also when it cannot write.
final class FilterControlProvider: NEFilterControlProvider {
    private let log = Lab.notes.flatMap(LineLog.init)

    override func startFilter(completionHandler: @escaping (Error?) -> Void) { completionHandler(nil) }

    override func stopFilter(with reason: NEProviderStopReason, completionHandler: @escaping () -> Void) {
        completionHandler()
    }

    /// The connection waits until the completion handler is called.
    override func handleNewFlow(_ flow: NEFilterFlow, completionHandler: @escaping (NEFilterControlVerdict) -> Void) {
        write(flow, .asked)
        completionHandler(.allow(withUpdateRules: false))
    }

    /// The connection already went on.
    override func handle(_ report: NEFilterReport) {
        guard report.event == .newFlow, let flow = report.flow else { return }
        write(flow, .report)
    }

    private func write(_ flow: NEFilterFlow, _ stage: AppNote.Stage) {
        var note = AppNote(time: labNow(), stage: stage, app: flow.sourceAppIdentifier ?? "")
        if let socket = flow as? NEFilterSocketFlow {
            switch socket.socketType {
            case SOCK_STREAM: note.proto = Proto.tcp
            case SOCK_DGRAM: note.proto = Proto.udp
            default: break
            }
            let remote = Self.parts(socket.remoteFlowEndpoint)
            note = AppNote(time: note.time, stage: stage, app: note.app, proto: note.proto,
                           host: socket.remoteHostname ?? remote.host, ip: remote.ip, port: remote.port,
                           localPort: Self.parts(socket.localFlowEndpoint).port)
        } else {
            let url = flow.url
            note = AppNote(time: note.time, stage: stage, app: note.app, browser: true, host: url?.host(),
                           port: url?.port.flatMap { UInt16(exactly: $0) } ?? (url?.scheme == "http" ? 80 : 443))
        }
        log?.add(note)
    }

    private static func parts(_ endpoint: Network.NWEndpoint?) -> (host: String?, ip: String?, port: UInt16?) {
        guard case .hostPort(let host, let port)? = endpoint else { return (nil, nil, nil) }
        switch host {
        case .ipv4(let a): return (nil, addressText(a.rawValue), port.rawValue)
        case .ipv6(let a): return (nil, addressText(a.asIPv4?.rawValue ?? a.rawValue), port.rawValue)
        case .name(let name, _): return (name, nil, port.rawValue)
        @unknown default: return (nil, nil, port.rawValue)
        }
    }
}
