import Foundation
import Testing
@testable import SnakeKit

@Suite struct TwoSpacesTests {
    private func second(_ new: String, _ at: Int, _ length: Int, _ text: String) -> Bool {
        TwoSpaces.isSecond(new, in: NSRange(location: at, length: length), of: text)
    }

    @Test func aSpaceBehindASpace() {
        #expect(second(" ", 6, 0, "a.com "))
        #expect(second(" ", 2, 0, "a  b"))
        #expect(second(" ", 3, 0, "🐍 "))
    }

    @Test func otherChangesAreNot() {
        #expect(!second(" ", 0, 0, ""))
        #expect(!second(" ", 5, 0, "a.com"))
        #expect(!second(".", 6, 0, "a.com "))
        #expect(!second("  ", 6, 0, "a.com "))
        #expect(!second(" ", 2, 1, "a b"))
        #expect(!second(" ", 9, 0, "a "))
    }
}
