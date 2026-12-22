import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Asks the helper what to do with a connection (snake-core, package
/// flows, describes the messages). One stream on its socket is one
/// connection.
public struct FlowSocket {
    /// Made by the helper; only root may open it, and the extension runs
    /// as root.
    public static let defaultPath = "/var/run/snake-flows.sock"

    public struct Question: Equatable {
        public var pid: Int32
        public var host: String?
        public var dst: String

        public init(pid: Int32, host: String?, dst: String) {
            self.pid = pid
            self.host = host
            self.dst = dst
        }
    }

    public var path: String
    /// How long the answer may take.
    public var patience: TimeInterval

    public init(path: String = defaultPath, patience: TimeInterval = 1) {
        self.path = path
        self.patience = patience
    }

    private struct Message: Encodable {
        var v = 1
        var pid: Int32
        var host: String?
        var dst: String
    }

    public enum Answer {
        /// The system carries the connection on.
        case pass
        /// The helper takes it.
        case take(FlowStream)
        /// The helper runs but said nothing in time.
        case late
    }

    /// Waits for the answer, so it must be quick. Whatever goes wrong,
    /// the connection is passed: it then goes through the helper's
    /// virtual interface, under the same policies.
    public func ask(_ q: Question) -> Answer {
        guard let fd = Self.connect(path) else { return .pass }
        var keep = false
        defer { if !keep { close(fd) } }
        var tv = timeval()
        tv.tv_sec = Int(patience)
        tv.tv_usec = .init((patience - patience.rounded(.down)) * 1_000_000)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        guard var line = try? JSONEncoder().encode(Message(pid: q.pid, host: q.host, dst: q.dst)) else { return .pass }
        line.append(10)
        let sent = line.withUnsafeBytes { write(fd, $0.baseAddress!, $0.count) }
        guard sent == line.count else { return sent < 0 && errno == EAGAIN ? .late : .pass }
        var got = Data()
        var chunk = [UInt8](repeating: 0, count: 256)
        while true {
            let n = read(fd, &chunk, chunk.count)
            if n < 0, errno == EINTR { continue }
            if n < 0, errno == EAGAIN { return .late }
            guard n > 0 else { return .pass }
            got.append(contentsOf: chunk[0..<n])
            if let said = Self.takeLine(&got) {
                guard said == "take" else { return .pass }
                guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) == 0 else { return .pass }
                keep = true
                return .take(FlowStream(fd: fd, early: got))
            }
            if got.count > 4096 { return .pass }
        }
    }

    private struct Said: Decodable { var `do`: String }

    /// The first whole line of what came, as its "do"; it is removed.
    static func takeLine(_ data: inout Data) -> String? {
        guard let end = data.firstIndex(of: 10) else { return nil }
        let line = data[data.startIndex..<end]
        let said = (try? JSONDecoder().decode(Said.self, from: Data(line)))?.do ?? ""
        data = Data(data[(end + 1)...])
        return said
    }

    private static func connect(_ path: String) -> Int32? {
        #if canImport(Darwin)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        let fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        guard fd >= 0 else { return nil }
        _ = fcntl(fd, F_SETFD, FD_CLOEXEC)
        #if canImport(Darwin)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        #endif
        // The system's own size for these sockets is a few KB.
        var room: Int32 = 256 << 10
        setsockopt(fd, SOL_SOCKET, SO_SNDBUF, &room, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(fd, SOL_SOCKET, SO_RCVBUF, &room, socklen_t(MemoryLayout<Int32>.size))
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            close(fd)
            return nil
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: bytes) }
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                #if canImport(Darwin)
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                #else
                Glibc.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
                #endif
            }
        }
        guard rc == 0 else {
            close(fd)
            return nil
        }
        return fd
    }
}

/// The helper's end of a connection it took: a socket that does not
/// block, and what was already read from it.
public final class FlowStream {
    let fd: Int32
    var early: Data

    init(fd: Int32, early: Data) {
        self.fd = fd
        self.early = early
    }
}
