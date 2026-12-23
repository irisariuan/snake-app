import Darwin
import Foundation

public enum HelperError: Error, LocalizedError, Equatable {
    /// The socket cannot be opened: the helper is not installed or not running.
    case notRunning(String)
    /// The helper answered with an error of its own (a refused configuration, for example).
    case refused(String)
    /// The answer could not be read.
    case badReply(String)

    public var errorDescription: String? {
        switch self {
        case .notRunning(let why): return tr("The helper is not running (\(said(why))).")
        case .refused(let why): return said(why)
        case .badReply(let why): return tr("The helper's answer could not be read: \(why)")
        }
    }

    /// The helper refused because it does not route now. Asked of its own
    /// words: `localizedDescription` is in the person's language.
    public static func notRouting(_ error: Error) -> Bool {
        if case HelperError.refused(let why) = error { return why.contains("routing is stopped") }
        return false
    }

    /// The helper refused because its settings are not the ones the
    /// change was made from any more.
    public static func changedMeanwhile(_ error: Error) -> Bool {
        if case HelperError.refused(let why) = error { return why.contains("settings changed meanwhile") }
        return false
    }

    /// Whether a refusal says that the helper, or the core of a phone that
    /// asks one, does not know the call; one that is managed from here
    /// words it as something not allowed.
    public static func isOlder(_ why: String) -> Bool {
        why == tr("The helper answered \(404).") || why == tr("The core answered \(404).")
            || why == "this can only be done on the computer itself"
    }
}

struct HTTPReply {
    var status: Int
    var body: Data
}

/// One HTTP request over a unix socket. The request is HTTP/1.0, so the
/// helper answers and closes: the body is everything up to the end.
enum UnixHTTP {
    static let limit = 32 << 20

    static func request(socketPath: String, method: String, target: String, body: Data?,
                        timeout: Int = 15) throws -> HTTPReply {
        let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw HelperError.notRunning(errnoText()) }
        defer { Darwin.close(fd) }

        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var tv = timeval(tv_sec: timeout, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &tv, socklen_t(MemoryLayout<timeval>.size))

        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let path = Array(socketPath.utf8)
        guard path.count < MemoryLayout.size(ofValue: addr.sun_path) else {
            throw HelperError.notRunning("socket path too long")
        }
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: path) }
        let rc = withUnsafePointer(to: &addr) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard rc == 0 else { throw HelperError.notRunning(errnoText()) }

        var head = "\(method) \(target) HTTP/1.0\r\nHost: snake\r\nAccept: application/json\r\n"
        if let body {
            head += "Content-Type: application/json\r\nContent-Length: \(body.count)\r\n"
        }
        head += "\r\n"
        var out = Data(head.utf8)
        if let body { out.append(body) }
        try writeAll(fd, out)
        return try parse(readAll(fd))
    }

    static func parse(_ raw: Data) throws -> HTTPReply {
        guard let split = raw.range(of: Data("\r\n\r\n".utf8)) else {
            throw HelperError.badReply("no header")
        }
        let head = String(decoding: raw[raw.startIndex..<split.lowerBound], as: UTF8.self)
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard first.count >= 2, first[0].hasPrefix("HTTP/"), let status = Int(first[1]) else {
            throw HelperError.badReply("bad status line")
        }
        for line in lines.dropFirst() {
            let l = line.lowercased()
            if l.hasPrefix("transfer-encoding:"), l.contains("chunked") {
                throw HelperError.badReply("chunked answer")
            }
        }
        return HTTPReply(status: status, body: Data(raw[split.upperBound...]))
    }

    private static func writeAll(_ fd: Int32, _ data: Data) throws {
        try data.withUnsafeBytes { (buf: UnsafeRawBufferPointer) in
            var sent = 0
            while sent < buf.count {
                let n = Darwin.write(fd, buf.baseAddress! + sent, buf.count - sent)
                if n < 0 {
                    if errno == EINTR { continue }
                    throw HelperError.badReply(errnoText())
                }
                sent += n
            }
        }
    }

    private static func readAll(_ fd: Int32) throws -> Data {
        var all = Data()
        var chunk = [UInt8](repeating: 0, count: 64 << 10)
        while true {
            let n = chunk.withUnsafeMutableBytes { Darwin.read(fd, $0.baseAddress, $0.count) }
            if n < 0 {
                if errno == EINTR { continue }
                throw HelperError.badReply(errnoText())
            }
            if n == 0 { return all }
            all.append(contentsOf: chunk[0..<n])
            if all.count > limit { throw HelperError.badReply("answer too large") }
        }
    }

    private static func errnoText() -> String { String(cString: strerror(errno)) }
}
