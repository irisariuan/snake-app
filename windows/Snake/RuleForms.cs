using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Documents;
using Microsoft.UI.Xaml.Media;
using SnakeKit;

namespace Snake;

/// What rules changed, and what they would have done with a request.
internal static class RuleViews
{
    internal static string Older => Tr.T("The Snake that runs the policies is older and cannot make rules from requests. Update it first.");

    internal static TextBlock Code(string text) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true, FontFamily = new FontFamily("Cascadia Mono, Consolas"), FontSize = 12,
    };

    private static string Short(string line) => (line.Length > 200 ? line[..200] + "…" : line).ControlsShown();

    /// What was changed of a message, part by part.
    public static StackPanel Changes(List<MessageChange> changes)
    {
        var all = Ui.Stack(8);
        foreach (var c in changes)
        {
            all.Children.Add(Ui.Heading(Tr.F($"Changed: {c.Title}")));
            all.Children.Add(Lines(c.Lines));
            if (c.Cut) all.Children.Add(Ui.Note(Tr.T("Only the start of the body is known, so more of it may have changed.")));
        }
        return all;
    }

    /// Each line is several controls: many are shown only when asked for.
    private static StackPanel Lines(List<MessageChange.Line> lines)
    {
        const int First = 100;
        var rows = Ui.Stack(0, [.. lines.Take(First).Select(Line)]);
        if (lines.Count <= First) return rows;
        Button more = null!;
        more = Ui.Button(Tr.T("Show all"), null, () =>
        {
            rows.Children.Remove(more);
            foreach (var l in lines.Skip(First)) rows.Children.Add(Line(l));
        });
        rows.Children.Add(more);
        return rows;
    }

    /// Red with − is what came, green with + what was passed on.
    private static FrameworkElement Line(MessageChange.Line l)
    {
        if (l.Kind == MessageChange.Skip) return Ui.Note(l.Count == 1 ? Tr.T("1 line is the same") : Tr.F($"{l.Count} lines are the same"));
        if (l.Kind == MessageChange.More) return Ui.Note(Tr.T("There are more changes than can be shown."));
        var (old, neu) = (l.Kind == MessageChange.Old, l.Kind == MessageChange.New);
        var tint = Ui.Rgb(old ? 0xE53935u : 0x43A047u);
        SolidColorBrush Tint(byte a) => new(Windows.UI.Color.FromArgb(a, tint.R, tint.G, tint.B));
        var text = Code(l.Text);
        if (old || neu)
        {
            var marks = new TextHighlighter { Background = Tint(0x70), Foreground = Ui.Brush("TextFillColorPrimaryBrush") };
            foreach (var (start, length) in l.Marks) marks.Ranges.Add(new TextRange(start, length));
            if (marks.Ranges.Count > 0) text.TextHighlighters.Add(marks);
        }
        var sign = Code(old ? "−" : neu ? "+" : " ");
        sign.IsTextSelectionEnabled = false;
        if (old || neu) AutomationProperties.SetName(sign, old ? Tr.T("Before") : Tr.T("After"));
        var row = Ui.Lead(sign, text);
        row.Padding = new Thickness(4, 1, 4, 1);
        if (old || neu) row.Background = Tint(0x20);
        return row;
    }

    /// What rules would have done with a request. texts are the lines they
    /// were tried as, content the content rules. only: this line alone is
    /// spoken of (null: all that are about the request).
    public static StackPanel Trial(RuleTrial t, List<string> texts, List<ContentRule> content, int? only)
    {
        var outcome = Ui.Heading(t.Outcome);
        outcome.TextWrapping = TextWrapping.Wrap;
        if (t.IsBlocked) outcome.Foreground = Ui.Brush("SystemFillColorCriticalBrush");
        var all = Ui.Stack(8, outcome);
        void Say(string text, RuleTrial.Line l)
        {
            var words = Ui.Note(l.Words);
            if (l.IsWrong) words.Foreground = Ui.Brush("SystemFillColorCriticalBrush");
            var line = Code(Short(text));
            line.MaxLines = 2;
            all.Children.Add(Ui.Stack(2, line, words));
        }
        foreach (var (i, l) in t.Lines.Take(texts.Count).Index())
            if (only is null ? l.Counts : only == i) Say(texts[i], l);
        if (only is null)
            foreach (var (i, l) in t.Content.Take(content.Count).Index())
                if (l.Counts) Say(content[i].Title, l);
        if (t.Changes.Count > 0) all.Children.Add(Changes(t.Changes));
        foreach (var note in t.Notes) all.Children.Add(Ui.Note(note));
        all.Children.Add(Ui.Note(Tr.T("This is worked out here from what was kept. Nothing is sent.")));
        return all;
    }

    /// Choices of which each carries its raw word.
    internal static ComboBox Choice(string header, IEnumerable<string> values, Func<string, string> text)
    {
        var box = new ComboBox { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch, SelectedIndex = -1 };
        foreach (var v in values) box.Items.Add(new ComboBoxItem { Content = text(v), Tag = v });
        box.SelectedIndex = 0;
        return box;
    }

    internal static string Picked(ComboBox box) => (box.SelectedItem as ComboBoxItem)?.Tag as string ?? "";
}

