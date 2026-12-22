import Foundation
import XCTest
@testable import SnakeFlows
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// A helper that answers one connection by a script.
private final class Helper: @unchecked Sendable {
    let path = NSTemporaryDirectory() + "sf-\(UInt32.random(in: 0...UInt32.max))"
    private let fd: Int32

    init(_ serve: @escaping @Sendable (Int32) -> Void) {
        #if canImport(Darwin)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        #else
        fd = socket(AF_UNIX, Int32(SOCK_STREAM.rawValue), 0)
        #endif
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &addr.sun_path) { $0.copyBytes(from: Array(path.utf8)) }
        let rc = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { [fd] in bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        precondition(rc == 0 && listen(fd, 8) == 0)
        let listener = fd
        Thread.detachNewThread {
            while true {
                let c = accept(listener, nil, nil)
                if c < 0 { return }
                serve(c)
                close(c)
            }
        }
    }

    deinit {
        close(fd)
        unlink(path)
    }

    static func line(_ fd: Int32) -> String {
        var out = [UInt8]()
        var b: UInt8 = 0
        while read(fd, &b, 1) == 1, b != 10 { out.append(b) }
        return String(decoding: out, as: UTF8.self)
    }

    static func say(_ fd: Int32, _ s: String) { _ = write(fd, s, s.utf8.count) }
}

/// A program that sends `sends` and keeps what it gets.
private final class Program: ProgramSide, @unchecked Sendable {
    private let lock = NSLock()
    private var sends: [Data]
    private var _got = Data()
    private var _isOpen = false
    private var _ends: [FlowEnd?] = []
    var got: Data { lock.withLock { _got } }
    var isOpen: Bool { lock.withLock { _isOpen } }
    var ends: [FlowEnd?] { lock.withLock { _ends } }
    let ended = DispatchSemaphore(value: 0)
    var openError: Error?

    init(sends: [Data] = []) { self.sends = sends }

    func open(_ done: @escaping @Sendable (Error?) -> Void) {
        lock.withLock { _isOpen = true }
        DispatchQueue.global().async { done(self.openError) }
    }
    func read(_ done: @escaping @Sendable (Data?, Error?) -> Void) {
        let next = lock.withLock { sends.isEmpty ? Data() : sends.removeFirst() }
        DispatchQueue.global().async { done(next, nil) }
    }
    func write(_ data: Data, _ done: @escaping @Sendable (Error?) -> Void) {
        lock.withLock { _got.append(data) }
        DispatchQueue.global().async { done(nil) }
    }
    func closeRead(_ why: FlowEnd?) { note(why) }
    func closeWrite(_ why: FlowEnd?) { note(why) }
    private func note(_ why: FlowEnd?) {
        let n = lock.withLock { _ends.append(why); return _ends.count }
        if n == 2 { ended.signal() }
    }
}

final class SnakeFlowsTests: XCTestCase {
    private let q = FlowSocket.Question(pid: 7, host: "a.example", dst: "192.0.2.1:443")

    private func taken(_ a: FlowSocket.Answer, file: StaticString = #filePath, line: UInt = #line) throws -> FlowStream {
        guard case .take(let s) = a else {
            XCTFail("\(a)", file: file, line: line)
            throw CancellationError()
        }
        return s
    }

    private func carry(_ s: FlowStream, _ p: Program, file: StaticString = #filePath, line: UInt = #line) {
        FlowCarrier(s, program: p).start()
        XCTAssertEqual(p.ended.wait(timeout: .now() + 20), .success, "did not end", file: file, line: line)
    }

