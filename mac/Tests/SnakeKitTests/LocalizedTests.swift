import Foundation
import Testing
@testable import SnakeKit

struct LocalizedTests {
    private func book(app: [String: String] = [:], core: [String: String] = [:]) -> Phrasebook {
        Phrasebook(Phrasebook.File(app: app, core: core))
    }

    @Test func fillsValues() {
        let b = book(app: ["{0} on {1}": "{1}的{0}", "Turn On": "开启"])
        #expect(b.text("Turn On") == "开启")
        #expect(b.text("\("Policies") on \("Mac")") == "Mac的Policies")
        // Without a translation: the English text.
        #expect(b.text("Turn \("Mac") off") == "Turn Mac off")
        #expect(book().text("\(3) policies") == "3 policies")
        // A value that looks like a slot stays as it is.
        #expect(b.text("\("{1}") on \("Mac")") == "Mac的{1}")
    }

    @Test func helperTexts() {
        let b = book(core: [
            "no answer": "无应答",
            "Blocked: {0}": "已拦截：{0}",
            "no tunnel \"{0}\"": "没有隧道“{0}”",
            "{0}: {1}": "{0}：{1}",
            "Off": "关闭",
        ])
        #expect(b.said("no answer") == "无应答")
        #expect(b.said("Blocked: no answer") == "已拦截：无应答")
        #expect(b.said("Blocked: Home: no answer") == "已拦截：Home：无应答")
        // A name somebody gave is not a text, whatever it says.
        #expect(b.said("no tunnel \"Off\"") == "没有隧道“Off”")
        #expect(b.said("something new") == "something new")
        // Translated already, with a colon to type in it.
        #expect(b.said("选项以 ]: 结尾") == "选项以 ]: 结尾")
        #expect(b.said("") == "")
        #expect(book().said("no answer") == "no answer")
    }

    /// Several reasons, each by itself, however many.
    @Test func listsOfReasons() {
        let b = book(core: [
            "{0} is not connected": "{0} 未连接",
            "{0} is still connecting": "{0} 仍在连接",
            "{0}; {1}": "{0}；{1}",
            "{0} leads to {1} (by {2})": "{0} 通往 {1}（由 {2}）",
            "no tunnel ({0})": "没有隧道（{0}）",
        ])
        #expect(b.said("no tunnel (a is not connected; b is still connecting; c is not connected)") == "没有隧道（a 未连接；b 仍在连接；c 未连接）")
        #expect(b.said("a leads to b (by x; y); c is not connected") == "a 通往 b（由 x; y）；c 未连接")
        #expect(b.said("a is not connected; something new") == "a 未连接；something new")
    }

    @Test func matching() {
        #expect(Phrasebook.match("a to b", ["", " to ", ""]) == ["a", "b"])
        #expect(Phrasebook.match(" to b", ["", " to ", ""]) == nil)
        #expect(Phrasebook.match("port 1", ["port ", ""]) == ["1"])
        #expect(Phrasebook.match("port ", ["port ", ""]) == nil)
        #expect(Phrasebook.parts("a {0} b {x} {1}") == ["a ", " b {x} ", ""])
    }

    /// The files the Mac app carries: they can be read, and a refusal of
    /// the helper with a reason inside comes out without English.
    @Test(arguments: ["zh-Hans", "zh-Hant", "ja", "ko"]) func appsFiles(language: String) throws {
        let mac = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../..")
        let file = mac.appendingPathComponent("Support/Localization/\(language).lproj/phrases.json")
        let b = try Phrasebook(Data(contentsOf: file))
        #expect(b.text("Cancel") != "Cancel")
        let words = b.said("Not tunnelled: no tunnel is up")
        #expect(words.unicodeScalars.allSatisfy { !($0.isASCII && $0.properties.isAlphabetic) }, "\(words)")
        #expect(b.said("tunnel id \"Off\" is used twice").contains("Off"))
    }

    /// Code that looks at a refusal asks the helper's words, not the
    /// translated ones.
    @Test func helperWordsInCode() {
        #expect(HelperError.notRouting(HelperError.refused("routing is stopped; start it first (POST /v1/start)")))
        #expect(!HelperError.notRouting(HelperError.refused("no such policy")))
        #expect(!HelperError.notRouting(HelperError.notRunning("routing is stopped")))
    }
}