/// A rule made from a request, with what it would have done with it.
internal sealed class NewRuleDialog
{
    private readonly AppModel model;
    private readonly Exchange exchange;
    /// The policy that took the connection (null: none, or not known any more).
    private readonly int? took;
    private readonly List<Policy> policies;

    private readonly ComboBox kind = RuleViews.Choice(Tr.T("What it does"), RuleForm.Kinds, RuleForm.KindText);
    private readonly TextBlock kindNote = Ui.Note(""), wideNote = Ui.Note("");
    private readonly RadioButtons whole = new() { Header = Tr.T("Which requests"), Items = { Tr.T("This address"), Tr.T("The whole site") }, SelectedIndex = 0 };
    private readonly CheckBox method;
    private readonly ComboBox direction = RuleViews.Choice(Tr.T("Look at"), ContentRule.Directions.Reverse(), ContentRule.DirectionText);
    private readonly ComboBox what = RuleViews.Choice(Tr.T("Change"), RuleForm.Whats, RuleForm.WhatText);
    private readonly TextBox find = Ui.Typed("", ""), to = Ui.Typed("", "");
    private readonly CheckBox remove = new() { Content = Tr.T("Take it out") };
    private readonly TextBlock fieldNote = Ui.Note(Tr.T("Name a field in a field with a dot, as in user.name."));
    private readonly StackPanel change, answer;
    private readonly TextBox status = Ui.Typed(Tr.T("Status"), "", "200"), type = Ui.Typed(Tr.T("Content type (empty: automatic)"), "", "text/html"),
        headers = Ui.Typed(Tr.T("Headers"), "", "X-Test: 1", 60);
    private readonly CodeBox body;
    private readonly ComboBox into = new() { Header = Tr.T("Save in"), PlaceholderText = Tr.T("Choose a policy"), HorizontalAlignment = HorizontalAlignment.Stretch };
    private readonly TextBlock heldNote = Ui.Note(Tr.T("The rules of this policy wait for your yes in its MITM tab, and this one waits with them."));
    private readonly TextBlock otherNote = Ui.Note(Tr.T("Another policy, or none, took the connection of this request. A rule counts only for the connections that its policy takes."));
    private readonly TextBlock line = RuleViews.Code("");
    private readonly InfoBar warning = new() { Severity = InfoBarSeverity.Warning, IsClosable = false }, wrong = new() { Severity = InfoBarSeverity.Error, IsClosable = false };
    private readonly StackPanel trial = Ui.Stack(8);
    private readonly InfoBar problem = Editors.Problem();
    private readonly ContentDialog dialog;

    private MadeRule made = new();
    /// The site's answer, as the helper gave it: the boxes show it.
    private FakeResponse? answered;
    private int round;

