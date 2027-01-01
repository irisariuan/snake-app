using Microsoft.UI.Text;
using Windows.System;

namespace Snake;

/// Undo in a box that colours its text. The box counts a change of the colours as
/// a step to undo, as it does typing: without this, Ctrl+Z only takes colours away.
internal static class UndoSteps
{
    /// All of a change is one step, or hundreds of colours push out what was typed.
    public static void AsOne(RichEditTextDocument doc, Action change)
    {
        doc.BeginUndoGroup();
        try { change(); }
        finally { doc.EndUndoGroup(); }
    }

    /// Ctrl+Z or Ctrl+Y: goes on until the text is another one, over the colours.
    /// Null: it is neither of them. Else whether there was such a step. The text has
    /// the colours of then; painting it again would take away what can be redone.
    public static bool? Take(RichEditTextDocument doc, VirtualKey key, Func<string> text)
    {
        static bool Down(VirtualKey k) => Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(k).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);
        if (key is not (VirtualKey.Z or VirtualKey.Y) || !Down(VirtualKey.Control) || Down(VirtualKey.Shift) || Down(VirtualKey.Menu)) return null;
        var was = text();
        if (key == VirtualKey.Z)
        {
            var steps = 0;
            for (; doc.CanUndo() && text() == was; steps++) doc.Undo();
            if (text() != was) return true;
            // Nothing was typed: the colours come back, and what can be redone stays.
            for (; steps > 0 && doc.CanRedo(); steps--) doc.Redo();
            return false;
        }
        while (doc.CanRedo() && text() == was) doc.Redo();
        var now = text();
        if (now == was) return false;
        // The colours that the text then got are the next step.
        if (doc.CanRedo())
        {
            doc.Redo();
            if (text() != now) doc.Undo();
        }
        return true;
    }
}
