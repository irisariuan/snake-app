import Foundation
import Network
import NetworkExtension
import OSLog
import SnakeFlows

/// Apple's way into the connections of this Mac's programs: the system
/// asks here about every TCP connection, and the helper decides.
///
/// It works beside the helper's virtual interface. "Returning NO from
/// handleNewFlow(_:) … causes the flow to proceed to communicate directly
/// with the flow's ultimate destination" (NETransparentProxyProvider),
/// which is through that interface while Snake routes. So nothing is lost
/// when this extension leaves a connection alone, or is not there.
final class TransparentProxy: NETransparentProxyProvider {
    private let log = Logger(subsystem: "com.ariuan.snake.proxy", category: "proxy")
    private let helper = FlowSocket()
    private let lock = NSLock()
    /// The helper did not answer in time: it is not asked until then, as
    /// every connection of the Mac waits for it.
    private var restUntil = Date.distantPast

    override func startProxy(options: [String: Any]? = nil, completionHandler: @escaping @Sendable (Error?) -> Void) {
        let settings = NETransparentProxyNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        settings.includedNetworkRules = [
            NENetworkRule(remoteNetworkEndpoint: nil, remotePrefix: 0, localNetworkEndpoint: nil, localPrefix: 0,
                          protocol: .TCP, direction: .outbound),
        ]
        setTunnelNetworkSettings(settings) { [log] error in
            if let error { log.error("the rules were refused: \(error.localizedDescription, privacy: .public)") }
            completionHandler(error)
        }
    }

    override func stopProxy(with reason: NEProviderStopReason, completionHandler: @escaping @Sendable () -> Void) {
        completionHandler()
    }

    override func handleNewFlow(_ flow: NEAppProxyFlow) -> Bool {
        // A program that chose an interface itself keeps it: the virtual
        // interface does not get such a connection either.
        guard let tcp = flow as? NEAppProxyTCPFlow, !flow.isBound,
              let dst = Self.address(tcp.remoteFlowEndpoint),
              let pid = Self.pid(flow.metaData.sourceAppAuditToken),
              !resting else { return false }
        switch helper.ask(.init(pid: pid, host: flow.remoteHostname, dst: dst)) {
        case .pass:
            return false
        case .late:
            log.error("the helper did not answer; connections go through its virtual interface for a while")
            lock.withLock { restUntil = Date().addingTimeInterval(10) }
            return false
        case .take(let stream):
            FlowCarrier(stream, program: ProgramFlow(tcp)).start()
            return true
        }
    }

    private var resting: Bool { lock.withLock { Date() < restUntil } }

    /// "192.0.2.1:443" or "[2001:db8::1]:443"; nil for a name.
    private static func address(_ endpoint: Network.NWEndpoint) -> String? {
        guard case .hostPort(let host, let port) = endpoint else { return nil }
        switch host {
        case .ipv4(let a): return "\(a):\(port.rawValue)"
        case .ipv6(let a): return "[\(a)]:\(port.rawValue)"
        default: return nil
        }
    }

    private static func pid(_ token: Data?) -> pid_t? {
        guard let token, token.count == MemoryLayout<audit_token_t>.size else { return nil }
        let pid = audit_token_to_pid(token.withUnsafeBytes { $0.loadUnaligned(as: audit_token_t.self) })
        return pid > 0 ? pid : nil
    }
}

/// The program's side of a connection, as the system hands it over.
private final class ProgramFlow: ProgramSide {
    private let flow: NEAppProxyTCPFlow

    init(_ flow: NEAppProxyTCPFlow) { self.flow = flow }

    func open(_ done: @escaping @Sendable (Error?) -> Void) {
        flow.open(withLocalFlowEndpoint: nil, completionHandler: done)
    }

    func read(_ done: @escaping @Sendable (Data?, Error?) -> Void) {
        flow.readData(completionHandler: done)
    }

    func write(_ data: Data, _ done: @escaping @Sendable (Error?) -> Void) {
        flow.write(data, withCompletionHandler: done)
    }

    func closeRead(_ why: FlowEnd?) { flow.closeReadWithError(Self.error(why)) }
    func closeWrite(_ why: FlowEnd?) { flow.closeWriteWithError(Self.error(why)) }

    private static func error(_ why: FlowEnd?) -> Error? {
        switch why {
        case nil: return nil
        case .refused: return NEAppProxyFlowError(.refused)
        case .aborted: return NEAppProxyFlowError(.aborted)
        }
    }
}
