import Testing
@testable import SnakeKit

@Suite struct SentTextsTests {
    private func new(_ text: String, shown: String, _ sent: inout SentTexts) -> Bool { sent.isNew(text, shown: shown) }

    @Test func anOlderTextOfTheBoxIsNotNew() {
        var sent = SentTexts()
        for t in ["a", "ab", "abc"] { sent.send(t) }
        #expect(new("ab", shown: "abc", &sent) == false)
        // Older ones do not come after it: this one is from elsewhere.
        #expect(new("a", shown: "abc", &sent) == true)
    }

    @Test func whatHasArrivedCanComeFromElsewhereAgain() {
        var sent = SentTexts()
        sent.send("a")
        sent.send("ab")
        #expect(new("ab", shown: "ab", &sent) == false)
        #expect(new("a", shown: "ab", &sent) == true)
    }

    @Test func anotherTextIsNew() {
        var sent = SentTexts()
        #expect(new("x", shown: "", &sent) == true)
        sent.send("a")
        #expect(new("A", shown: "a", &sent) == true)
    }

    @Test func whatBothHadIsNotNewAfterTheNextKey() {
        var sent = SentTexts()
        #expect(new("ab", shown: "", &sent))
        #expect(new("ab", shown: "ab", &sent) == false)
        sent.send("abc")
        #expect(new("ab", shown: "abc", &sent) == false)
        #expect(new("abc", shown: "abc", &sent) == false)
    }
}
