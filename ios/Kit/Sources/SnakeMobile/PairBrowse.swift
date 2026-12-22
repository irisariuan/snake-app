import Foundation
import Network
import SnakeKit
import dnssd

// Finding snakey servers that wait for a device (pairing by matching
// icons) on the iPhone. The core finds them with its own Multicast DNS
// query on the Mac, but iOS lets an app send multicast only with
// Apple's multicast entitlement (TN3179, "Multicast operations"), and
// the core in the tunnel extension has no say in that. Bonjour through
// the system does the same job without it: the app lists the service
// type in NSBonjourServices and explains itself in
// NSLocalNetworkUsageDescription (TN3179, "Bonjour operations").
//
// Resolving goes through dnssd (DNSServiceResolve, then
// DNSServiceGetAddrInfo) rather than by opening a connection to the
// service: a waiting server takes the first connection as the device
// that pairs, so a probe would use up its one chance.

public enum PairBrowse {
    /// The service type a waiting server announces (snakey-protocol
    /// snakey/pair ServiceType).
    public static let serviceType = "_snakey-pair._tcp"

    public enum Failure: Error, LocalizedError {
        case localNetworkDenied
        case failed(String)

        public var errorDescription: String? {
            switch self {
            case .localNetworkDenied:
                return tr("Snake may not look on this network. Allow Local Network for Snake in Settings > Apps > Snake, or enter the server’s address.")
            case .failed(let why):
                return why
            }
        }
    }

    /// And a computer that waits for a device to manage it.
    public static let controlServiceType = "_snake-control._tcp"

    /// The servers that answer within wait, each with an IPv4 address and
    /// port the core can connect to.
    public static func find(_ type: String = serviceType, wait: Duration = .seconds(2)) async throws -> [PairServer] {
        let services = try await browse(type, wait: wait)
        var out: [PairServer] = []
        for s in services {
            if let addr = await resolve(s, timeout: 3), !out.contains(where: { $0.addr == addr }) {
                out.append(PairServer(name: s.name, addr: addr))
            }
        }
        return out
    }

    struct Service: Hashable {
        var name: String
        var type: String
        var domain: String
        var interfaceIndex: UInt32
    }

    static func browse(_ type: String, wait: Duration) async throws -> [Service] {
        let queue = DispatchQueue(label: "snake.pair.browse")
        let browser = NWBrowser(for: .bonjour(type: type, domain: nil), using: NWParameters())
        let box = Box<[Service]>([])
        let denied = Box<Bool>(false)
        browser.browseResultsChangedHandler = { results, _ in
            var list: [Service] = []
            for r in results {
                if case let .service(name, type, domain, interface) = r.endpoint {
                    list.append(Service(name: name, type: type, domain: domain, interfaceIndex: UInt32(interface?.index ?? 0)))
                }
            }
            box.value = list
        }
        browser.stateUpdateHandler = { state in
            // TN3179: a refused local network operation shows as waiting
            // with kDNSServiceErr_PolicyDenied.
            if case .waiting(let error) = state, case .dns(let code) = error, code == DNSServiceErrorType(kDNSServiceErr_PolicyDenied) {
                denied.value = true
            }
        }
        browser.start(queue: queue)
        try? await Task.sleep(for: wait)
        browser.cancel()
        return try queue.sync {
            if box.value.isEmpty && denied.value { throw Failure.localNetworkDenied }
            return box.value
        }
    }

    /// host:port of a service, or nil when it does not resolve in time.
    static func resolve(_ s: Service, timeout: Double) async -> String? {
        let queue = DispatchQueue(label: "snake.pair.resolve")
        let job = Resolve(queue: queue)
        return await withCheckedContinuation { (done: CheckedContinuation<String?, Never>) in
            queue.async {
                job.start(s) { done.resume(returning: $0) }
                queue.asyncAfter(deadline: .now() + timeout) { job.finish(nil) }
            }
        }
    }

    final class Box<T>: @unchecked Sendable {
        var value: T
        init(_ value: T) { self.value = value }
    }

    /// One resolve: service -> host name and port -> IPv4 address. All of
    /// it runs on queue.
    final class Resolve: @unchecked Sendable {
        let queue: DispatchQueue
        var ref: DNSServiceRef?
        var port: UInt16 = 0
        var interfaceIndex: UInt32 = 0
        var reply: ((String?) -> Void)?

        init(queue: DispatchQueue) { self.queue = queue }

        func start(_ s: Service, reply: @escaping (String?) -> Void) {
            self.reply = reply
            interfaceIndex = s.interfaceIndex
            let me = Unmanaged.passRetained(self).toOpaque()
            let err = DNSServiceResolve(&ref, 0, s.interfaceIndex, s.name, s.type, s.domain, { _, _, _, err, _, host, port, _, _, ctx in
                guard let ctx else { return }
                let job = Unmanaged<Resolve>.fromOpaque(ctx).takeUnretainedValue()
                guard Int(err) == kDNSServiceErr_NoError, let host else { return job.finish(nil) }
                job.port = UInt16(bigEndian: port)
                job.lookUp(String(cString: host))
            }, me)
            if Int(err) != kDNSServiceErr_NoError || ref == nil {
                Unmanaged<Resolve>.fromOpaque(me).release()
                return finish(nil)
            }
            DNSServiceSetDispatchQueue(ref, queue)
        }

        func lookUp(_ host: String) {
            stop()
            let me = Unmanaged.passRetained(self).toOpaque()
            let err = DNSServiceGetAddrInfo(&ref, 0, interfaceIndex, DNSServiceProtocol(kDNSServiceProtocol_IPv4), host, { _, flags, _, err, _, addr, _, ctx in
                guard let ctx else { return }
                let job = Unmanaged<Resolve>.fromOpaque(ctx).takeUnretainedValue()
                guard Int(err) == kDNSServiceErr_NoError else { return job.finish(nil) }
                // Only an address being added, not one going away.
                guard flags & DNSServiceFlags(kDNSServiceFlagsAdd) != 0,
                      let addr, addr.pointee.sa_family == sa_family_t(AF_INET) else { return }
                let text = addr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { sin -> String? in
                    var a = sin.pointee.sin_addr
                    var buf = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
                    guard inet_ntop(AF_INET, &a, &buf, socklen_t(buf.count)) != nil else { return nil }
                    return String(cString: buf)
                }
                job.finish(text.map { "\($0):\(job.port)" })
            }, me)
            if Int(err) != kDNSServiceErr_NoError || ref == nil {
                Unmanaged<Resolve>.fromOpaque(me).release()
                return finish(nil)
            }
            DNSServiceSetDispatchQueue(ref, queue)
        }

        private func stop() {
            if let ref {
                DNSServiceRefDeallocate(ref)
                self.ref = nil
                // The retain taken for this ref's callbacks.
                Unmanaged.passUnretained(self).release()
            }
        }

        func finish(_ result: String?) {
            stop()
            guard let reply else { return }
            self.reply = nil
            reply(result)
        }
    }
}
