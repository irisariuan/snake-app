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
        edit.TextChanging += (_, e) => { labChanging++; labContent |= e.IsContentChanging; };
        edit.TextChanged += (_, _) =>
        {
            labEvents++;
            if (labNew) { if (!labContent) return; labContent = false; }
            var clock = System.Diagnostics.Stopwatch.StartNew();
            LabChanged();
            labEventTime += clock.Elapsed.TotalMilliseconds;
        };
        void LabChanged()
        {
            if (applying) return;
            touched = true;
            Narrow();
            if (Text() != stepped) stepped = null;
            if (Text() == checkedText) return;
            typed = Text() != stepped;
            if (typed) painted.Typed(Text());
            timer.Stop();
            timer.Start();
        }
        edit.PreviewKeyDown += KeyDown;
        void PaintAgain() { if (Last is not null && Text() == checkedText) Paint(Last); }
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
        var labClock = System.Diagnostics.Stopwatch.StartNew();
        var r = await Ask(text, cursor);
        labAsk = labClock.Elapsed.TotalMilliseconds;
        if (mine != version || text != Text()) return; // typed on meanwhile: a newer check follows
        checkedText = text;
        Last = r;
        // Painted again, nothing could be redone: only where its colours are others now.
        if (text != stepped || !painted.IsRight(text, r.Look(edit.ActualTheme == ElementTheme.Dark))) Paint(r);
        stepped = null;
        ShowProblems(r);
        if (typed || wantList) ShowList(text, r.Completion, asked: wantList);
        typed = wantList = false;
        Checked?.Invoke();
    }

    private static readonly Dictionary<string, (Color light, Color dark)> Colours = new()
    {
        [RulePart.Keyword] = (Rgb(0xAF00DB), Rgb(0xC586C0)),
        [RulePart.Negate] = (Rgb(0xCD3131), Rgb(0xF48771)),
        [RulePart.Wildcard] = (Rgb(0x795E26), Rgb(0xDCDCAA)),
        [RulePart.Regex] = (Rgb(0x811F3F), Rgb(0xD16969)),
        [RulePart.Number] = (Rgb(0x098658), Rgb(0xB5CEA8)),
        [RulePart.Path] = (Rgb(0xA31515), Rgb(0xCE9178)),
        [RulePart.Name] = (Rgb(0x267F99), Rgb(0x4EC9B0)),
        [RulePart.Domain] = (Rgb(0x001080), Rgb(0x9CDCFE)),
        [RulePart.Comment] = (Rgb(0x008000), Rgb(0x6A9955)),
        [RulePart.Action] = (Rgb(0xAF00DB), Rgb(0xC586C0)),
        [RulePart.Trigger] = (Rgb(0xAF00DB), Rgb(0xC586C0)),
        [RulePart.Fact] = (Rgb(0x795E26), Rgb(0xDCDCAA)),
        [RulePart.Function] = (Rgb(0x795E26), Rgb(0xDCDCAA)),
        [RulePart.Type] = (Rgb(0x795E26), Rgb(0xDCDCAA)),
        [RulePart.Argument] = (Rgb(0x267F99), Rgb(0x4EC9B0)),
        [RulePart.Variable] = (Rgb(0x0451A5), Rgb(0x4FC1FF)),
        [RulePart.Text] = (Rgb(0xA31515), Rgb(0xCE9178)),
        [RulePart.Escape] = (Rgb(0x811F3F), Rgb(0xD7BA7D)),
        [RulePart.Mistake] = (Rgb(0xC42B1C), Rgb(0xFF99A4)),
    };

    private static Color Rgb(int v) => Color.FromArgb(255, (byte)(v >> 16), (byte)(v >> 8), (byte)v);

    /// Colours the parts and underlines marked stretches with a wavy line
    /// in the problem's colour.
    private void Paint(RulesCheck r)
    {
        var clock = System.Diagnostics.Stopwatch.StartNew();
        PaintLab(r);
        labPaint += clock.Elapsed.TotalMilliseconds;
        labParts = r.Lines.Sum(l => l.Parts.Count);
    }

    private void PaintLab(RulesCheck r)
    {
        var dark = edit.ActualTheme == ElementTheme.Dark;
        var plain = dark ? Colors.White : Colors.Black;
        var text = Text();
        var starts = new List<int> { 0 };
        for (var i = 0; i < text.Length; i++) if (text[i] == '\n') starts.Add(i + 1);
        var doc = edit.Document;
        painted.Painted(text, r.Look(dark));
        applying = true;
        doc.BatchDisplayUpdates();
        try
        {
            UndoSteps.AsOne(doc, Colour);
        }
        finally
        {
            doc.ApplyDisplayUpdates();
            applying = false;
        }

        void Colour()
        {
            var all = doc.GetRange(0, int.MaxValue);
            all.CharacterFormat.ForegroundColor = plain;
            all.CharacterFormat.Underline = UnderlineType.None;
            all.CharacterFormat.Bold = FormatEffect.Off;
            foreach (var line in r.Lines)
            {
                if (line.Line < 1 || line.Line > starts.Count) continue;
                var at = starts[line.Line - 1];
                foreach (var p in line.Parts)
                    if (p.Len > 0 && Colours.TryGetValue(p.Kind, out var c))
                    {
                        var format = doc.GetRange(at + p.Start, at + p.Start + p.Len).CharacterFormat;
                        format.ForegroundColor = dark ? c.dark : c.light;
                        if (p.Kind == RulePart.Action) format.Bold = FormatEffect.On;
                    }
                if (line.Mark is { Len: > 0 } m && (line.Error ?? line.Warning) is not null)
                {
                    var range = doc.GetRange(at + m.Start, at + m.Start + m.Len);
                    range.CharacterFormat.Underline = UnderlineType.Wave;
                    // A wavy line takes the text's colour: red for errors, orange for warnings.
                    range.CharacterFormat.ForegroundColor = line.Error is not null ? (dark ? Rgb(0xFF99A4) : Rgb(0xC42B1C)) : (dark ? Rgb(0xFCE100) : Rgb(0x9D5D00));
                }
            }
        }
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

    private int labEvents, labChanging, labParts;
    private double labEventTime, labPaint, labAsk;
    private bool labContent, labNew;
    internal static void LabWrite(string what) => System.IO.File.AppendAllText(System.IO.Path.Combine(System.IO.Path.GetTempPath(), "snake-lab.txt"), what + "\n");
    internal async void LabStart()
    {
        edit.Focus(FocusState.Programmatic);
        async Task Idle() { int was; do { was = labEvents; await Task.Delay(700); } while (was != labEvents); }
        var doc = edit.Document;
        applying = true;
        labNew = true;
        string Rule(int i) => (i % 4) switch { 0 => $"drop:ads{i}.example.com", 1 => $"*.site{i}.example.net", 2 => $"cidr:10.{i / 250 % 250}.{i % 250}.0/24", _ => $"shop{i}.example.org" };
        foreach (var n in new[] { 1000, 4000 })
        {
            var text = string.Join("\r", Enumerable.Range(0, n).Select(Rule));
            async Task Try(string name, Action<int, int> one, int ops = 1000, Action? before = null, Action? after = null, int from = 0)
            {
                doc.SetText(TextSetOptions.None, text);
                doc.ClearUndoRedoHistory();
                await Idle();
                labChanging = labEvents = 0;
                var c = System.Diagnostics.Stopwatch.StartNew();
                before?.Invoke();
                for (var k = 0; k < ops; k++) { var at = from + k * 20; one(at, at + 10); }
                var mid = c.Elapsed.TotalMilliseconds;
                after?.Invoke();
                var end = c.Elapsed.TotalMilliseconds;
                await Idle();
                LabWrite($"step {n} {name}: {ops} ops {mid:F0} ms, end {end - mid:F0} ms, until idle {c.Elapsed.TotalMilliseconds - 700:F0} ms, events {labEvents}");
            }
            void Batch() => doc.BatchDisplayUpdates();
            void Unbatch() => doc.ApplyDisplayUpdates();
            var red = Colors.Red;
            void Plain(int a, int b) => doc.GetRange(a, b).CharacterFormat.ForegroundColor = red;
            await Try("only GetRange", (a, b) => doc.GetRange(a, b), 1000, Batch, Unbatch);
            await Try("read format", (a, b) => { _ = doc.GetRange(a, b).CharacterFormat.ForegroundColor; }, 1000, Batch, Unbatch);
            await Try("batch+group", Plain, 1000, () => { Batch(); doc.BeginUndoGroup(); }, () => { doc.EndUndoGroup(); Unbatch(); });
            await Try("batch", Plain, 1000, Batch, Unbatch);
            await Try("batch, 250 ops", Plain, 250, Batch, Unbatch);
            await Try("batch, at 15000", Plain, 250, Batch, Unbatch, 15000);
            await Try("nothing", Plain);
            var limit = doc.UndoLimit;
            await Try("batch, no undo", Plain, 1000, () => { doc.UndoLimit = 0; Batch(); }, () => { Unbatch(); doc.UndoLimit = limit; });
            ITextRange? range = null;
            await Try("one range", (a, b) => { range!.SetRange(a, b); range.CharacterFormat.ForegroundColor = red; }, 1000, () => { Batch(); range = doc.GetRange(0, 0); }, Unbatch);
            ITextCharacterFormat? format = null;
            await Try("clone", (a, b) => { range!.SetRange(a, b); range.CharacterFormat = format; }, 1000, () => { Batch(); range = doc.GetRange(0, 0); format = range.CharacterFormat.GetClone(); format.ForegroundColor = red; }, Unbatch);
            await Try("collapsed", Plain, 1000, () => { edit.Visibility = Visibility.Collapsed; edit.UpdateLayout(); Batch(); }, () => { Unbatch(); edit.Visibility = Visibility.Visible; });
            var rtf = new System.Text.StringBuilder("{\\rtf1\\ansi\\uc0{\\colortbl;\\red255\\green0\\blue0;\\red0\\green0\\blue255;}");
            foreach (var l in text.Split('\r')) rtf.Append("{\\cf1 ").Append(l[..3]).Append("}{\\cf2\\b ").Append(l[3..]).Append("}\\par\n");
            rtf.Append('}');
            await Try("rtf whole", (_, _) => doc.SetText(TextSetOptions.FormatRtf, rtf.ToString()), 1, Batch, Unbatch);
            doc.GetText(TextGetOptions.None, out var got);
            LabWrite($"step rtf text {got.Length} of {text.Length}, font {doc.GetRange(0, 1).CharacterFormat.Name} {doc.GetRange(0, 1).CharacterFormat.Size}");
            await Try("rtf range", (_, _) => doc.GetRange(0, int.MaxValue).SetText(TextSetOptions.FormatRtf, rtf.ToString()), 1, Batch, Unbatch);
        }
        LabWrite("step done");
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
