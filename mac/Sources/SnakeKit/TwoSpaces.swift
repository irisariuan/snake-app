import Foundation

/// The keyboard of iPhone and iPad makes a full stop of two spaces, which is wrong in rules
/// and code, and UITextInputTraits has no switch for it. The text view is asked first, as
/// for any change: of a place behind the cursor, where nobody types.
public enum TwoSpaces {
    /// What to put in the range instead: "" when nothing is to be done for this change, as
    /// the second space comes by itself. nil: it is another change.
    public static func instead(of new: String, in range: NSRange, of text: String, cursor: NSRange) -> String? {
        guard cursor.length == 0, range.location < cursor.location, new == "." || new == ". " else { return nil }
        let ns = text as NSString
        guard cursor.location <= ns.length, NSMaxRange(range) <= cursor.location else { return nil }
        let behind = ns.substring(with: NSRange(location: range.location, length: cursor.location - range.location))
        guard behind.allSatisfy({ $0 == " " }) else { return nil }
        return new == "." && range.length == 0 ? "" : "  "
    }
}
