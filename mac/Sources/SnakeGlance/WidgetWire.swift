import Foundation

/// What a button of the Mac's widgets asks of the app.
public enum WidgetCommand: Codable, Equatable, Sendable {
    case turnOn
    /// Asks on screen whether to turn Snake off.
    case askOff
    case pause(minutes: Int)
    case resume
    case policy(reference: String, on: Bool)
    /// nil: automatically.
    case profile(reference: String?)
}

struct WidgetAnswer: Codable {
    /// nil: done.
    var problem: String?
}

public struct WidgetProblem: LocalizedError, Equatable {
    public let reason: String
    public init(_ reason: String) { self.reason = reason }
    public var errorDescription: String? { reason }
}

#if canImport(Darwin)
import Darwin

/// The way from the Mac's widgets to the app, and from Safari's extension
/// (BrowserLink) to the app or, on the iPhone, to the tunnel extension.
/// macOS runs a widget's button in the widget extension, which is sandboxed
/// and cannot reach Snake's helper. A unix socket in the app group's folder is open to
/// both (Apple: apps within a group can use "UNIX domain sockets", also
/// "between a sandboxed app and a nonsandboxed app").
/// https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.application-groups
///
/// One question and one answer in JSON per connection; each side ends
/// what it says by closing its half.
public enum WidgetWire {
    static let limit = 256 << 10
    /// The app's actions take up to 22 s (SnakeKit's Actions), and it
    /// asks the helper before and after.
    static let patience = 28

    static let widgets = "widgets.sock"

    /// Whether the app listens.
    public static func answers(in folder: URL) -> Bool { listens(in: folder, socket: widgets) }

    static func listens(in folder: URL, socket name: String) -> Bool {
        guard let fd = try? connect(folder.appendingPathComponent(name).path) else { return false }
        close(fd)
        return true
    }

    /// Blocks until the app has done it; throws a WidgetProblem with the
    /// app's reason.
    public static func send(_ command: WidgetCommand, in folder: URL) throws {
        let said = try exchange(try JSONEncoder().encode(command), in: folder, socket: widgets)
        guard let answer = try? JSONDecoder().decode(WidgetAnswer.self, from: said) else { throw POSIXError(.ETIMEDOUT) }
        if let problem = answer.problem { throw WidgetProblem(problem) }
    }

    /// Blocks until the other side has answered; empty: it did not.
    static func exchange(_ question: Data, in folder: URL, socket name: String, patience: Int = patience) throws -> Data {
        let fd = try connect(folder.appendingPathComponent(name).path, patience: patience)
        defer { close(fd) }
        write(question, to: fd)
        shutdown(fd, SHUT_WR)
        return read(from: fd)
    }

    static func connect(_ path: String, patience: Int = patience) throws -> Int32 {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw POSIXError(.EMFILE) }
        prepare(fd, seconds: patience)
        guard withAddress(path, { Darwin.connect(fd, $0, $1) }) == 0 else {
            close(fd)
            throw POSIXError(.ECONNREFUSED)
        }
        return fd
    }

    static func prepare(_ fd: Int32, seconds: Int) {
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
        var time = timeval(tv_sec: seconds, tv_usec: 0)
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
        setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &time, socklen_t(MemoryLayout<timeval>.size))
    }

    /// -1 also when the path is too long for a socket.
    static func withAddress(_ path: String, _ call: (UnsafePointer<sockaddr>, socklen_t) -> Int32) -> Int32 {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8)
        guard bytes.count < MemoryLayout.size(ofValue: address.sun_path) else { return -1 }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return withUnsafePointer(to: &address) { p in
            p.withMemoryRebound(to: sockaddr.self, capacity: 1) { call($0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
    }

    static func write(_ data: Data, to fd: Int32) {
        data.withUnsafeBytes { all in
            var sent = 0
            while sent < all.count {
                let n = Darwin.write(fd, all.baseAddress! + sent, all.count - sent)
                if n < 0, errno == EINTR { continue }
                guard n > 0 else { return }
                sent += n
            }
        }
    }

    /// Up to the other side's end; empty when it is too long.
    static func read(from fd: Int32) -> Data {
        var all = Data(), part = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = Darwin.read(fd, &part, part.count)
            if n < 0, errno == EINTR { continue }
            guard n > 0 else { return all }
            all.append(contentsOf: part[..<n])
            if all.count > limit { return Data() }
        }
    }
}

/// The app's side: answers the widgets' buttons while it runs.
public final class WidgetListener: Sendable {
    private let wire: WireListener

    /// nil when the socket cannot be made; the widgets then show no
    /// buttons that need it.
    /// - act: does it; what it throws is told to the widget. It also
    ///   gets the moment of the press.
    public init?(folder: URL, act: @escaping @Sendable (WidgetCommand, Date) async throws -> Void) {
        guard let wire = WireListener(folder: folder, socket: WidgetWire.widgets, answer: { said in
            guard let command = try? JSONDecoder().decode(WidgetCommand.self, from: said) else { return nil }
            let pressed = Date.now
            var answer = WidgetAnswer()
            do { try await act(command, pressed) } catch { answer.problem = error.localizedDescription }
            return try? JSONEncoder().encode(answer)
        }) else { return nil }
        self.wire = wire
    }

    /// Nobody can connect once this returns.
    public func stop() { wire.stop() }
}

/// Listens on a socket in an app group's folder, and answers each question.
public final class WireListener: @unchecked Sendable {
    private let source: DispatchSourceRead
    private let path: String
    /// Tells this run's socket from one that a later run put there.
    private let inode: ino_t?

    /// nil when the socket cannot be made.
    /// - answer: nil says nothing back.
    public init?(folder: URL, socket name: String, answer: @escaping @Sendable (Data) async -> Data?) {
        let path = folder.appendingPathComponent(name).path
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        // One left by an earlier run would be in the way.
        unlink(path)
        guard WidgetWire.withAddress(path, { bind(fd, $0, $1) }) == 0, chmod(path, 0o600) == 0, listen(fd, 8) == 0 else {
            close(fd)
            return nil
        }
        _ = fcntl(fd, F_SETFL, O_NONBLOCK)
        self.path = path
        inode = Self.inode(path)
        source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: .global(qos: .userInitiated))
        source.setEventHandler {
            let one = accept(fd, nil, nil)
            guard one >= 0 else { return }
            // Its own thread's work: a slow asker holds up nobody.
            DispatchQueue.global(qos: .userInitiated).async { Self.serve(one, answer) }
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit { source.cancel() }

    /// Nobody can connect once this returns.
    public func stop() {
        if let inode, Self.inode(path) == inode { unlink(path) }
        source.cancel()
    }

    private static func inode(_ path: String) -> ino_t? {
        var about = stat()
        return stat(path, &about) == 0 ? about.st_ino : nil
    }

    private static func serve(_ fd: Int32, _ answer: @escaping @Sendable (Data) async -> Data?) {
        // An accepted socket takes O_NONBLOCK over from the listener.
        _ = fcntl(fd, F_SETFL, 0)
        WidgetWire.prepare(fd, seconds: 5)
        var user = uid_t(), group = gid_t()
        // Only this person's own programs. A look whether somebody
        // listens (`answers`) says nothing and gets nothing.
        guard getpeereid(fd, &user, &group) == 0, user == getuid() else {
            close(fd)
            return
        }
        let said = WidgetWire.read(from: fd)
        guard !said.isEmpty else {
            close(fd)
            return
        }
        Task {
            if let data = await answer(said) { WidgetWire.write(data, to: fd) }
            close(fd)
        }
    }
}
#endif
