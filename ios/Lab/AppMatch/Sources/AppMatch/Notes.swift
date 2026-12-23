import Foundation

public enum Proto {
    public static let tcp: UInt8 = 6
    public static let udp: UInt8 = 17
}

/// Nanoseconds of a clock that every process of the device shares and
/// nobody sets, so times of the filter, the tunnel and the app compare.
public func labNow() -> UInt64 {
    var t = timespec()
    clock_gettime(CLOCK_MONOTONIC_RAW, &t)
    return UInt64(t.tv_sec) * 1_000_000_000 + UInt64(t.tv_nsec)
}

/// One connection as the filter saw it, written by the filter's helper.
public struct AppNote: Codable, Equatable, Sendable {
    public enum Stage: String, Codable, Sendable {
        /// The filter reported it and let it go on.
        case report
        /// The connection waited for the helper.
        case asked
        /// Written by the test app about its own connection: the truth
        /// to compare the matching with.
        case truth
    }

    public var time: UInt64
    public var stage: Stage
    /// The filter's name for the app, as the system gave it ("" = none).
    public var app: String
    /// A web page load the system describes by its address, not a socket.
    public var browser: Bool
    /// 0 when the filter was not told.
    public var proto: UInt8
    public var host: String?
    public var ip: String?
    public var port: UInt16?
    public var localPort: UInt16?

    public init(time: UInt64, stage: Stage, app: String, browser: Bool = false, proto: UInt8 = 0,
                host: String? = nil, ip: String? = nil, port: UInt16? = nil, localPort: UInt16? = nil) {
        self.time = time
        self.stage = stage
        self.app = app
        self.browser = browser
        self.proto = proto
        self.host = host.map(Self.name)
        self.ip = ip
        self.port = port == 0 ? nil : port
        self.localPort = localPort == 0 ? nil : localPort
    }

    /// Names compare in lower case and without the root's dot.
    static func name(_ s: String) -> String {
        let l = s.lowercased()
        return l.hasSuffix(".") ? String(l.dropLast()) : l
    }
}

/// One connection as the tunnel saw it, with what it could tell.
public struct Seen: Codable, Equatable, Sendable {
    public var proto: UInt8
    public var localPort: UInt16
    public var ip: String
    public var port: UInt16
    /// The first packet, and the first one that carries data.
    public var firstPacket: UInt64
    public var firstData: UInt64?

    /// By address and port only: the app of the first note that fitted,
    /// and when the tunnel had it.
    public var guess: String?
    public var guessAt: UInt64?
    /// Every app whose notes fitted by address and port.
    public var candidates: [String] = []
    /// By the connection's own local port, which no other has.
    public var exact: String?
    public var exactAt: UInt64?
    /// What the test app said about its own connection.
    public var truth: String?
}

/// A text file several processes add lines to: each line is one write
/// at the end of the file.
public final class LineLog: @unchecked Sendable {
    private let fd: Int32
    private let encoder = JSONEncoder()
    private let lock = NSLock()

    public init?(_ url: URL) {
        fd = open(url.path, O_WRONLY | O_APPEND | O_CREAT, 0o644)
        if fd < 0 { return nil }
    }

    deinit { close(fd) }

    @discardableResult
    public func add<T: Encodable>(_ value: T) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard var line = try? encoder.encode(value) else { return false }
        line.append(10)
        return line.withUnsafeBytes { write(fd, $0.baseAddress, $0.count) } == line.count
    }
}

/// Reads the lines added to a file since the last call.
public final class LineReader {
    public let fd: Int32
    private var rest = Data()

    public init?(_ url: URL) {
        fd = open(url.path, O_RDONLY | O_CREAT, 0o644)
        if fd < 0 { return nil }
    }

    deinit { close(fd) }

    public func more<T: Decodable>(_ type: T.Type) -> [T] {
        var buffer = [UInt8](repeating: 0, count: 32 << 10)
        while true {
            let n = read(fd, &buffer, buffer.count)
            if n <= 0 { break }
            rest.append(contentsOf: buffer[0..<n])
        }
        guard let end = rest.lastIndex(of: 10) else { return [] }
        let whole = rest[rest.startIndex..<end]
        rest = Data(rest[(end + 1)...])
        let decoder = JSONDecoder()
        return whole.split(separator: 10).compactMap { try? decoder.decode(T.self, from: Data($0)) }
    }
}
