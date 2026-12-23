import Foundation
import Testing
@testable import SnakeMobile

/// The file core, with a switch that makes it refuse everything.
private final class Core: CoreTransport, @unchecked Sendable {
    let file: FileCore
    var down = false
    var asked = 0

    init(_ directory: URL) { file = FileCore(directory: directory) }

    func call(_ request: CoreRequest, timeout: Int) async throws -> CoreReply {
        if down {
            asked += 1
            return .failure(503, "down")
        }
        return try await file.call(request, timeout: timeout)
    }
}

@MainActor
@Suite struct FocusFollowerTests {
    let directory: URL
    private let core: Core

    init() async throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("focus-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        core = Core(directory)
        var c = ClientConfig()
        c.profiles = [Profile(id: 1, name: "Everyday"), Profile(id: 2, name: "Work")]
        c.profilePick = 1
        c.profileSwitches = true
        _ = try await TransportHelper(transport: core).setConfig(c)
    }

    private func follower() -> FocusFollower {
        let f = FocusFollower(core: core, directory: directory) { _ in }
        f.pauses = [0.01]
        return f
    }

    private func pick() async throws -> Int? { try await TransportHelper(transport: core).config().profilePick }

    /// Leaves a wish as the filter's extension does, without the notice.
    private func leave(_ profile: String?) throws {
        try JSONEncoder().encode(FocusWish(profile: profile)).write(to: FocusWish.file(directory), options: .atomic)
    }

    @Test func runsTheProfileAndGoesBack() async throws {
        let f = follower()
        f.check()
        await f.settled()
        #expect(try await pick() == 1)
        try leave("2/Work")
        f.check()
        await f.settled()
        #expect(try await pick() == 2)
        // The VPN was started again meanwhile.
        try leave(nil)
        let next = follower()
        next.check()
        await next.settled()
        #expect(try await pick() == 1)
    }

    @Test func aWishIsCarriedOutOnce() async throws {
        try leave("2/Work")
        let f = follower()
        f.check()
        await f.settled()
        // Picked by hand during the Focus.
        var c = try await TransportHelper(transport: core).config()
        c.profilePick = 1
        _ = try await TransportHelper(transport: core).setConfig(c)
        let next = follower()
        next.check()
        await next.settled()
        #expect(try await pick() == 1)
    }

    @Test func triesAgain() async throws {
        core.down = true
        try leave("2/Work")
        let f = follower()
        f.check()
        await f.settled()
        core.down = false
        #expect(try await pick() == 1)
        f.check()
        await f.settled()
        #expect(try await pick() == 2)
    }

    @Test func aNewWishDoesNotWaitForAPause() async throws {
        let f = follower()
        f.pauses = [600]
        core.down = true
        try leave("1/Everyday")
        f.check()
        // Until it waits.
        while core.asked == 0 { await Task.yield() }
        try? await Task.sleep(for: .milliseconds(50))
        core.down = false
        try leave("2/Work")
        f.check()
        await f.settled()
        #expect(try await pick() == 2)
    }

    @Test func aProfileThatIsGoneIsGivenUp() async throws {
        let f = follower()
        f.pauses = [600]
        try leave("3/Gone")
        f.check()
        await f.settled()
        #expect(try await pick() == 1)
        try leave(nil)
        f.check()
        await f.settled()
        #expect(try await pick() == 1)
    }

    @Test func stopsDuringAPause() async throws {
        let f = follower()
        f.pauses = [600]
        core.down = true
        try leave("2/Work")
        f.check()
        while f.pause == nil { await Task.yield() }
        f.stop()
        core.down = false
        await f.settled()
        f.check()
        await f.settled()
        #expect(try await pick() == 1)
    }

    @Test func stopsWhileTheCoreIsAsked() async throws {
        let f = follower()
        f.pauses = [600]
        core.down = true
        try leave("2/Work")
        f.check()
        while core.asked == 0 { await Task.yield() }
        f.stop()
        core.down = false
        await f.settled()
        f.check()
        await f.settled()
        #expect(try await pick() == 1)
    }

    @Test func offersTheSavedProfiles() throws {
        #expect(try SavedProfiles.references(in: directory) == ["1/Everyday", "2/Work"])
    }
}
