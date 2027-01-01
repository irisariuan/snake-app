using Microsoft.UI.Text;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using Windows.System;

namespace Snake;

/// Undo in a box that colours its text. The box counts a change of the colours as
/// a step to undo, as it does typing: without this, undo only takes colours away.
internal static class UndoSteps
{
    /// All of a change is one step, or hundreds of colours push out what was typed.
    public static void AsOne(RichEditTextDocument doc, Action change)
    {
        doc.BeginUndoGroup();
        try { change(); }
        finally { doc.EndUndoGroup(); }
    }

    /// Ctrl+Z (true: back) or Ctrl+Y (false); null: another key.
    public static bool? Asked(VirtualKey key)
    {
        static bool Down(VirtualKey k) => Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(k).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);
        if (key is not (VirtualKey.Z or VirtualKey.Y) || !Down(VirtualKey.Control) || Down(VirtualKey.Shift) || Down(VirtualKey.Menu)) return null;
        return key == VirtualKey.Z;
    }

    /// Undo and Redo in the box's own menu do the same as the keys.
    public static void InMenu(RichEditBox box, Action<bool> step)
    {
        // All boxes have the same menu: it is this one's turn only as its target,
        // and a box that is gone is not kept by it.
        TextCommandBarFlyout? menu = null;
        box.Loaded += (_, _) =>
        {
            menu?.Opening -= Opening;
            menu = box.ContextFlyout as TextCommandBarFlyout;
            menu?.Opening += Opening;
        };
        box.Unloaded += (_, _) =>
        {
            menu?.Opening -= Opening;
            menu = null;
        };

        // The menu makes its buttons again each time, before this.
        void Opening(object? sender, object e)
        {
            if (sender is not TextCommandBarFlyout shown || shown.Target != box) return;
            RuleEditor.LabWrite("menu of this box: " + string.Join(", ", shown.PrimaryCommands.Concat(shown.SecondaryCommands).Select(x => (x as AppBarButton)?.Label)));
            foreach (var buttons in new[] { shown.PrimaryCommands, shown.SecondaryCommands })
                for (var i = 0; i < buttons.Count; i++)
                {
                    if (buttons[i] is not AppBarButton { Command: StandardUICommand { Kind: StandardUICommandKind.Undo or StandardUICommandKind.Redo } command } old) continue;
                    var back = command.Kind == StandardUICommandKind.Undo;
                    var button = new AppBarButton
                    {
                        Label = old.Label is { Length: > 0 } label ? label : command.Label, Icon = new SymbolIcon(back ? Symbol.Undo : Symbol.Redo),
                        KeyboardAcceleratorTextOverride = back ? "Ctrl+Z" : "Ctrl+Y",
                    };
                    button.Click += (_, _) =>
                    {
                        shown.Hide();
                        step(back);
                    };
                    buttons[i] = button;
                }
        }
    }

    /// Undoes or redoes until the text is another one, over the colours. False:
    /// there was no such step, and all stays as it is. The text then has the last
    /// colours that it had; painting it again takes away what can be redone.
    public static bool Take(RichEditTextDocument doc, bool back, Func<string> text)
    {
        var was = text();
        var steps = 0;
        if (back)
        {
            for (; doc.CanUndo() && text() == was; steps++) doc.Undo();
            if (text() != was) return true;
            for (; steps > 0 && doc.CanRedo(); steps--) doc.Redo();
            return false;
        }
        while (doc.CanRedo() && text() == was) doc.Redo();
        var now = text();
        if (now == was) return false;
        // The colours that the text then got are the next steps.
        while (doc.CanRedo())
        {
            doc.Redo();
            if (text() == now) continue;
            doc.Undo();
            break;
        }
        return true;
    }
}
