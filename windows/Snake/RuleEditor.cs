using Microsoft.UI;
using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using SnakeKit;
using Windows.System;
using Windows.UI;

namespace Snake;

/// A rule box: one rule per line, coloured as the helper reads it, with
/// wavy underlines and a list under the box for lines it would refuse
/// (red) or likely misread (orange), and suggestions while typing
/// (rule words, programs and sites seen lately, and this computer's
/// folders and programs after a path). Spelling check and text
/// prediction are off: rules are not prose.
public sealed class RuleEditor
{
    private readonly IHelperApi helper;
    private readonly string mode, box;
    private readonly RichEditBox edit;
    private readonly StackPanel problems = new() { Spacing = 2 };
    private readonly ListView list = new() { SelectionMode = ListViewSelectionMode.Single, MaxHeight = 240, MinWidth = 320 };
    private readonly Flyout popup;
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer timer;
    private string checkedText = "";
    private bool applying, typed, wantList;
    /// The text at the start, and whether it can be another one now.
    private readonly string given;
    private bool touched;
    /// The text while the box was never on the screen: it does not give it back before.
    private string? unshown;
    /// The text that undo or redo gave, which has its colours of then.
    private string? stepped;
    private readonly PaintedTexts painted = new();
    private readonly Strokes strokes = new();
    /// Letters came or went. The box also says that it changed once for each colour, later.
    private bool typedIn;
    private int version;

    /// The text and the word that the open list is for.
    private string listText = "";
    private int listStart, listEnd;

    /// The box and its problem list, to put in a form.
    public FrameworkElement View { get; }

    /// The newest check of the text (null until the first answer).
    public RulesCheck? Last { get; private set; }

    /// The rules are for this computer, so its files are offered.
    private readonly bool filesHere;

