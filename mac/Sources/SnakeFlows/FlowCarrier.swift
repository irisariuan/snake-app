import Foundation
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

/// Why a connection ended, when it did not end by itself.
public enum FlowEnd: Equatable, Sendable {
    /// The helper refused it, or could not reach the far side.
    case refused
    case aborted
}

/// The program's side of a connection (NEAppProxyTCPFlow in the
/// extension). Completions may come on any thread.
public protocol ProgramSide: AnyObject {
    /// Answers the program: it is connected.
    func open(_ done: @escaping @Sendable (Error?) -> Void)
    /// Empty: the program sends nothing more.
    func read(_ done: @escaping @Sendable (Data?, Error?) -> Void)
    /// done: there is room for more.
    func write(_ data: Data, _ done: @escaping @Sendable (Error?) -> Void)
    /// Nothing more is read from the program.
    func closeRead(_ why: FlowEnd?)
    /// Nothing more comes for the program.
    func closeWrite(_ why: FlowEnd?)
}

/// Carries one connection between a program and the helper. Each way
/// waits for the other side to have room, so a slow side holds no more
/// than one chunk here. It keeps itself until the connection ends.
public final class FlowCarrier: @unchecked Sendable {
    private let program: ProgramSide
    private let fd: Int32
    private let queue = DispatchQueue(label: "com.ariuan.snake.flow")
    private let reader: DispatchSourceRead
    private let writer: DispatchSourceWrite
    // What follows is used on the queue only.
    private var readerRuns = false
    private var writerRuns = false
    private var opened = false
    private var ended = false
    /// Read from the helper, before the program's data.
    private var early: Data
    /// From the program, not written yet.
    private var waiting = Data()
    private var upDone = false
    private var downDone = false
    private var me: FlowCarrier?

    public init(_ stream: FlowStream, program: ProgramSide) {
        self.program = program
        fd = stream.fd
        early = stream.early
        reader = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        writer = DispatchSource.makeWriteSource(fileDescriptor: fd, queue: queue)
    }

    /// Call it once.
    public func start() {
        queue.async { [self] in
            me = self
            let fd = self.fd
            // Closed when neither source uses it any more.
            let both = DispatchGroup()
            both.enter()
            both.enter()
            reader.setCancelHandler { both.leave() }
            writer.setCancelHandler { both.leave() }
            both.notify(queue: queue) { close(fd) }
            reader.setEventHandler { [weak self] in self?.readable() }
            writer.setEventHandler { [weak self] in self?.flush() }
            if !early.isEmpty { decided() }
            if !ended, !opened { listen(true) }
        }
    }

    private func listen(_ on: Bool) {
        guard on != readerRuns, !ended else { return }
        readerRuns = on
        if on { reader.resume() } else { reader.suspend() }
    }

    private func awaitRoom(_ on: Bool) {
        guard on != writerRuns, !ended else { return }
        writerRuns = on
        if on { writer.resume() } else { writer.suspend() }
    }

    /// Something, or the end, came from the helper.
    private func readable() {
        guard !ended, !downDone else { return }
        // Not kept: most connections are idle most of the time.
        var got = Data()
        let n = withUnsafeTemporaryAllocation(byteCount: 64 << 10, alignment: 16) { room in
            let n = read(fd, room.baseAddress!, room.count)
            if n > 0 { got = Data(room[0..<n]) }
            return n
        }
        if n < 0 {
            if errno != EAGAIN && errno != EINTR { return end(opened ? .aborted : .refused) }
            return listen(true)
        }
        guard opened else {
            early.append(got)
            if n == 0 || early.count > 4096 { return end(.refused) }
            return decided()
        }
        listen(false)
        if n == 0 {
            program.closeWrite(nil)
            downDone = true
            return finishIfDone()
        }
        program.write(got) { error in
            self.queue.async {
                // Often there is more already.
                if error != nil { self.end(.aborted) } else { self.readable() }
            }
        }
    }

    /// The helper's word on the connection: open or refuse.
    private func decided() {
        guard let said = FlowSocket.takeLine(&early) else { return }
        guard said == "open" else { return end(.refused) }
        listen(false)
        opened = true
        program.open { error in
            self.queue.async {
                guard !self.ended else { return }
                if error != nil { return self.end(.aborted) }
                self.waiting = Data("{\"do\":\"opened\"}\n".utf8)
                self.listen(true)
                self.flush()
            }
        }
    }

    private func readProgram() {
        program.read { data, error in
            self.queue.async {
                guard !self.ended else { return }
                if error != nil { return self.end(.aborted) }
                guard let data, !data.isEmpty else {
                    shutdown(self.fd, Int32(SHUT_WR))
                    self.program.closeRead(nil)
                    self.upDone = true
                    return self.finishIfDone()
                }
                self.waiting = data
                self.flush()
            }
        }
    }

    /// Writes what waits; then the program may send more.
    private func flush() {
        guard !ended, !waiting.isEmpty else { return }
        while !waiting.isEmpty {
            let n = waiting.withUnsafeBytes { Self.put(fd, $0) }
            if n < 0 {
                if errno == EINTR { continue }
                if errno == EAGAIN { return awaitRoom(true) }
                return end(.aborted)
            }
            waiting = n == waiting.count ? Data() : waiting.dropFirst(n)
        }
        awaitRoom(false)
        readProgram()
    }

    private static func put(_ fd: Int32, _ b: UnsafeRawBufferPointer) -> Int {
        #if canImport(Darwin)
        return write(fd, b.baseAddress!, b.count) // SO_NOSIGPIPE is set
        #else
        return send(fd, b.baseAddress!, b.count, Int32(MSG_NOSIGNAL))
        #endif
    }

    private func finishIfDone() {
        if upDone && downDone { end(nil) }
    }

    private func end(_ why: FlowEnd?) {
        guard !ended else { return }
        ended = true
        if !upDone { program.closeRead(why) }
        if !downDone { program.closeWrite(why) }
        reader.cancel()
        writer.cancel()
        // A suspended source does not get to its cancel handler.
        if !readerRuns { reader.resume() }
        if !writerRuns { writer.resume() }
        waiting = Data()
        me = nil
    }
}