    private NewRuleDialog(XamlRoot root, AppModel model, Exchange e, int? policy)
    {
        (this.model, exchange, policies) = (model, e, [.. model.Config.Policies]);
        took = policies.Exists(p => p.Id == policy) ? policy : null;
        method = new CheckBox { Content = Tr.F($"Only {e.ShownMethod} requests") };
        bool Takes(Policy p) => !p.IsInHiss() || model.Status?.Knows(Hiss.InMitm) != false;
        foreach (var p in policies) into.Items.Add(new ComboBoxItem { Content = p.Name, Tag = p.Id, IsEnabled = Takes(p) });
        var at = took is { } id ? policies.FindIndex(p => p.Id == id) : policies.Count == 1 ? 0 : -1;
        into.SelectedIndex = at >= 0 && Takes(policies[at]) ? at : -1;
        var notYet = Ui.Note(Tr.T("HTTPS interception does not work yet for a policy whose rules are in version 2."));
        notYet.Visibility = Ui.Shown(!policies.TrueForAll(Takes));
        body = CodeBox.Typed(Tr.T("Body"), "", 100, model.Helper, () => answered?.Binary == true ? null : type.Text);
        body.MaxHeight = headers.MaxHeight = 240;
        line.MaxLines = 6;
        var address = RuleViews.Code($"{e.ShownMethod} {e.Address}");
        address.MaxLines = 3;
        change = Ui.Stack(12, direction, what, find, fieldNote, remove, to);
        answer = Ui.Stack(12, Ui.Heading(Tr.T("Answer")), status, type, headers, Ui.Note(Tr.T("One per line, as in X-Test: 1.")), body.View);
        dialog = Editors.Dialog(root, Tr.T("New rule"), Ui.Stack(12, problem, kind, kindNote, address, whole, wideNote, method, change, answer, into, notYet, heldNote, otherNote, line, warning, wrong, trial));
        dialog.DefaultButton = ContentDialogButton.None; // Enter makes a new line in some boxes
        Editors.OnSave(dialog, problem, () => Task.FromResult(Save()));

        foreach (var box in new[] { kind, direction, what, into }) box.SelectionChanged += (_, _) => Changed();
        whole.SelectionChanged += (_, _) => Changed();
        foreach (var box in new[] { method, remove }) box.Click += (_, _) => Changed();
        foreach (var box in new[] { find, to, status, type, headers }) box.TextChanged += (_, _) => Changed();
        body.Changed += Changed;
        type.TextChanged += (_, _) => body.Recolour();
        Changed();
    }

    /// saved gets the name of the policy that has the rule.
    public static async Task Ask(XamlRoot root, AppModel model, Exchange e, int? policy, Action<string> saved)
    {
        var d = new NewRuleDialog(root, model, e, policy) { saved = saved };
        await Ui.InTurn(d.dialog);
        d.round++; // what is still asked is for nobody
    }

    private Action<string> saved = _ => { };

    private Policy? Into => (into.SelectedItem as ComboBoxItem)?.Tag is int id ? policies.Find(p => p.Id == id) : null;

    private RuleForm Form()
    {
        var header = RuleViews.Picked(what) == RuleForm.Header;
        return new()
        {
            Kind = RuleViews.Picked(kind), Whole = whole.SelectedIndex == 1, Method = method.IsChecked == true ? exchange.Method : "",
            What = RuleViews.Picked(what), Direction = RuleViews.Picked(direction), Find = header ? "" : find.Text, Name = header ? find.Text : "",
            To = remove.IsChecked == true ? "" : to.Text, Remove = remove.IsChecked == true,
        };
    }

    private static void Show(UIElement e, bool on) => e.Visibility = on ? Visibility.Visible : Visibility.Collapsed;

    private void Changed()
    {
        var form = Form();
        kindNote.Text = form.Kind switch
        {
            RuleForm.Block => Tr.T("The app gets an answer from Snake that says so, and the site gets nothing."),
            RuleForm.Change => Tr.T("Something in what the app sends or the site answers becomes something else."),
            _ => Tr.T("Snake answers in place of the site. You begin with the site’s own answer, if it was kept."),
        };
        Show(change, form.Kind == RuleForm.Change);
        Show(answer, form.Kind == RuleForm.Fake && answered is not null);
        find.Header = form.What switch { RuleForm.Header => Tr.T("Name of the header"), RuleForm.Field => Tr.T("Field"), _ => Tr.T("Text to look for") };
        find.PlaceholderText = form.What switch { RuleForm.Header => "User-Agent", RuleForm.Field => "user.name", _ => "" };
        to.Header = form.What == RuleForm.Header ? Tr.T("New value") : Tr.T("Replace with");
        Show(to, !form.Remove);
        Show(fieldNote, form.What == RuleForm.Field);
        Show(wideNote, !form.Whole);
        Show(heldNote, Into?.MitmHeld == true);
        Show(otherNote, Into is { } p && p.Id != took);
        dialog.IsPrimaryButtonEnabled = false; // until this is made
        _ = Work(++round, form);
    }