    func testPassedWithoutAHelper() {
        guard case .pass = FlowSocket(path: "/nonexistent/x").ask(q) else { return XCTFail() }
        let h = Helper { fd in
            XCTAssertEqual(Set(Helper.line(fd).dropFirst().dropLast().split(separator: ",")),
                           [#""v":1"#, #""pid":7"#, #""host":"a.example""#, #""dst":"192.0.2.1:443""#])
            Helper.say(fd, "{\"do\":\"pass\"}\n")
        }
        guard case .pass = FlowSocket(path: h.path).ask(q) else { return XCTFail() }
    }

    func testLate() {
        let h = Helper { _ in sleep(1) }
        guard case .late = FlowSocket(path: h.path, patience: 0.1).ask(q) else { return XCTFail() }
    }

    func testRefused() throws {
        // In one piece with "take", and after it.
        for wait in [false, true] {
            let h = Helper { fd in
                _ = Helper.line(fd)
                if wait {
                    Helper.say(fd, "{\"do\":\"take\"}\n")
                    usleep(20000)
                    Helper.say(fd, "{\"do\":\"refuse\"}\n")
                } else {
                    Helper.say(fd, "{\"do\":\"take\"}\n{\"do\":\"refuse\"}\n")
                }
            }
            let p = Program()
            carry(try taken(FlowSocket(path: h.path).ask(q)), p)
            XCTAssertFalse(p.isOpen)
            XCTAssertEqual(p.ends, [.refused, .refused])
        }
    }

    func testHelperGoneBeforeItSaid() throws {
        let h = Helper { fd in
            _ = Helper.line(fd)
            Helper.say(fd, "{\"do\":\"take\"}\n")
        }
        let p = Program()
        carry(try taken(FlowSocket(path: h.path).ask(q)), p)
        XCTAssertEqual(p.ends, [.refused, .refused])
    }

    /// Both ways at once, more than any buffer holds, and each end
    /// reaches the other side.
    func testCarries() throws {
        let part = Data((0..<100_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        let h = Helper { fd in
            _ = Helper.line(fd)
            Helper.say(fd, "{\"do\":\"take\"}\n{\"do\":\"open\"}\n")
            XCTAssertEqual(Helper.line(fd), #"{"do":"opened"}"#)
            var chunk = [UInt8](repeating: 0, count: 5000)
            while true { // echo, until the program's end
                let n = read(fd, &chunk, chunk.count)
                if n <= 0 { break }
                var sent = 0
                while sent < n {
                    let m = chunk.withUnsafeBytes { write(fd, $0.baseAddress! + sent, n - sent) }
                    if m <= 0 { return XCTFail("write") }
                    sent += m
                }
            }
            Helper.say(fd, "bye")
        }
        let p = Program(sends: Array(repeating: part, count: 30))
        carry(try taken(FlowSocket(path: h.path).ask(q)), p)
        XCTAssertEqual(p.ends, [nil, nil])
        XCTAssertEqual(p.got.count, 3_000_003)
        XCTAssertEqual(p.got.prefix(100_000), part)
        XCTAssertEqual(p.got.suffix(3), Data("bye".utf8))
    }

    func testProgramGone() throws {
        let h = Helper { fd in
            _ = Helper.line(fd)
            Helper.say(fd, "{\"do\":\"take\"}\n{\"do\":\"open\"}\n")
            XCTAssertEqual(Helper.line(fd), "") // closed, not opened
        }
        let p = Program()
        p.openError = CancellationError()
        carry(try taken(FlowSocket(path: h.path).ask(q)), p)
        XCTAssertEqual(p.ends, [.aborted, .aborted])
    }

    /// Nothing is left behind.
    func testClosesItsSockets() throws {
        func count() -> Int { (0..<1024).filter { fcntl($0, F_GETFD) >= 0 }.count }
        let h = Helper { fd in
            _ = Helper.line(fd)
            Helper.say(fd, "{\"do\":\"take\"}\n{\"do\":\"refuse\"}\n")
        }
        let before = count()
        for _ in 0..<50 { carry(try taken(FlowSocket(path: h.path).ask(q)), Program()) }
        for _ in 0..<100 where count() > before + 2 { usleep(20000) }
        XCTAssertLessThanOrEqual(count(), before + 2)
    }
}
