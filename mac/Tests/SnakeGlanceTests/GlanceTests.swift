import Foundation
import Testing
@testable import SnakeGlance

private let now = Date(timeIntervalSince1970: 1_800_000_000)

private func glance(on: Bool = true, pause: Glance.Pause? = nil) -> Glance {
    var g = Glance(on: on, taken: now)
    g.pause = pause
    return g
}

@Test func onOnlyWhileTheVPNRuns() {
    #expect(glance().state(at: now, running: true, checked: now) == .on)
    #expect(glance().state(at: now, running: false, checked: now) == .off)
    #expect(glance(on: false).state(at: now, running: true, checked: now) == .off)
    // Paused with the VPN gone is off, too.
    #expect(glance(pause: .init(until: nil)).state(at: now, running: false, checked: now) == .off)
}

@Test func anOldCopyIsNotTrusted() {
    let late = now + Glance.trusted + 1
    #expect(glance().state(at: late, running: nil, checked: late) == .unknown)
    // A running VPN does not say whether it is paused.
    #expect(glance().state(at: late, running: true, checked: late) == .unknown)
    #expect(glance(pause: .init(until: nil)).state(at: late, running: true, checked: late) == .unknown)
    // The widget looked long ago.
    #expect(glance().state(at: late, running: true, checked: now) == .unknown)
    #expect(glance(on: false).state(at: late, running: nil, checked: now) == .off)
}

@Test func aPauseEndsByItself() {
    let g = glance(pause: .init(until: now + 300))
    #expect(g.state(at: now, running: true, checked: now) == .paused(until: now + 300))
    #expect(g.state(at: now + 300, running: true, checked: now) == .on)
    #expect(g.changes(after: now) == [now + 300, now + Glance.trusted + 1])
    #expect(glance(pause: .init(until: nil)).state(at: now + 600, running: true, checked: now) == .paused(until: nil))
}

@Test func whatCountsAsAChange() {
    var a = glance(), b = glance()
    b.taken = now + 5
    #expect(a.same(as: b))
    a.tunnels = [.init(name: "Tokyo", state: .connected)]
    b.tunnels = [.init(name: "Tokyo", state: .problem)]
    #expect(!a.same(as: b))
    #expect(a.sameSwitches(as: b))
    b.policies = [.init(policy: .init(reference: "1", name: "Work"), on: true)]
    #expect(!a.sameSwitches(as: b))
}

@Test func theFileKeepsEverything() throws {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let file = GlanceFile(folder: folder)
    #expect(file.read() == nil)
    var g = glance(pause: .init(until: now + 60))
    g.profile = .init(reference: "p", name: "Home")
    g.profiles = [g.profile!]
    g.tunnels = [.init(name: "Tokyo", state: .connecting)]
    try file.write(g)
    #expect(file.read() == g)
    try Data("{".utf8).write(to: file.url)
    #expect(file.read() == nil)
}

@Test func aProfileIsFoundAfterARename() {
    var g = glance()
    let home = Glance.Named(reference: "7~u7/House", name: "House"), away = Glance.Named(reference: "8/Away~/x", name: "Away~/x")
    g.profiles = [home, away]
    #expect(g.profile(reference: "7~u7/Home") == home)
    #expect(g.profile(reference: "7/House") == home)
    #expect(g.profile(reference: "7/Home") == nil)
    #expect(g.profile(reference: "8/Away~/x") == away)
    #expect(Glance.Named.uid(in: "8/Away~/x") == nil)
}