    /// Asks the helper for the line, and tries it with the policy's others.
    private async Task Work(int mine, RuleForm form)
    {
        await Task.Delay(250); // while the person types nothing is asked
        if (mine != round) return;
        var (rule, why, untried) = (new MadeRule(), (string?)null, (string?)null);
        (RuleTrial Trial, List<string> Lines, int New)? tried = null;
        try
        {
            if (!form.IsIncomplete)
            {
                rule = await model.Helper.MakeRuleAsync(exchange.Id, form);
                if (mine != round) return;
                if (rule.Fake is { } from)
                {
                    if (answered is null) Fill(from);
                    var (typed, bad) = Typed(from);
                    if (typed is null) why = bad;
                    else
                    {
                        var said = await model.Helper.WriteFakeAsync(typed);
                        (rule.Line, rule.Error) = (said.Line, said.Error);
                    }
                }
                if (mine != round) return;
                if (rule.Line is { Length: > 0 } && Into?.IsInHiss() == true)
                {
                    (var two, why) = await model.Helper.InHissAsync(rule.Line);
                    if (mine != round) return;
                    rule.Line = two;
                }
                if (rule.Line is { Length: > 0 } made)
                {
                    var lines = RuleMaking.Adding(made, Into?.Mitm ?? [], out var at);
                    if (!Hiss.Is(lines)) lines.AddRange(model.Config.MitmListLines(Into?.MitmLists ?? []));
                    try { tried = (await model.Helper.TryRulesAsync(exchange.Id, lines, Into?.Content ?? [], (model.Status?.Knows(RuleMaking.Stars) ?? true) ? Into : null), lines, at); }
                    catch (Exception e) { untried = model.Said(e); } // the rule can still be saved
                    // In version 2 two rules for the very same are a mistake, and then none is taken.
                    if (Hiss.Is(lines) && tried?.Trial.Lines.Find(l => l.IsWrong) is { } bad) why = bad.Words;
                }
            }
        }
        catch (Exception e) { (rule, why) = (new MadeRule(), model.Said(e)); }
        if (mine != round) return;
        made = rule;
        why ??= string.IsNullOrEmpty(rule.Error) ? null : Tr.Said(rule.Error);
        wideNote.Text = rule.Wider ? Tr.T("A rule cannot name this address exactly, so it is also for others that begin the same.")
            : Tr.T("Also for the addresses below it, and whatever stands after the ? in it.");
        var shown = Hiss.WithoutHeader(rule.Line ?? "");
        line.Text = (shown.Length > 500 ? shown[..500] + "…" : shown).ControlsShown();
        Show(line, line.Text.Length > 0);
        (warning.Message, warning.IsOpen) = (Tr.Said(rule.Warning ?? ""), !string.IsNullOrEmpty(rule.Warning));
        (wrong.Message, wrong.IsOpen) = (why ?? untried ?? "", (why ?? untried) is not null);
        dialog.IsPrimaryButtonEnabled = rule.Line is { Length: > 0 } && why is null && Into is not null;
        trial.Children.Clear();
        if (tried is { } t)
        {
            trial.Children.Add(Ui.Heading(Tr.T("Test")));
            trial.Children.Add(RuleViews.Trial(t.Trial, t.Lines, [], t.New));
        }
    }

    /// The site's own answer goes into the boxes, once.
    private void Fill(FakeResponse f)
    {
        answered = f;
        status.Text = f.Status.ToString(System.Globalization.CultureInfo.InvariantCulture);
        (type.Text, headers.Text, body.Text) = (f.Type ?? "", f.HeadersText.Replace('\n', '\r'), f.BodyText);
        Show(answer, true);
    }

