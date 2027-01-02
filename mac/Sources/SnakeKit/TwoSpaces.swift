import Foundation

/// The keyboard of iPhone and iPad makes a full stop of two spaces, which is wrong in rules
/// and code, and UITextInputTraits has no switch for it. It asks about the second space as
/// about any other, and then changes the text without asking. It does not when that space
/// was put in by the app.
public enum TwoSpaces {
    /// This change is a space behind another one, for the app to put in itself.
    public static func isSecond(_ new: String, in range: NSRange, of text: String) -> Bool {
        let ns = text as NSString
        return new == " " && range.length == 0 && range.location > 0 && range.location <= ns.length && ns.character(at: range.location - 1) == 0x20
    }
}
