import Foundation

/// A step of undo that puts the cursor somewhere. AppKit and UIKit select all of a text that
/// they give back, so the next key would take its place. Two of these stand around such a
/// change in one group, as undoing goes through a group from its end and doing again from its
/// start: the first one has the last word when the change is undone, the second one when it is
/// done again.
public final class CursorStep: NSObject {
    public let at: Int
    private let undoing: Bool

    public init(at: Int, undoing: Bool) { (self.at, self.undoing) = (at, undoing) }

    /// It is this step's turn.
    public func counts(undoing: Bool) -> Bool { undoing == self.undoing }
}
