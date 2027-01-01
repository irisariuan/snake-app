import Foundation
import Testing
@testable import SnakeKit

struct CodeColoursTests {
    private func marked(_ text: String, _ parts: [RulePart]) -> String {
        CodeColours.runs(text, parts).map { r in r.kind.map { "‹\($0) \(r.text)›" } ?? r.text }.joined()
    }

    @Test func runs() {
        #expect(marked("let 😀 = 1", [.init(start: 0, len: 3, kind: "word"), .init(start: 9, len: 1, kind: "number")]) == "‹word let› 😀 = ‹number 1›")
        #expect(marked("", []) == "")
        // What does not fit, or stands in another, is left out.
        #expect(marked("abc", [.init(start: 1, len: 1, kind: "a"), .init(start: 1, len: 2, kind: "b"), .init(start: 2, len: 5, kind: "c")]) == "a‹a b›c")
        #expect(marked("abc", [.init(start: -1, len: 1, kind: "a"), .init(start: 0, len: -1, kind: "b")]) == "abc")
    }

    @Test func linesKeepTheirColoursInPieces() {
        let text = String(repeating: "😀", count: 4) + "'x'"
        let line = ShownLine(number: 3, text: text, parts: [.init(start: 6, len: 5, kind: "string")])
        let got = ShownLine.pieces([line], of: 3)
        #expect(got.map(\.text).joined() == text)
        #expect(got.map { marked($0.text, $0.parts) } == ["😀😀😀", "‹string 😀'x›", "‹string '›"])
    }

    @Test func answers() throws {
        let got = try JSONDecoder().decode(CodeColours.self, from: Data(#"{"format":"CSS","parts":[{"start":0,"len":2,"kind":"new"}]}"#.utf8))
        #expect(got.parts == [.init(start: 0, len: 2, kind: "new")])
        #expect(CodeColours.rgb("new", dark: true) == nil)
        // A helper from before them sends lines without.
        #expect(try JSONDecoder().decode(ShownLine.self, from: Data(#"{"text":"a"}"#.utf8)).parts.isEmpty)
    }

    @Test func types() {
        #expect(CodeColours.type(headers: ["Accept: */*", "content-TYPE : text/css; charset=utf-8"], format: nil) == "text/css; charset=utf-8")
        #expect(CodeColours.type(headers: ["Content-Type: application/grpc"], format: "protobuf") == "application/json")
        #expect(CodeColours.type(headers: ["nothing"], format: "") == "")
    }

    @Test func sample() {
        let code = DemoHelper.sampleExtensions[1].code
        #expect(marked(code, DemoHelper.parts(ofCode: code)).contains(#"‹word if› (r.url.‹call includes›(‹string "/ads"›)) ‹word return› ‹string "block"›;"#))
    }
}
