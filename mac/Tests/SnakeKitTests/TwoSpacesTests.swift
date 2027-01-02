import Foundation
import Testing
@testable import SnakeKit

@Suite struct TwoSpacesTests {
    private func instead(_ new: String, _ at: Int, _ length: Int, _ text: String, cursor: Int, selected: Int = 0) -> String? {
        TwoSpaces.instead(of: new, in: NSRange(location: at, length: length), of: text, cursor: NSRange(location: cursor, length: selected))
    }

    @Test func theFullStopOfTheKeyboardIsRefused() {
        #expect(instead(".", 5, 0, "a.com ", cursor: 6) == "")
        #expect(instead(". ", 5, 1, "a.com ", cursor: 6) == "  ")
    }

    @Test func aTypedFullStopIsNot() {
        #expect(instead(".", 1, 0, "a", cursor: 1) == nil)
        #expect(instead(".", 2, 0, "a  b", cursor: 2) == nil)
        #expect(instead(".", 1, 1, "a b", cursor: 1, selected: 1) == nil)
        #expect(instead(". ", 1, 0, "a", cursor: 1) == nil)
        #expect(instead("b", 1, 0, "a ", cursor: 2) == nil)
    }
}
