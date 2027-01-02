import Foundation
import Testing

@testable import SnakeKit

@Suite struct OpenLists {
    /// Answers with what each reader makes of the text; nil: it refuses.
    private struct Reader: HelperAPI {
        var sites: RuleListImport?
        var tab: MITMListImport?

        func status() async throws -> HelperStatus { throw HelperError.refused("") }
        func config() async throws -> ClientConfig { ClientConfig() }
        func setConfig(_ config: ClientConfig) async throws -> HelperStatus { try await status() }
        func records() async throws -> [FlowRecord] { [] }
        func test(appPath: String, name: String, address: String) async throws -> Verdict { throw HelperError.refused("") }
        func checkHome() async throws -> HelperStatus { try await status() }
        func importSnakey(invite: String, deviceName: String) async throws -> SnakeyImport { throw HelperError.refused("") }
        func readList(_ text: String) async throws -> RuleListImport {
            guard let sites else { throw HelperError.refused("no rule list") }
            return sites
        }
        func interceptionCall(_ method: String, _ path: String, body: Data?) async throws -> Data {
            guard let tab, path == "/v1/mitm/lists/read" else { throw HelperError.refused("no MITM list") }
            return try JSONEncoder().encode(tab)
        }
    }

    private func sites(_ lines: [String], left: Int = 0) -> RuleListImport {
        var l = RuleList(name: "")
        l.domains = lines
        return RuleListImport(list: l, leftOutCount: left)
    }

    private func tab(_ lines: [String], left: Int = 0) -> MITMListImport {
        var got = MITMListImport(list: MITMList(name: "", lines: lines), mark: "m")
        got.leftOutCount = left
        return got
    }

    private let web = "https://lists.example/x"

    @Test func findsOutTheKind() async throws {
        func read(_ r: Reader, _ text: String = "x", mitm: Bool = true) async throws -> OpenList {
            try await r.readAnyList(text, name: "x", source: web, mitm: mitm)
        }
        // Sites are both: a list for the rules, as it was before.
        #expect(try await !read(Reader(sites: sites(["a.example"]), tab: tab(["a.example"]))).isMITM)
        #expect(try await !read(Reader(sites: sites(["a.example"], left: 2), tab: tab(["a.example"], left: 2))).isMITM)
        #expect(try await !read(Reader(sites: sites(["a.example"], left: 2))).isMITM)
        let mitm = try await read(Reader(sites: sites(["a.example"], left: 2), tab: tab(["a.example", "replace:a.example;text:a;to:b"])))
        #expect(mitm.isMITM && mitm.isNew)
        #expect(try await read(Reader(tab: tab(["script:x"]))).isMITM)
        // Not where MITM lists cannot be saved, nor for a text that says what it is.
        #expect(try await !read(Reader(sites: sites(["a.example"], left: 2), tab: tab(["a.example"])), mitm: false).isMITM)
        #expect(try await !read(Reader(sites: sites(["a.example"], left: 2), tab: tab(["a.example"])), "@rules 2.1\nx").isMITM)
        // Neither: why it is no rule list.
        await #expect(throws: HelperError.refused("no rule list")) { _ = try await read(Reader()) }
    }

    @Test func changesWithWhatWasTyped() throws {
        var l = OpenList(.rules(RuleListDraft(list: RuleList(name: ""))))
        #expect(l.change(name: "Ads", source: "", text: "a.example\n\n# x\nreplace:a.example;text:a;to:b") == nil)
        guard case .mitm(let m) = l.kind else { throw CocoaError(.featureUnsupported) }
        #expect(m.old == nil && m.list.name == "Ads" && m.list.lines == ["a.example", "# x", "replace:a.example;text:a;to:b"])
        #expect(l.change(name: "Ads 2", source: web, text: "b.example\n# y") == nil)
        guard case .rules(let r) = l.kind else { throw CocoaError(.featureUnsupported) }
        #expect(r.list.name == "Ads 2" && r.list.source == web && r.list.text == "b.example\n# y")
    }

    @Test func keepsWhatTheOtherReaderMade() async throws {
        var l = try await Reader(sites: sites(["a.example"], left: 2), tab: tab(["a.example"], left: 3)).readAnyList("x", name: "x", source: web, mitm: true)
        let first = l.kind
        #expect(l.change(name: "x", source: web, text: "a.example") == nil)
        guard case .mitm(let m) = l.kind else { throw CocoaError(.featureUnsupported) }
        #expect(m.note != nil)
        #expect(l.change(name: "x", source: web, text: nil) == nil)
        #expect(l.kind == first)
        // Changed rules of the reader for sites may have lost lines already.
        #expect(l.change(name: "x", source: web, text: "b.example") != nil)
        #expect(!l.isMITM)
    }

    /// The reader for sites takes "! bank.example" for a comment.
    @Test func losesNoSiteToLeaveAlone() async throws {
        var l = try await Reader(sites: sites(["*"]), tab: tab(["*", "!bank.example"])).readAnyList("x", name: "x", source: web, mitm: true)
        #expect(!l.isMITM)
        #expect(l.change(name: "Mine", source: web, text: "*") == nil)
        guard case .mitm(let m) = l.kind else { throw CocoaError(.featureUnsupported) }
        #expect(m.list.lines == ["*", "!bank.example"] && m.list.name == "Mine")
        // A text that the reader for the MITM tab refuses does not get there.
        var no = try await Reader(sites: sites(["a.example"], left: 1)).readAnyList("x", name: "x", source: web, mitm: true)
        #expect(no.change(name: "x", source: web, text: nil)?.contains("no MITM list") == true)
        #expect(!no.isMITM)
        // Nor when it opens again after a refused save.
        guard case .rules(let draft) = no.kind else { throw CocoaError(.featureUnsupported) }
        var again = OpenList(.rules(draft))
        #expect(again.change(name: "x", source: web, text: nil) != nil && !again.isMITM)
    }

    @Test func aSavedListKeepsItsKind() {
        var l = OpenList(.mitm(MITMListDraft(list: MITMList(name: "A"), old: "A")))
        #expect(l.change(name: "A", source: nil, text: "x") == nil)
        #expect(l.isMITM && !l.isNew)
    }
}
