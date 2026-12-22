import Foundation
import Testing
@testable import SnakeKit

@Suite struct DiagnosticsTests {
    private func line(_ seq: Int64) -> LogLine { LogLine(seq: seq, time: Date(timeIntervalSince1970: 0), text: "line \(seq)") }

    @Test func logKeepsTheNewest() {
        var log = HelperLog()
        #expect(log.last == 0)
        log.add([line(1), line(2)], after: 0)
        log.add([], after: 2)
        log.add((3...600).map { line($0) }, after: 2)
        // A slower reading of the same lines.
        log.add([line(3)], after: 2)
        #expect(log.lines.count == 500 && log.lines.first?.seq == 101 && log.last == 600)
        // The helper started again with an earlier clock.
        log.add([line(5), line(6)], after: 600)
        #expect(log.lines.map(\.seq) == [5, 6])
        #expect(log.text == "1970-01-01T00:00:00Z line 5\n1970-01-01T00:00:00Z line 6")
    }

    @Test func whatDoesNotShowIsWrittenOut() {
        let odd = LogLine(seq: 1, time: Date(timeIntervalSince1970: 0), text: "a\nb\u{202e}c é日")
        #expect(odd.shown == #"a\u{a}b\u{202e}c é日"#)
        let joined = LogLine(seq: 2, time: Date(timeIntervalSince1970: 0), text: "👩\u{200d}💻 می\u{200c}خواهم")
        #expect(joined.shown == joined.text)
        #expect(LookupAnswer.Entry(name: "a", type: "TXT", ttl: 1, data: "x\r\ny").shownData == #"x\u{d}\u{a}y"#)
    }

    @Test func questionIsTrimmed() {
        #expect(LookupQuestion(name: " example.com\n", server: " 9.9.9.9 ").trimmed == LookupQuestion(name: "example.com", server: "9.9.9.9"))
        #expect(LookupQuestion(name: "https://www.example.com/a?b").trimmed.name == "www.example.com")
        #expect(LookupQuestion(name: "https://[2001:db8::1]/").trimmed.name == "2001:db8::1")
        for (typed, name) in ["example.com/path": "example.com", "example.com:8080": "example.com", "https://me@a.example:443/?q=1#x": "a.example",
                              "2001:db8::1": "2001:db8::1", "[2001:db8::1]:53": "2001:db8::1", "日本語.jp": "xn--wgv71a119e.jp", "_dmarc.example.com": "_dmarc.example.com",
                              "0/25.2.0.192.in-addr.arpa": "0/25.2.0.192.in-addr.arpa", "https://a.example/x.arpa": "a.example"] {
            #expect(LookupQuestion(name: typed).trimmed.name == name)
        }
    }

    @Test func aFooterSaysWhatTheWayMeans() {
        #expect(LookupQuestion(via: "").footer.contains("single apps") && LookupQuestion(via: "direct").footer.contains("past your tunnels") && LookupQuestion(via: "nl").footer.contains("this tunnel"))
    }

    @Test func answer() throws {
        let json = #"{"name":"example.com","type":"A","server":"10.0.0.53:53","via":"nl","policy_name":"Work","rcode":"NOERROR","took_ms":12.6,"records":[{"section":"answer","name":"example.com","type":"A","ttl":60,"data":"192.0.2.7"},{"section":"authority","name":"example.com","type":"NS","ttl":60,"data":"ns.example.com"}]}"#
        let a = try JSONDecoder().decode(LookupAnswer.self, from: Data(json.utf8))
        #expect(a.problem == nil)
        #expect(a.answers.map(\.data) == ["192.0.2.7"] && a.others.map(\.data) == ["ns.example.com"])
        #expect(a.way { $0 == "nl" ? "Amsterdam" : "?" } == "Sent through “Amsterdam” · DNS server 10.0.0.53:53 · policy “Work” · 13 ms")
    }

    @Test func noAnswer() throws {
        let a = try JSONDecoder().decode(LookupAnswer.self, from: Data(#"{"name":"x.example","type":"A","via":"","took_ms":0,"records":null,"error":"no tunnel could ask"}"#.utf8))
        #expect(a.problem == "No tunnel could ask" && a.way { $0 } == "Not sent")
        var cut = LookupAnswer(name: "a", type: "A", rcode: "NOERROR")
        cut.cut = true
        #expect(cut.problem == "The answer could not be read.")
        #expect(LookupAnswer(name: "a", type: "MX", rcode: "NOERROR").problem == "The name exists, but it has no record of this type.")
        #expect(LookupAnswer(name: "a", type: "A", rcode: "NXDOMAIN").problem == "There is no such name.")
        #expect(LookupAnswer(name: "a", type: "A", via: "block", rcode: "NXDOMAIN").problem == "Snake itself answered that there is no such name.")
        #expect(LookupAnswer(name: "a", type: "A", via: "block", rcode: "NXDOMAIN").way { $0 } == "Answered by Snake itself")
    }
}