    public RuleEditor(IHelperApi helper, string mode, string box, string text, string placeholder, bool filesHere = true)
    {
        this.helper = helper;
        this.filesHere = filesHere;
        this.mode = mode;
        this.box = box;
        edit = new RichEditBox
        {
            AcceptsReturn = true, IsSpellCheckEnabled = false, IsTextPredictionEnabled = false, TextWrapping = TextWrapping.NoWrap,
            PlaceholderText = placeholder, MinHeight = 110, MaxHeight = 260, HorizontalAlignment = HorizontalAlignment.Stretch,
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas"), FontSize = 13,
            ClipboardCopyFormat = RichEditClipboardFormat.PlainText, DisabledFormattingAccelerators = DisabledFormattingAccelerators.All,
        };
        ScrollViewer.SetHorizontalScrollBarVisibility(edit, ScrollBarVisibility.Auto);
        edit.Document.SetText(TextSetOptions.None, text);
        popup = new Flyout
        {
            Content = list, Placement = FlyoutPlacementMode.BottomEdgeAlignedLeft, ShowMode = FlyoutShowMode.Transient,
            AreOpenCloseAnimationsEnabled = false, LightDismissOverlayMode = LightDismissOverlayMode.Off,
        };
        list.ItemClick += (_, e) => Accept(e.ClickedItem as ListViewItem);
        list.IsItemClickEnabled = true;
        timer = edit.DispatcherQueue.CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(250);
        timer.IsRepeating = false;
        timer.Tick += (_, _) => _ = Check();
        given = Lines(text);
        unshown = given;
        edit.SizeChanged += (_, e) =>
        {
            if (unshown is null || e.NewSize.Height <= 0) return;
            unshown = null;
            Forget(); // undo does not empty the box
        };
        edit.TextChanging += (_, e) => typedIn |= e.IsContentChanging;
        // All that is pasted, and not only where it is another text than before.
        edit.Paste += (_, _) => strokes.Lost();
        edit.TextChanged += (_, _) =>
        {
            labEvents++;
            if (applying || !typedIn) return;
            typedIn = false;
            if (Text() != stepped) strokes.Typed(Text());
            touched = true;
            Narrow();
            if (Text() != stepped) stepped = null;
            if (Text() == checkedText) return;
            typed = Text() != stepped;
            if (typed) painted.Typed(Text());
            timer.Stop();
            timer.Start();
        };
        edit.PreviewKeyDown += KeyDown;
        void PaintAgain()
        {
            strokes.Lost();
            if (Last is not null && Text() == checkedText) Paint(Last);
        }
        Ui.ThemeChanged(edit, PaintAgain);
        // The box puts all its text in one colour then.
        edit.IsEnabledChanged += (_, _) => edit.DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, PaintAgain);
        edit.Loaded += (_, _) => _ = Check();
        UndoSteps.InMenus(edit, Step, () => Left?.Invoke());
        View = Ui.Stack(4, edit, problems);
        View.Tag = new Editors.Holds(() => touched && Text() is var now && now != given ? now : null);
    }

    /// The Apps box, set on the Sites box: site lines use the tags its
    /// lines give, so this box is checked again when that one changes.
    public RuleEditor? Apps
    {
        get;
        set
        {
            field = value;
            if (value is not null) value.Checked += () => { if (appsChecked is not null && appsChecked != value.Text()) _ = Check(); };
        }
    }

    /// The text of this box was checked.
    public event Action? Checked;

    /// The person is no longer in this box.
    public event Action? Left;

    /// The Apps box's text at the last check of this one.
    private string? appsChecked;

    /// The text with \n between lines (the box keeps \r).
    public string Text()
    {
        if (unshown is not null) return unshown;
        edit.Document.GetText(TextGetOptions.None, out var t);
        return Lines(t);
    }

    private static string Lines(string t)
    {
        t = t.Replace("\r\n", "\n").Replace('\r', '\n');
        return t.EndsWith('\n') ? t[..^1] : t;
    }

    /// Adds a line at the end (from "Add app…" and the like).
    public void AddLine(string line)
    {
        var t = Text();
        SetText(t.Length == 0 ? line : t.TrimEnd('\n') + "\n" + line);
    }

    /// Nothing can be typed. Not IsReadOnly: that also refuses the colours.
    public bool Locked { set => edit.IsEnabled = !value; }

    /// An empty box gets the first line of version 2, and typing goes on below it.
    public void BeginHiss()
    {
        if (unshown is not null) SetText(Hiss.Header + "\n");
        else
        {
            // This can be undone, and what was there before it.
            strokes.Lost();
            edit.Document.GetRange(0, Text().Length).Text = Hiss.Header + "\r";
            touched = true;
            _ = Check();
        }
        edit.Document.Selection.SetRange(int.MaxValue, int.MaxValue);
    }

    /// What was in the box until now cannot come back with undo.
    public void Forget() => edit.Document.ClearUndoRedoHistory();

    /// Puts another text in the box (from a form for one of its lines).
    public void SetText(string text)
    {
        strokes.Lost();
        edit.Document.SetText(TextSetOptions.None, text);
        if (unshown is not null) unshown = Lines(text);
        typed = false;
        touched = true;
        _ = Check();
    }

    /// Gives rules in version 2 the usual form. Other text stays, and so does
    /// one that was changed while the helper worked.
    public async Task Tidy()
    {
        var text = Text();
        if (!InHiss(text)) return;
        string tidy;
        try { tidy = Hiss.Boxed(await helper.FormatRulesAsync(text)); }
        catch (Exception e)
        {
            problems.Children.Insert(0, Ui.Note(Tr.F($"Not formatted: {Format.Sentence(e.Message)}")));
            return;
        }
        if (tidy == text || text != Text()) return;
        var at = edit.Document.Selection.StartPosition;
        // This can be undone.
        strokes.Lost();
        edit.Document.GetRange(0, text.Length).Text = tidy;
        at = Math.Min(at, tidy.Length);
        edit.Document.Selection.SetRange(at, at);
        typed = false;
    }

    private bool InHiss(string text) => mode != RulesText.ModeApps && Hiss.Is(text);

    /// Enter keeps the line's indent and Tab types two spaces, or moves the
    /// chosen lines, where the rules are in version 2. Shift+Tab leaves the box.
    private bool HissKey(VirtualKey key, bool ctrl)
    {
        if (key is not (VirtualKey.Enter or VirtualKey.Tab or VirtualKey.I)) return false;
        var shift = Down(VirtualKey.Shift);
        if (ctrl != (key == VirtualKey.I) || Down(VirtualKey.Menu) || (key == VirtualKey.Tab && shift) || (key == VirtualKey.I && !shift)) return false;
        var text = Text();
        if (!InHiss(text)) return false;
        if (key == VirtualKey.I)
        {
            _ = Tidy();
            return true;
        }
        var selection = edit.Document.Selection;
        var (from, to) = (Math.Min(selection.StartPosition, text.Length), Math.Min(selection.EndPosition, text.Length));
        if (key == VirtualKey.Tab && to > from)
        {
            var starts = Hiss.LineStarts(text, from, to);
            for (var i = starts.Count - 1; i >= 0; i--) edit.Document.GetRange(starts[i], starts[i]).Text = "  ";
            selection.SetRange(from + 2, to + 2 * starts.Count);
            return true;
        }
        var add = key == VirtualKey.Tab ? "  " : "\r" + Hiss.Indent(text, from);
        edit.Document.GetRange(from, to).Text = add;
        selection.SetRange(from + add.Length, from + add.Length);
        selection.ScrollIntoView(PointOptions.None);
        return true;
    }

    private static bool Down(VirtualKey key) =>
        Microsoft.UI.Input.InputKeyboardSource.GetKeyStateForCurrentThread(key).HasFlag(Windows.UI.Core.CoreVirtualKeyStates.Down);

    /// Checks the text now (before a save) and returns the first error as
    /// "Line 3 (Apps): …", or null when every line is fine.
    public async Task<string?> Problem()
    {
        var r = await Ask(Text(), null);
        return RulesText.FirstError(r, box);
    }

    private async Task<RulesCheck> Ask(string text, int? cursor)
    {
        try
        {
            return await helper.CheckRulesAsync(text, mode, Apps?.Text(), cursor);
        }
        catch (Exception)
        {
            // A helper from before the rules check, or none: the app's own small check.
            return RulesText.Local(text, mode, cursor);
        }
    }

    private async Task Check()
    {
        // Pasted below the one that the box had: once is enough.
        if (unshown is null && mode != RulesText.ModeApps && Text() != stepped && Hiss.SecondHeader(Text()) is > 0 and var second) edit.Document.GetRange(0, second).Text = "";
        var text = Text();
        var mine = ++version;
        appsChecked = Apps?.Text();
        var cursor = typed || wantList ? edit.Document.Selection.StartPosition : (int?)null;
        var r = await Ask(text, cursor);
        if (mine != version || text != Text()) return; // typed on meanwhile: a newer check follows
        checkedText = text;
        Last = r;
        // Painted again, nothing could be redone: only where its colours are others now.
        var dark = edit.ActualTheme == ElementTheme.Dark;
        if (text == stepped && painted.IsRight(text, r.Look(dark))) strokes.Right(text, Inks(text, r, dark));
        else Paint(r);
        stepped = null;
        ShowProblems(r);
        if (typed || wantList) ShowList(text, r.Completion, asked: wantList);
        typed = wantList = false;
        Checked?.Invoke();
    }

    private static readonly Dictionary<string, (uint light, uint dark)> Colours = new()
    {
        [RulePart.Keyword] = (0xAF00DB, 0xC586C0),
        [RulePart.Negate] = (0xCD3131, 0xF48771),
        [RulePart.Wildcard] = (0x795E26, 0xDCDCAA),
        [RulePart.Regex] = (0x811F3F, 0xD16969),
        [RulePart.Number] = (0x098658, 0xB5CEA8),
        [RulePart.Path] = (0xA31515, 0xCE9178),
        [RulePart.Name] = (0x267F99, 0x4EC9B0),
        [RulePart.Domain] = (0x001080, 0x9CDCFE),
        [RulePart.Comment] = (0x008000, 0x6A9955),
        [RulePart.Action] = (0xAF00DB, 0xC586C0),
        [RulePart.Trigger] = (0xAF00DB, 0xC586C0),
        [RulePart.Fact] = (0x795E26, 0xDCDCAA),
        [RulePart.Function] = (0x795E26, 0xDCDCAA),
        [RulePart.Type] = (0x795E26, 0xDCDCAA),
        [RulePart.Argument] = (0x267F99, 0x4EC9B0),
        [RulePart.Variable] = (0x0451A5, 0x4FC1FF),
        [RulePart.Text] = (0xA31515, 0xCE9178),
        [RulePart.Escape] = (0x811F3F, 0xD7BA7D),
        [RulePart.Mistake] = (0xC42B1C, 0xFF99A4),
    };

    private static Color Rgb(int v) => Color.FromArgb(255, (byte)(v >> 16), (byte)(v >> 8), (byte)v);

    /// Colours the parts and underlines marked stretches with a wavy line
    /// in the problem's colour. Only where the box does not have that yet.
    private int labEvents, labStrokes;
    private double labPaint;
    internal static void LabWrite(string what) => System.IO.File.AppendAllText(System.IO.Path.Combine(System.IO.Path.GetTempPath(), "snake-lab.txt"), what + "\n");
    internal async void LabStart()
    {
        edit.Focus(FocusState.Programmatic);
        var beat = System.Diagnostics.Stopwatch.StartNew();
        double longest = 0;
        var timer2 = edit.DispatcherQueue.CreateTimer();
        timer2.Interval = TimeSpan.FromMilliseconds(5);
        timer2.Tick += (_, _) => { longest = Math.Max(longest, beat.Elapsed.TotalMilliseconds); beat.Restart(); };
        timer2.Start();
        async Task Idle() { int was; do { was = labEvents; await Task.Delay(1200); } while (was != labEvents); }
        foreach (var n in new[] { 100, 1000, 3000, 5000 })
        {
            string Rule(int i) => (i % 4) switch { 0 => $"drop:ads{i}.example.com", 1 => $"*.site{i}.example.net", 2 => $"cidr:10.{i / 250 % 250}.{i % 250}.0/24", _ => $"shop{i}.example.org" };
            labPaint = 0;
            SetText(string.Join("\n", Enumerable.Range(0, n).Select(Rule)));
            await Idle();
            LabWrite($"step {n} rules: first paint {labPaint:F0} ms, strokes {labStrokes}, right {LabRight()}");
            edit.Document.Selection.SetRange(int.MaxValue, int.MaxValue);
            edit.Document.Selection.ScrollIntoView(PointOptions.None);
            await Idle();
            foreach (var what in new[] { "x", "x", "\rdrop:z", "(mid)a", "(redo)", "(undo)", "(undo)" })
            {
                (labEvents, labPaint, longest, labStrokes) = (0, 0, 0, 0);
                if (what == "(undo)") Step(true); else if (what == "(redo)") Step(false);
                else if (what == "(mid)a") { edit.Document.Selection.SetRange(5, 5); edit.Document.Selection.TypeText("a"); }
                else edit.Document.Selection.TypeText(what);
                await Idle();
                LabWrite($"step   {n} {what.Replace('\r', '|')}: longest stop {longest:F0} ms, paint {labPaint:F0} ms, strokes {labStrokes}, events {labEvents}, letters {Text().Length}, right {LabRight()}");
            }
            edit.Document.Selection.SetRange(int.MaxValue, int.MaxValue);
            if (n == 1000) { LabWrite("step done"); await Task.Delay(20000); }
        }
        LabWrite("step all");
    }

    /// Every 7th letter looks as the check says.
    private bool LabRight()
    {
        var t = Text();
        var inks = Inks(t, Last!, edit.ActualTheme == ElementTheme.Dark);
        for (var i = 0; i < t.Length; i += 1 + t.Length / 3000)
        {
            if (t[i] == '\n') continue;
            var c = edit.Document.GetRange(i, i + 1).CharacterFormat.ForegroundColor;
            if ((uint)(c.R << 16 | c.G << 8 | c.B) != inks[i].Rgb) { LabWrite($"step WRONG at {i}"); return false; }
        }
        return true;
    }

    private void Paint(RulesCheck r)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        PaintLab(r);
        labPaint += clock.Elapsed.TotalMilliseconds;
    }

    private void PaintLab(RulesCheck r)
    {
        var dark = edit.ActualTheme == ElementTheme.Dark;
        var text = Text();
        painted.Painted(text, r.Look(dark));
        applying = true;
        try { var all = strokes.To(text, Inks(text, r, dark)); labStrokes = all.Count; UndoSteps.Draw(edit.Document, all); }
        finally { applying = false; }
    }

    /// How each letter has to look.
    private static Ink[] Inks(string text, RulesCheck r, bool dark)
    {
        var all = new Ink[text.Length];
        Array.Fill(all, new Ink(dark ? 0xFFFFFFu : 0u));
        var starts = new List<int> { 0 };
        for (var i = 0; i < text.Length; i++) if (text[i] == '\n') starts.Add(i + 1);
        foreach (var line in r.Lines)
        {
            if (line.Line < 1 || line.Line > starts.Count) continue;
            var at = starts[line.Line - 1];
            Span<Ink> Of(RulePart p) => all.AsSpan(Math.Clamp(at + p.Start, 0, all.Length)..Math.Clamp(at + p.Start + Math.Max(p.Len, 0), 0, all.Length));
            foreach (var p in line.Parts)
                if (p.Len > 0 && Colours.TryGetValue(p.Kind, out var c))
                    Of(p).Fill(new Ink(dark ? c.dark : c.light, Bold: p.Kind == RulePart.Action));
            if (line.Mark is { Len: > 0 } m && (line.Error ?? line.Warning) is not null)
            {
                // A wavy line takes the text's colour: red for errors, orange for warnings.
                var problem = line.Error is not null ? (dark ? 0xFF99A4u : 0xC42B1Cu) : (dark ? 0xFCE100u : 0x9D5D00u);
                foreach (ref var ink in Of(m)) ink = ink with { Rgb = problem, Wavy = true };
            }
        }
        return all;
    }

    private void ShowProblems(RulesCheck r)
    {
        problems.Children.Clear();
        foreach (var line in r.Lines.Where(l => !string.IsNullOrEmpty(l.Error) || !string.IsNullOrEmpty(l.Warning)).Take(8))
        {
            var error = !string.IsNullOrEmpty(line.Error);
            var row = Ui.Across(6,
                new FontIcon { Glyph = error ? Ui.Glyph.Error : Ui.Glyph.Warning, FontSize = 12 }.Ink(error ? "SystemFillColorCriticalBrush" : "SystemFillColorCautionBrush"),
                Ui.Note(Tr.F($"Line {line.Line}: {Format.Sentence(error ? line.Error! : line.Warning!)}")));
            problems.Children.Add(row);
        }
    }

    /// The suggestions: the helper's, with this computer's folders and
    /// programs first after a Windows path.
    private void ShowList(string text, RuleCompletion? c, bool asked)
    {
        list.Items.Clear();
        // Nobody types here any more.
        if (edit.FocusState == FocusState.Unfocused) { popup.Hide(); return; }
        if (c is null || c.Start < 0 || c.End > text.Length || c.Start > c.End) { popup.Hide(); return; }
        var items = new List<RuleItem>(filesHere ? Paths(text[c.Start..c.End]) : []);
        items.AddRange(c.Items.Where(i => items.All(x => !x.Text.Equals(i.Text, StringComparison.OrdinalIgnoreCase))));
        foreach (var it in items.Take(30))
        {
            var row = Ui.Stack(0, new TextBlock { Text = it.Text, FontFamily = edit.FontFamily }, Ui.Note(Tr.Said(it.Detail ?? "")));
            list.Items.Add(new ListViewItem { Content = row, Tag = it, Padding = new Thickness(10, 4, 10, 4) });
        }
        if (list.Items.Count == 0) { popup.Hide(); return; }
        (listText, listStart, listEnd) = (text, c.Start, c.End);
        // A site that only contains what is typed is not selected: Enter
        // after a finished example.com must not make it www.example.com.
        var fits = c.End > c.Start ? RuleCompletion.GoesOn(items[0], text[c.Start..c.End]) : !RuleCompletion.NewLineFits(text, c.End);
        list.SelectedIndex = asked || fits ? 0 : -1;
        edit.Document.Selection.GetRect(PointOptions.ClientCoordinates, out var rect, out _);
        popup.ShowAt(edit, new FlyoutShowOptions
        {
            Position = new Windows.Foundation.Point(rect.X, rect.Y + rect.Height + 4), ShowMode = FlyoutShowMode.Transient, Placement = FlyoutPlacementMode.BottomEdgeAlignedLeft,
        });
    }

    /// Folders and .exe files that go on from a typed Windows path.
    private static IEnumerable<RuleItem> Paths(string typed)
    {
        if (!(typed.Length >= 3 && char.IsAsciiLetter(typed[0]) && typed[1] == ':' && typed[2] is '\\' or '/') && !typed.StartsWith(@"\\")) return [];
        try
        {
            var cut = typed.LastIndexOfAny(['\\', '/']);
            var dir = typed[..(cut + 1)];
            var start = typed[(cut + 1)..];
            if (!Directory.Exists(dir)) return [];
            var found = new List<RuleItem>();
            foreach (var d in Directory.EnumerateDirectories(dir, start + "*").Take(40))
                found.Add(new RuleItem { Text = dir + Path.GetFileName(d) + "\\", Detail = "folder", Kind = RuleItem.Path });
            foreach (var f in Directory.EnumerateFiles(dir, start + "*.exe").Take(40))
                found.Add(new RuleItem { Text = dir + Path.GetFileName(f), Detail = "program", Kind = RuleItem.Path });
            return found.OrderBy(i => i.Text, StringComparer.OrdinalIgnoreCase).Take(20);
        }
        catch (Exception)
        {
            return [];
        }
    }

    /// While the rules are checked again, the open list keeps only what goes
    /// on from the word as it is now: Enter must not pick a suggestion made
    /// for an older text.
    private void Narrow()
    {
        if (!popup.IsOpen) return;
        var text = Text();
        if (text == listText) return;
        var selection = edit.Document.Selection;
        var at = selection.StartPosition;
        // Typed at the word: what is in front of it and behind it is as before.
        if (selection.EndPosition != at || at < listStart || at > text.Length
            || !text.AsSpan(0, listStart).SequenceEqual(listText.AsSpan(0, listStart)) || !text.AsSpan(at).SequenceEqual(listText.AsSpan(listEnd)))
        {
            popup.Hide();
            return;
        }
        var word = text[listStart..at];
        for (var i = list.Items.Count - 1; i >= 0; i--)
            if (list.Items[i] is ListViewItem { Tag: RuleItem it } && !RuleCompletion.GoesOn(it, word)) list.Items.RemoveAt(i);
        if (list.Items.Count == 0) { popup.Hide(); return; }
        (listText, listEnd) = (text, at);
        list.SelectedIndex = word.Length > 0 ? Math.Max(list.SelectedIndex, 0) : -1;
    }

    private void Accept(ListViewItem? item)
    {
        if (item?.Tag is not RuleItem it) return;
        popup.Hide();
        if (Text() != listText) return;
        var range = edit.Document.GetRange(listStart, listEnd);
        range.Text = it.Text;
        edit.Document.Selection.SetRange(listStart + it.Text.Length, listStart + it.Text.Length);
        edit.Focus(FocusState.Programmatic);
        // A rule word, an option or a folder usually goes on: offer what comes next.
        if (it.Text.EndsWith(':') || it.Text.EndsWith('=') || it.Text.EndsWith('(') || it.Text.EndsWith('[') || it.Text.EndsWith(';') || it.Kind == RuleItem.Value || it.Text.EndsWith('\\') || it.Text.EndsWith('.')) wantList = true;
    }

    /// Undo or redo: the text changes with each step.
    private void Step(bool back)
    {
        popup.Hide();
        if (!UndoSteps.Take(edit.Document, back, Text)) return;
        stepped = Text();
        strokes.Lost();
        typed = wantList = false;
        timer.Stop();
        timer.Start(); // also where it is the checked text again
    }

    private void KeyDown(object sender, KeyRoutedEventArgs e)
    {
        if (UndoSteps.Asked(e.Key) is { } back)
        {
            Step(back);
            e.Handled = true;
            return;
        }
        var ctrl = Down(VirtualKey.Control);
        if (ctrl && e.Key == VirtualKey.Space)
        {
            // Ctrl+Space: suggestions now.
            wantList = true;
            _ = Check();
            e.Handled = true;
            return;
        }
        if (popup.IsOpen && list.Items.Count > 0) ListKey(e);
        if (!e.Handled) e.Handled = HissKey(e.Key, ctrl);
    }

    /// A key while the suggestions show.
    private void ListKey(KeyRoutedEventArgs e)
    {
        switch (e.Key)
        {
            case VirtualKey.Down:
                list.SelectedIndex = (list.SelectedIndex + 1) % list.Items.Count;
                list.ScrollIntoView(list.SelectedItem);
                e.Handled = true;
                break;
            case VirtualKey.Up:
                list.SelectedIndex = list.SelectedIndex > 0 ? list.SelectedIndex - 1 : list.Items.Count - 1;
                list.ScrollIntoView(list.SelectedItem);
                e.Handled = true;
                break;
            case VirtualKey.Enter or VirtualKey.Tab:
                Narrow(); // the text may be newer than its event
                if (!popup.IsOpen || edit.Document.Selection.Length != 0 || edit.Document.Selection.StartPosition != listEnd || (e.Key == VirtualKey.Enter && list.SelectedIndex < 0))
                {
                    popup.Hide();
                    break;
                }
                Accept((list.SelectedItem ?? list.Items[0]) as ListViewItem);
                e.Handled = true;
                break;
            case VirtualKey.Escape:
                popup.Hide();
                e.Handled = true;
                break;
        }
    }

    /// For screenshots: puts the cursor at the end and shows the list.
    public void SuggestAtEnd()
    {
        var at = Text().Length;
        edit.Focus(FocusState.Programmatic);
        edit.Document.Selection.SetRange(at, at);
        wantList = true;
        _ = Check();
    }
}
