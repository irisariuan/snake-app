import Foundation
import Testing
@testable import SnakeKit

@Suite struct DiagnosticsTests {
    private func line(_ seq: Int64) -> LogLine { LogLine(seq: seq, time: Date(timeIntervalSince1970: 0), text: "line \(seq)") }

    @Test func logKeepsTheNewest() {
        var log = HelperLog()
        #expect(log.last == 0)
        log.add([line(1), line(2)])
        log.add([])
        log.add((3...600).map { line($0) })
        #expect(log.lines.count == 500 && log.lines.first?.seq == 101 && log.last == 600)
        // The helper started again with an earlier clock.
        log.add([line(5), line(6)])
        #expect(log.lines.map(\.seq) == [5, 6])
        #expect(log.text == "1970-01-01T00:00:00Z line 5\n1970-01-01T00:00:00Z line 6")
    }

    @Test func questionIsTrimmed() {
        #expect(LookupQuestion(name: " example.com\n", server: " 9.9.9.9 ").trimmed == LookupQuestion(name: "example.com", server: "9.9.9.9"))
        #expect(LookupQuestion(name: "https://www.example.com/a?b").trimmed.name == "www.example.com")
        #expect(LookupQuestion(name: "https://[2001:db8::1]/").trimmed.name == "2001:db8::1")
    }

    @Test func answer() throws {
        let json = #"{"name":"example.com","type":"A","server":"10.0.0.53:53","via":"nl","policy_name":"Work","rcode":"NOERROR","took_ms":12.6,"records":[{"section":"answer","name":"example.com","type":"A","ttl":60,"data":"192.0.2.7"},{"section":"authority","name":"example.com","type":"NS","ttl":60,"data":"ns.example.com"}]}"#
        let a = try JSONDecoder().decode(LookupAnswer.self, from: Data(json.utf8))
        #expect(a.problem == nil)
        #expect(a.answers.map(\.data) == ["192.0.2.7"])
        #expect(a.way { $0 == "nl" ? "Amsterdam" : "?" } == "Sent through “Amsterdam” · DNS server 10.0.0.53:53 · policy “Work” · 13 ms")
    }

    @Test func noAnswer() throws {
        let a = try JSONDecoder().decode(LookupAnswer.self, from: Data(#"{"name":"x.example","type":"A","via":"","took_ms":0,"records":null,"error":"no tunnel could ask"}"#.utf8))
        #expect(a.problem == "No tunnel could ask" && a.way { $0 } == "Not sent")
        #expect(LookupAnswer(name: "a", type: "MX", rcode: "NOERROR").problem == "The name exists, but it has no record of this type.")
        #expect(LookupAnswer(name: "a", type: "A", rcode: "NXDOMAIN").problem == "There is no such name.")
        #expect(LookupAnswer(name: "a", type: "A", via: "block", rcode: "NXDOMAIN").way { $0 } == "Answered by Snake itself")
    }
}
