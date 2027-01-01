using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Input;
using SnakeKit;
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

    /// Paints as one step to undo.
    public static void Draw(RichEditTextDocument doc, List<Stroke> strokes)
    {
        if (strokes.Count == 0) return;
        doc.BatchDisplayUpdates();
        try
        {
            AsOne(doc, () =>
            {
                foreach (var s in strokes)
                {
                    var format = doc.GetRange(s.Start, s.End).CharacterFormat;
                    if (s.Was?.Rgb != s.Ink.Rgb) format.ForegroundColor = Windows.UI.Color.FromArgb(255, (byte)(s.Ink.Rgb >> 16), (byte)(s.Ink.Rgb >> 8), (byte)s.Ink.Rgb);
                    if (s.Was?.Wavy != s.Ink.Wavy) format.Underline = s.Ink.Wavy ? UnderlineType.Wave : UnderlineType.None;
                    if (s.Was?.Bold != s.Ink.Bold) format.Bold = s.Ink.Bold ? FormatEffect.On : FormatEffect.Off;
                }
            });
        }
        finally { doc.ApplyDisplayUpdates(); }
    }

    /// Ctrl+Z or Alt+Backspace (true: back) or Ctrl+Y (false); null: another key.
    public static bool? Asked(VirtualKey key)
    {
        static bool Down(VirtualKey k) => Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(k).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);
        if (Down(VirtualKey.Shift)) return null;
        return (key, Down(VirtualKey.Control), Down(VirtualKey.Menu)) switch
        {
            (VirtualKey.Z, true, false) or (VirtualKey.Back, false, true) => true,
            (VirtualKey.Y, true, false) => false,
            _ => null,
        };
    }

    /// Undo and Redo in the box's own menus (right-click, and for text that was
    /// selected by touch) do the same as the keys. left: the person is no longer in
    /// the box; a menu of its own has the focus and is no such case.
    public static void InMenus(RichEditBox box, Action<bool> step, Action left)
    {
        // Its own: else all boxes share them.
        var (pressed, selected) = (Menu(box, step), Menu(box, step));
        (box.ContextFlyout, box.SelectionFlyout) = (pressed, selected);
        void Look()
        {
            if (box.FocusState == FocusState.Unfocused && !pressed.IsOpen && !selected.IsOpen) left();
        }
        box.LostFocus += (_, _) => Look();
        // The focus comes back after this.
        foreach (var menu in new[] { pressed, selected })
            menu.Closed += (_, _) => box.DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, Look);
    }

    private static TextCommandBarFlyout Menu(RichEditBox box, Action<bool> step)
    {
        var menu = new TextCommandBarFlyout();
        // It makes its buttons again each time, before this.
        menu.Opening += (_, _) =>
        {
            foreach (var buttons in new[] { menu.PrimaryCommands, menu.SecondaryCommands })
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
                        menu.Hide();
                        box.Focus(FocusState.Programmatic); // and typing goes on
                        step(back);
                    };
                    buttons[i] = button;
                }
        };
        return menu;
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
