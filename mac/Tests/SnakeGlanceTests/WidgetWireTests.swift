#if canImport(Darwin)
import Foundation
import Testing
@testable import SnakeGlance

/// The way from a Mac widget's button to the app.
struct WidgetWireTests {
    /// Short, because a socket's path may have only about 100 letters.
    private func folder() throws -> URL {
        let url = URL(fileURLWithPath: "/tmp/sw-\(UUID().uuidString.prefix(8))")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private actor Got {
        var all: [WidgetCommand] = []
        func add(_ c: WidgetCommand) { all.append(c) }
    }

    @Test func commandsArriveAndReasonsComeBack() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(!WidgetWire.answers(in: folder))
        let got = Got()
        let listener = try #require(WidgetListener(folder: folder) { c, _ in
            await got.add(c)
            if c == .turnOn { throw WidgetProblem("because") }
        })
        #expect(WidgetWire.answers(in: folder))
        try WidgetWire.send(.policy(reference: "1/Work", on: false), in: folder)
        try WidgetWire.send(.profile(reference: nil), in: folder)
        #expect(throws: WidgetProblem("because")) { try WidgetWire.send(.turnOn, in: folder) }
        #expect(await got.all == [.policy(reference: "1/Work", on: false), .profile(reference: nil), .turnOn])
        withExtendedLifetime(listener) {}
    }

    @Test func aNewRunTakesTheSocketOver() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = WidgetListener(folder: folder) { _, _ in throw WidgetProblem("old") }
        let second = WidgetListener(folder: folder) { _, _ in }
        try WidgetWire.send(.resume, in: folder)
        // The first one's end leaves the second's socket alone.
        first?.stop()
        #expect(WidgetWire.answers(in: folder))
        second?.stop()
        #expect(!WidgetWire.answers(in: folder))
        withExtendedLifetime((first, second)) {}
    }
}
#endif
