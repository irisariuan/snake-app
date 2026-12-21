import Testing

@testable import SnakeKit

@Suite struct QuitSaves {
    /// Nothing else to tell: the end stays as it was.
    @Test func nothingToldKeepsTheEnd() {
        for end in [QuitSave.done, .refused("no"), .unanswered, .told("a")] {
            #expect(end.adding(nil) == end)
            #expect(end.adding("") == end)
        }
    }

    /// A refusal the window did not show is told even when the last
    /// change itself was saved (it was lost without a word before).
    @Test func savedEndStillTellsTheOthers() {
        #expect(QuitSave.done.adding("Adding the tunnel was undone. bad") == .told("Adding the tunnel was undone. bad"))
        #expect(QuitSave.told("a").adding("b") == .told("a\n\nb"))
    }

    /// The last change's own reason comes first, the others after it.
    @Test func refusedEndKeepsItsReasonFirst() {
        #expect(QuitSave.refused("why").adding("other") == .refused("why\n\nother"))
    }

    /// No answer: the others are told, with the note that the helper
    /// may still take the last change.
    @Test func unansweredEndSaysTheHelperMayStillSave() {
        #expect(QuitSave.unanswered.adding("other") == .told("other\n\n" + QuitSave.mayStillSave))
    }

    /// The settings' save and the server's save of one quit.
    @Test func twoSaves() {
        #expect(QuitSave.done.and(.done) == .done)
        #expect(QuitSave.done.and(.refused("b")) == .refused("b"))
        #expect(QuitSave.unanswered.and(.done) == .unanswered)
        #expect(QuitSave.refused("a").and(.refused("b")) == .refused("a\n\nb"))
        #expect(QuitSave.refused("a").and(.unanswered) == QuitSave.unanswered.adding("a"))
        #expect(QuitSave.unanswered.and(.refused("b")) == QuitSave.unanswered.adding("b"))
    }
}
