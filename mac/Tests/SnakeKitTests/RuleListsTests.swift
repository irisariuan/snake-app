import Foundation
import Testing

@testable import SnakeKit

@Suite struct RuleLists {
    @Test func readsTheHelpersAnswer() throws {
        let json = ##"{"list":{"name":"","domains":["a.example","# c"],"asns":[9]},"left_out":[{"line":3,"text":"<p>","error":"not a rule"}],"left_out_count":5,"converted":1}"##
        let got = try JSONDecoder().decode(RuleListImport.self, from: Data(json.utf8))
        #expect(got.list.count == 2 && got.leftOut.count == 1)
        #expect(got.note == "5 lines are no rules and were left out.\nLine 3: not a rule\nand 4 more")
        let draft = RuleListDraft(got, name: "ads", source: "https://a.example/ads.txt")
        #expect(draft.list.name == "ads" && draft.list.site == "a.example" && draft.old == nil)
        #expect(RuleListImport(list: got.list).note == nil)
        // A file's own address counts only when a download may use it.
        var own = got
        own.list.source = "http://b.example/x"
        #expect(RuleListDraft(own, name: "ads").list.source == nil)
        own.list.source = "https://b.example/x"
        #expect(RuleListDraft(own, name: "ads").list.source == "https://b.example/x")
    }

    @Test func editsAsText() {
        var list = RuleList(name: "x")
        let said1 = list.setText("# who made it\na.example\nif:b.example;\nthen:route:c.example\n\nasn:AS5\n192.0.2.0/24\n")
        #expect(said1 == nil)
        #expect(list.domains == ["# who made it", "a.example", "if:b.example;", "then:route:c.example"])
        #expect(list.asns == [5] && list.cidrs == ["192.0.2.0/24"] && list.count == 5)
        let was = list
        var again = list
        let said2 = again.setText(list.text)
        #expect(said2 == nil && again == list)
        let said3 = list.setText("asn:x")
        #expect(said3?.hasPrefix("line 1: ") == true && list == was)
        let said4 = list.setText("a.example\napp:/bin/ls")
        #expect(said4 == "line 2: apps go in the policy, not in a list" && list == was)
    }

    private func config() -> ClientConfig {
        var c = ClientConfig()
        let said5 = c.saveList(RuleList(name: " Ads "), replacing: nil)
        #expect(said5 == nil)
        let said6 = c.saveList(RuleList(name: "Video"), replacing: nil)
        #expect(said6 == nil)
        var p = Policy(id: 1, name: "P")
        p.lists = ["Video", "Ads"]
        c.policies = [p]
        return c
    }

    @Test func savesAndRenames() {
        var c = config()
        #expect(c.ruleLists.map(\.name) == ["Ads", "Video"])
        let said7 = c.saveList(RuleList(name: "Trackers"), replacing: "Ads")
        #expect(said7 == nil)
        #expect(c.ruleLists.map(\.name) == ["Trackers", "Video"] && c.policies[0].lists == ["Video", "Trackers"])
        let was = c
        let said8 = c.saveList(RuleList(name: "Video"), replacing: "Trackers")
        #expect(said8 != nil)
        let said9 = c.saveList(RuleList(name: " "), replacing: nil)
        #expect(said9 != nil)
        var http = RuleList(name: "H")
        http.source = "http://a.example/x"
        let said10 = c.saveList(http, replacing: nil)
        #expect(said10 != nil && c == was)
    }

    @Test func aUsedListStays() {
        var c = config()
        let said11 = c.removeList("Ads")
        #expect(!said11 && c.ruleLists.count == 2)
        c.policies[0].lists = []
        let said12 = c.removeList("Ads")
        #expect(said12 && c.ruleLists.map(\.name) == ["Video"])
    }

    @Test func aRefreshKeepsNameAndAddress() {
        var c = config()
        c.ruleLists[0].source = "https://a.example/ads.txt"
        var new = RuleList(name: "Other")
        new.source = "https://elsewhere.example/"
        new.domains = ["b.example"]
        let was = c.ruleLists[0]
        let changed = c.refreshList(was, with: RuleListImport(list: new))
        #expect(changed == .changed)
        #expect(c.ruleLists[0].name == "Ads" && c.ruleLists[0].source == "https://a.example/ads.txt" && c.ruleLists[0].domains == ["b.example"])
        // Changed since the download began, or gone.
        let late = c.refreshList(was, with: RuleListImport(list: new))
        #expect(late == .otherList)
        let same = c.refreshList(c.ruleLists[0], with: RuleListImport(list: new))
        #expect(same == .same)
        // A rule of several lines is the same in one entry.
        c.ruleLists[0].domains = ["if:a.example;", "then:route:b.example"]
        new.domains = ["if:a.example;\nthen:route:b.example"]
        let joined = c.refreshList(c.ruleLists[0], with: RuleListImport(list: new))
        #expect(joined == .same)
    }

    @Test func aUsedListKeepsARule() {
        var c = config()
        var list = RuleList(name: "Ads")
        list.domains = ["a.example"]
        let filled = c.saveList(list, replacing: "Ads")
        #expect(filled == nil && c.ruleCounts == ["Ads": 1, "Video": 0])
        list.domains = ["# a.example"]
        let refused = c.saveList(list, replacing: "Ads")
        #expect(refused?.contains("“P”") == true && c.ruleLists[0].domains == ["a.example"])
        c.policies = []
        let unused = c.saveList(list, replacing: "Ads")
        #expect(unused == nil)
    }

    @Test func olderHelpers() {
        #expect(HelperError.isOlder("The helper answered 404.") && HelperError.isOlder("The core answered 404.") && HelperError.isOlder("this can only be done on the computer itself"))
        #expect(!HelperError.isOlder("404.example is not a rule"))
    }

    @Test func addresses() throws {
        #expect(RuleListDownload.address("http://a.example/x") == nil && RuleListDownload.address("https://") == nil && RuleListDownload.address("file:///etc/hosts") == nil)
        let url = try #require(RuleListDownload.address(" https://a.example/lists/ads.min.txt "))
        #expect(RuleListDownload.name(of: url) == "ads.min")
        #expect(RuleListDownload.name(of: try #require(URL(string: "https://a.example/"))) == "a.example")
        #expect(throws: HelperError.self) { try RuleListDownload.text(Data([0xff, 0xfe, 0x00])) }
        var list = RuleList(name: "a/b: c")
        #expect(list.fileName == "a-b- c.rules")
        list.name = ""
        #expect(list.fileName == "Rules.rules")
    }
}