    /// What the boxes say, for the address as it is chosen now; or what is
    /// wrong with them.
    private (FakeResponse?, string?) Typed(FakeResponse from)
    {
        var f = new FakeResponse { Site = from.Site, Type = type.Text, Body = answered?.Body, Binary = answered?.Binary };
        f.TakeBody(body.Text);
        return f.Take(status.Text, string.Join(", ", from.Methods), headers.Text, "", "") is { } bad ? (null, bad) : (f, null);
    }

    private Saved Save()
    {
        if (made.Line is not { Length: > 0 } rule || Into is not { } p) return Tr.T("Choose a policy");
        saved(p.Name);
        return Saved.Behind(model, Tr.T("Saving the rule"), Finish());

        async Task<string?> Finish()
        {
            if (model.Config.Policies.Find(x => x.Id == p.Id) is { } now && !RuleMaking.Fits(rule, now))
            {
                saved("");
                return Tr.T("The rules of this policy are in another version now. Close this and make the rule again.");
            }
            var why = await model.Save(c => c.AddRule(rule, p.Id));
            if (why is not null) saved("");
            return why;
        }
    }
}

/// Tries all rules of a policy, as they stand in its MITM tab (saved or not),
/// on a request that is kept. It stands in the tab: only one dialog can be open.
internal sealed class RuleTester
{
    private readonly AppModel model;
    private readonly Func<List<string>> lines;
    private readonly Func<List<ContentRule>> content;
    private readonly Func<Policy> policy;
    private readonly ComboBox requests = new() { Header = Tr.T("Request"), HorizontalAlignment = HorizontalAlignment.Stretch, Visibility = Visibility.Collapsed };
    private readonly TextBlock note = Ui.Note("");
    private readonly StackPanel result = Ui.Stack(8);
    private List<Exchange> kept = [];
    private bool filling;
    private int round;

    public StackPanel View { get; }

    public RuleTester(AppModel model, bool known, Func<List<string>> lines, Func<List<ContentRule>> content, Func<Policy> policy)
    {
        (this.model, this.lines, this.content, this.policy) = (model, lines, content, policy);
        requests.SelectionChanged += (_, _) => { if (!filling) _ = Try(); };
        note.Text = known ? About : Tr.T("The Snake that runs the policies is older and cannot test rules. Update it first.");
        var test = Ui.Button(Tr.T("Test on a request"), null, () => _ = Read());
        test.IsEnabled = known;
        View = Ui.Stack(8, test, requests, note, result);
    }

    private static string About => Tr.T("See what these rules would have done with a request that you already have in Activity. Nothing is sent.");

    /// Reads which requests there are, and tries the rules as they are now.
    private async Task Read()
    {
        var mine = ++round;
        try
        {
            var all = (await model.Helper.LiveAsync(0)).Events.Where(e => e.HasContent == true && e.Again != true).Reverse().ToList();
            if (mine != round) return;
            var was = requests.SelectedIndex is >= 0 and var i && i < kept.Count ? kept[i].Id : -1;
            kept = all;
            filling = true;
            requests.Items.Clear();
            foreach (var e in kept) requests.Items.Add($"{e.ShownMethod} {(e.Place.Length > 100 ? e.Place[..100] + "…" : e.Place)}");
            requests.SelectedIndex = kept.Count == 0 ? -1 : Math.Max(0, kept.FindIndex(e => e.Id == was));
            filling = false;
            requests.Visibility = kept.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            note.Text = kept.Count > 0 ? About : Tr.T("There is no request to test with. Switch live traffic on in Activity and open a page of the site.");
        }
        catch (Exception x)
        {
            if (mine == round) note.Text = model.Said(x);
            return;
        }
        await Try();
    }

    private async Task Try()
    {
        var at = requests.SelectedIndex;
        if (at < 0 || at >= kept.Count) return;
        var (mine, id, rules, also) = (++round, kept[at].Id, lines(), content());
        try
        {
            var t = await model.Helper.TryRulesAsync(id, rules, also, (model.Status?.Knows(RuleMaking.Stars) ?? true) ? policy() : null);
            if (mine != round) return;
            result.Children.Clear();
            result.Children.Add(RuleViews.Trial(t, rules, also, null));
        }
        catch (Exception x)
        {
            if (mine != round) return;
            result.Children.Clear();
            result.Children.Add(Ui.Info(InfoBarSeverity.Error, "", model.Said(x)));
        }
    }
}
