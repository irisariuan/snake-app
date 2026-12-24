using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// HTTPS interception on this computer: the certificate, the content rules
/// and what is left alone. Which sites are opened is in the policies.
public sealed class InterceptionPage : LivePage
{
    private readonly Action showLive;
    private InterceptionStatus? status;
    private Authority? authority;
    /// Whether Windows trusts the authority (null: not asked yet).
    private bool? trusted;
    private string? problem;
    /// The older list goes into the policies, and what came of it.
    private bool moving;
    private MovedSites? moved;
    private string? moveRefused;
    /// The certificate is being changed.
    private bool busy;
    /// Counts what the person did: an answer asked for before is dropped.
    private int turn;
    /// Counts how often the page came on or left the screen; odd: on it.
    private int turns;

    public InterceptionPage(AppModel model, Action showLive) : base(model)
    {
        this.showLive = showLive;
        Loaded += (_, _) =>
        {
            if (turns % 2 == 0) _ = Follow(++turns);
        };
        Unloaded += (_, _) => { if (turns % 2 == 1) turns++; };
    }

    private bool Known => Model.Status?.Knows("mitm") ?? true;
    private bool KnowsMove => Model.Status?.Knows("mitm_move") ?? true;
    private bool KnowsEch => Model.Status?.Knows("mitm_ech") ?? true;
    private List<string> Named => [.. Model.Config.Policies.Where(p => p.HasSites()).Select(p => p.Name)];
    private List<string> Held => [.. Model.Config.Policies.Where(p => p.HasSites() && p.MitmHeld == true).Select(p => p.Name)];
    private Interception Settings => Model.Config.Mitm ?? new();

    protected override string Key() => Json.Write(new { Model.Problem, Known, KnowsMove, KnowsEch, Named, Held, Model.Config.Mitm, status, moving, moved, moveRefused, f = authority?.Info.Fingerprint, trusted, why = problem, busy });

    /// For screenshots (SNAKE_OPEN): rule, live, and request or
    /// picture, which the live view opens (LiveTrafficPage.ForTest).
    protected override void Open(string[] what)
    {
        if (what[0] == "rule" && Settings.Rules.FirstOrDefault() is { } r) _ = Edit(r);
        if (what[0] is "live" or "request" or "picture") showLive();
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title(Tr.T("HTTPS interception")));
        if (HelperProblem(page)) return;
        var m = Settings;
        page.Children.Add(Ui.Card(
            Switch(Tr.T("Intercept HTTPS"), Tr.T("Snake opens the secure connections to the sites in the MITM tabs of your policies, so that you can look into them and change them."), m.On == true, on => Change(x => x.On = on ? true : null), Known),
            Ui.Note(Tr.T("Between the app and Snake the connection is secured with a certificate that only this computer has, and between Snake and the site with the site\u2019s own. Snake checks that one against the certificates Windows trusts, and does less than a browser: it does not look up whether it was revoked."))));
        if (!Known)
        {
            page.Children.Add(Editors.Older(false));
            return;
        }
        if ((string.IsNullOrEmpty(status?.Problem) ? problem : status.Problem) is { } why) page.Children.Add(Ui.Info(InfoBarSeverity.Error, "", Format.Sentence(why)));
        if (authority is { } a) Certificate(page, a);

        page.Children.Add(Ui.Heading(Tr.T("What is opened")));
        if (m.Entries.Any())
        {
            var move = Ui.Button(Tr.T("Move into policies"), null, () => _ = Move());
            move.IsEnabled = KnowsMove && !moving;
            page.Children.Add(Ui.Card(
                Ui.Row(Ui.Label(Tr.T("Earlier list"), m.SitesText + ": " + string.Join(", ", m.Entries)), move),
                KnowsMove ? Ui.Note(Tr.T("From before each policy had its own rules. It still counts for every connection. Moving it opens no other site and does not change where anything goes.")) : Editors.Older(false)));
        }
        if (moveRefused is not null) page.Children.Add(Ui.Info(InfoBarSeverity.Error, "", moveRefused));
        else if (moved is not null) page.Children.Add(Ui.Info(InfoBarSeverity.Success, "", moved.Text));
        page.Children.Add(Ui.Card(
            Ui.Label(Tr.T("Policies with rules"), Named is { Count: > 0 } names ? string.Join(", ", names) : Tr.T("None")),
            Ui.Note(Tr.T("The MITM tab of a policy says which sites are opened.") + (Held is { Count: > 0 } held ? " " + Tr.F($"These wait for your yes in that tab: {string.Join(", ", held)}.") : "")),
            Upgrade(m),
            Switch(Tr.T("Block apps that refuse the certificate"), Tr.T("Off: their connections to the site go on unopened."), m.BlockRefused == true, on => Change(x => x.BlockRefused = on ? true : null))));

        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Content rules")), Editing(Ui.Button(Tr.T("New rule"), Ui.Glyph.Add, () => _ = Edit(null)))));
        page.Children.Add(Ui.Note(Tr.T("Look for a text in what apps send and sites answer, and record, block or replace it.")));
        foreach (var r in m.Rules)
        {
            var toggle = new ToggleSwitch { IsOn = r.Disabled != true, OnContent = "", OffContent = "", MinWidth = 0 };
            AutomationProperties.SetName(toggle, r.Title);
            toggle.Toggled += (_, _) => Change(x =>
            {
                var now = Json.Read<ContentRule>(Json.Write(r));
                now.Disabled = toggle.IsOn ? null : true;
                if (x.IndexOf(r) >= 0) x.Save(now, r);
            });
            page.Children.Add(Ui.Card(Ui.Row(Ui.Label(r.Title, r.Detail), Ui.Across(8, toggle,
                Editing(Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => _ = Edit(r))), Editors.Remove(() => _ = Delete(r))))));
        }
        page.Children.Add(Ui.Card(Ui.Row(Ui.Label(Tr.T("Live traffic"), Tr.T("The requests to these sites, as they happen.")), Ui.Button(Tr.T("Open"), null, showLive))));

        if (status?.List is not { Count: > 0 } list) return;
        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Not intercepted")), Ui.Button(Tr.T("Ask again"), Ui.Glyph.Refresh, () => _ = AskAgain())));
        page.Children.Add(Ui.Note(Tr.T("Some apps accept only their own site\u2019s certificate, so nothing can open their connections. Snake tries again after a while.")));
        foreach (var p in list)
            page.Children.Add(Ui.Card(Ui.Row(Ui.Label((p.App.DisplayName.Length > 0 ? p.App.DisplayName + " \u00b7 " : "") + p.Name, Format.Sentence(p.Reason)),
                Ui.Note(p.Blocked == true ? Tr.T("Blocked") : Tr.T("Left alone")))));
    }

    private void Certificate(StackPanel page, Authority a)
    {
        var state = trusted switch
        {
            true => Tr.T("Windows trusts the certificate"),
            false => Tr.T("Windows does not trust the certificate yet"),
            null => Tr.T("Certificate"),
        };
        var trust = trusted == true
            ? Ui.Button(Tr.T("Stop trusting"), null, () => _ = Trust(a, false))
            : Ui.Button(Tr.T("Trust\u2026"), null, () => _ = Trust(a, true), accent: true);
        var renew = Ui.Button(Tr.T("New certificate\u2026"), null, () => _ = Renew());
        trust.IsEnabled = !busy && !Model.Demo && trusted is not null;
        renew.IsEnabled = !busy;
        page.Children.Add(Ui.Heading(Tr.T("Certificate")));
        page.Children.Add(Ui.Card(
            Ui.Row(Ui.Lead(Ui.Icon(trusted == true ? Ui.Glyph.Completed : Ui.Glyph.Lock, 20), Ui.Label(state, $"{a.Info.Subject} \u00b7 {Tr.F($"valid until {a.Info.NotAfter.ToLocalTime().ToString("d")}")}")), Ui.Across(8, trust, renew)),
            Ui.Note(Tr.T("Apps refuse intercepted sites until Windows trusts the certificate. Windows may ask you to confirm. It is trusted for your user account only, and its key never leaves this computer. Stop trusting it when you no longer use interception. Firefox reads what Windows trusts only when it starts: close it and open it again. If it still refuses, choose \u201cAsk again\u201d."))));
    }

    private static Grid Switch(string title, string note, bool on, Action<bool> change, bool enabled = true)
    {
        var toggle = new ToggleSwitch { IsOn = on, OnContent = Tr.T("On"), OffContent = Tr.T("Off"), MinWidth = 0, IsEnabled = enabled };
        AutomationProperties.SetName(toggle, title);
        toggle.Toggled += (_, _) => change(toggle.IsOn);
        return Ui.Row(Ui.Label(title, note), toggle);
    }

    /// The switch for ECH, and the way back from the earlier setting.
    private StackPanel Upgrade(Interception m)
    {
        var only = m.EchOnly == true;
        var row = Switch(Tr.T("Upgrade connections to ECH"), Tr.T("Snake hides the site\u2019s name from the network (ECH) where the site can do that, also when the app does not. Off: the name goes on as the app sent it. This never changes which sites are opened."), m.EchAsSent != true, on => Change(x => x.EchAsSent = on ? null : true), KnowsEch && !only);
        var all = Ui.Stack(12);
        if (only)
        {
            all.Children.Add(Ui.Note(Tr.T("Snake opens only sites whose name can be hidden, because of an earlier setting. All listed sites can be opened now.")));
            all.Children.Add(Ui.Button(Tr.T("Open all listed sites"), null, () => Change(x => x.EchOnly = null)));
        }
        all.Children.Add(row);
        if (!KnowsEch) all.Children.Add(Editors.Older(false));
        return all;
    }

    /// Shows a change at once and saves it; a refusal undoes it.
    private async void Change(Action<Interception> change) => await Report(await Model.Save(c => c.Intercept(change)));

    private async Task Report(string? why)
    {
        // Undone with a refused change before it: that one's message already said so.
        if (why is null) return;
        if (why != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Model.NotSaved, why);
        Rebuild();
    }

    /// Reads the state again and again while the page is on screen.
    private async Task Follow(int mine)
    {
        while (turns == mine)
        {
            // Closed to the tray, nobody looks at it.
            if (Model.Problem is null && Known && Model.Status is not null && MainWindow.Main.AppWindow.IsVisible) await Read();
            await Task.Delay(2000);
        }
    }

    private async Task Read()
    {
        var mine = turn;
        try
        {
            var s = await Model.Helper.InterceptionAsync();
            if (mine != turn) return;
            (status, problem) = (s, null);
            if (s.Ca is null) (authority, trusted) = (null, null);
            else if (authority?.Info.Fingerprint != s.Ca.Fingerprint)
            {
                var a = await Model.Helper.AuthorityAsync();
                if (mine != turn) return;
                (authority, trusted) = (a, null);
            }
            if (authority is { } now && !Model.Demo)
            {
                var t = await Task.Run(now.IsTrusted);
                if (mine == turn) trusted = t;
            }
        }
        catch (Exception e)
        {
            if (mine == turn) problem = Model.Said(e);
        }
        Redraw();
    }

    /// Windows shows a window of its own when it asks.
    private async Task Trust(Authority a, bool on)
    {
        busy = true;
        turn++;
        Redraw();
        string? why = null;
        try
        {
            if (await Task.Run(() => a.Trust(on))) trusted = await Task.Run(a.IsTrusted);
        }
        catch (Exception e) { why = Format.Sentence(e.Message); }
        turn++;
        busy = false;
        Redraw();
        if (why is not null) await Ui.Tell(Root, on ? Tr.T("The certificate is not trusted") : Tr.T("The certificate is still trusted"), why);
        // Apps that refused it before are left alone otherwise.
        else if (on && trusted == true) await AskAgain();
    }

    private async Task Renew()
    {
        if (!await Ui.Confirm(Root, Tr.T("Make a new certificate?"), Tr.T("The one there is stops working at once. Windows has to trust the new one then."), Tr.T("Make a new certificate"))) return;
        busy = true;
        turn++;
        Redraw();
        string? why = null, kept = null;
        var old = trusted == true && !Model.Demo ? authority : null;
        try
        {
            var a = await Model.Helper.NewAuthorityAsync();
            (authority, trusted) = (a, null);
            if (status is not null) (status.Ca, status.List) = (a.Info, []);
        }
        catch (Exception e) { why = Model.Said(e); }
        // The old one is of no use any more, now that there is a new one.
        if (why is null && old is not null)
        {
            try { if (!await Task.Run(() => old.Trust(false))) kept = ""; }
            catch (Exception e) { kept = Format.Sentence(e.Message); }
        }
        turn++;
        busy = false;
        Redraw();
        if (why is not null) await Ui.Tell(Root, Tr.T("There is no new certificate"), why);
        if (kept is not null) await Ui.Tell(Root, Tr.T("The old certificate is still trusted"), kept);
    }

    /// Shows an empty list at once; it comes back when the helper refuses.
    private async Task AskAgain()
    {
        if (status is not { } was) return;
        turn++;
        status = new InterceptionStatus { On = was.On, Ca = was.Ca, Problem = was.Problem };
        Redraw();
        string? why = null;
        try { status = await Model.Helper.AskAgainAsync(); }
        catch (Exception e) { (status, why) = (was, Model.Said(e)); }
        turn++;
        Redraw();
        if (why is not null) await Ui.Tell(Root, Tr.T("Could not ask again"), why);
    }

    private async Task Delete(ContentRule r)
    {
        if (!await Ui.Confirm(Root, Tr.F($"Delete the content rule \u201c{r.Title}\u201d?"), "", Tr.T("Delete"))) return;
        await Report(await Model.Save(c => c.Intercept(m => m.Remove(r))));
    }

    /// A box for names, addresses and patterns: nothing typed is changed.
    private static TextBox Typed(string header, string text, string placeholder = "", double height = 0)
    {
        var box = new TextBox
        {
            Header = header, PlaceholderText = placeholder, IsSpellCheckEnabled = false, IsTextPredictionEnabled = false,
            AcceptsReturn = height > 0, MinHeight = height, FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas"),
        };
        // After AcceptsReturn: a box for one line cuts the text at its first line.
        box.Text = text;
        return box;
    }

    private async Task Move()
    {
        moving = true;
        moveRefused = null;
        Redraw();
        (moved, moveRefused) = await Model.MoveSites();
        moving = false;
        Redraw();
    }

    /// A content rule; old null: a new one.
    private async Task Edit(ContentRule? old)
    {
        var changed = old is null ? null : Model.Watch(c => c.Mitm is { } m && m.IndexOf(old) is var i and >= 0 ? m.Rules[i] : null);
        var r = old ?? new ContentRule();
        var problem = Editors.Problem();
        var name = new TextBox { Header = Tr.T("Name (optional)"), Text = r.Name ?? "" };

        static ComboBox Choice(string header, IEnumerable<string> values, Func<string, string> text, string now)
        {
            var box = new ComboBox { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch };
            Fill(box, values, text, now);
            return box;
        }
        // Each item carries its raw word; one that a newer helper made is kept.
        static void Fill(ComboBox box, IEnumerable<string> values, Func<string, string> text, string now)
        {
            box.Items.Clear();
            foreach (var v in values.Append(now).Distinct())
                box.Items.Add(new ComboBoxItem { Content = text(v), Tag = v, IsSelected = v == now });
            box.SelectedItem = box.Items.OfType<ComboBoxItem>().First(i => (string)i.Tag == now);
        }
        static string Picked(ComboBox box) => (box.SelectedItem as ComboBoxItem)?.Tag as string ?? "";

        var direction = Choice(Tr.T("Look at"), ContentRule.Directions, ContentRule.DirectionText, r.Direction);
        var where = Choice(Tr.T("Part"), ContentRule.Places(r.Direction), ContentRule.WhereText, r.Where);
        direction.SelectionChanged += (_, _) =>
        {
            var places = ContentRule.Places(Picked(direction));
            Fill(where, places, ContentRule.WhereText, places.Contains(Picked(where)) ? Picked(where) : ContentRule.Body);
        };
        var pattern = Typed(Tr.T("Text to look for"), r.Pattern);
        var regex = new CheckBox { Content = Tr.T("Regular expression"), IsChecked = r.Regex == true };
        var regexNote = Ui.Note("");
        void ShowRegex() => regexNote.Text = regex.IsChecked == true ? Tr.T("As in Go (RE2). (?i) at the start ignores upper and lower case.") : Tr.T("Upper and lower case count the same.");
        regex.Click += (_, _) => ShowRegex();
        ShowRegex();
        var action = Choice(Tr.T("When it is found"), ContentRule.Actions, ContentRule.ActionText, r.Action.Length > 0 ? r.Action : ContentRule.Record);
        var replace = Typed(Tr.T("Replace with"), r.Replacement ?? "");
        var actionNote = Ui.Note("");
        void ShowAction()
        {
            replace.Visibility = Picked(action) == ContentRule.Replace ? Visibility.Visible : Visibility.Collapsed;
            actionNote.Text = Picked(action) switch
            {
                ContentRule.Block => Tr.T("The request is stopped, and the app gets an answer that says so."),
                ContentRule.Replace => Tr.T("Every match is replaced. With a regular expression, $1 stands for its first group. An answer that arrives bit by bit reaches the app with a small delay."),
                _ => Tr.T("The request is marked in the live traffic. Nothing is changed."),
            };
        }
        action.SelectionChanged += (_, _) => ShowAction();
        ShowAction();
        var sites = Typed(Tr.T("Sites"), string.Join("\r", r.Sites), "example.com/shop", 70);
        var apps = new RuleEditor(Model.Helper, RulesText.ModeApps, Tr.T("Apps"), r.AppsText, @"app:C:\Program Files\App\app.exe");
        var form = Ui.Stack(12, problem, name, direction, where, pattern, regex, regexNote, action, replace, actionNote, sites,
            Ui.Note(Tr.T("One per line, also with a path: example.com/shop. Empty: every site that is intercepted. A rule does not add a site to those.")),
            Ui.Heading(Tr.T("Apps")), apps.View, Ui.Note(Tr.T("One app: rule per line, as in a policy. Empty: every app.")));

        var dialog = Editors.Dialog(Root, old is null ? Tr.T("New content rule") : Tr.T("Content rule"), form);
        Editors.OnSave(dialog, problem, async () =>
        {
            var typed = Json.Read<ContentRule>(Json.Write(r));
            (typed.Direction, typed.Where, typed.Action) = (Picked(direction), Picked(where), Picked(action));
            (typed.Pattern, typed.Regex, typed.Replacement) = (pattern.Text, regex.IsChecked, replace.Text);
            if (await apps.Problem() is { } bad) return bad;
            if (typed.Take(name.Text, sites.Text, apps.Text()) is { } wrong) return wrong;
            if (changed?.Invoke() is { } elsewhere) return elsewhere;
            return Saved.Behind(Model, Tr.F($"Saving \u201c{typed.Title}\u201d"), Model.Save(c => c.Intercept(m => m.Save(typed, old))));
        });
        await Ui.InTurn(dialog);
        Rebuild();
    }
}

/// What goes through intercepted connections, the newest first. It is read
/// while the page is open.
public sealed class LiveTrafficPage : LivePage
{
    private readonly Action back;
    private readonly LiveTraffic live = new();
    private string? problem;
    /// What the person chose and the helper has not answered yet.
    private bool? wanted;
    private bool sending;
    /// Counts what the person did: an answer asked for before is dropped.
    private int turn;
    /// Counts how often the page came on or left the screen; odd: on it.
    private int turns;
    private readonly Dictionary<long, (string shown, ListViewItem row)> rows = [];
    private ListView list = new();
    private TextBlock note = new();
    private Button clear = new();

    public LiveTrafficPage(AppModel model, Action back) : base(model)
    {
        this.back = back;
        Loaded += (_, _) =>
        {
            if (turns % 2 == 0) _ = Follow(++turns);
            if (Environment.GetEnvironmentVariable("SNAKE_OPEN") is "request" or "picture") _ = ForTest();
        };
        Unloaded += (_, _) => { if (turns % 2 == 1) turns++; };
    }

    protected override string Key() => Json.Write(new { Model.Problem, on = Model.Config.Mitm?.On == true, content = wanted ?? live.Content });

    protected override void Build(StackPanel page)
    {
        clear = Ui.Button(Tr.T("Clear"), Ui.Glyph.Delete, () => _ = Clear());
        page.Children.Add(Ui.Button(Tr.T("Back"), "\uE72B", back));
        page.Children.Add(Ui.Row(Ui.Title(Tr.T("Live traffic")), clear));
        if (HelperProblem(page)) return;
        var keep = new ToggleSwitch { IsOn = wanted ?? live.Content, OnContent = Tr.T("On"), OffContent = Tr.T("Off"), MinWidth = 0 };
        AutomationProperties.SetName(keep, Tr.T("Keep headers and bodies"));
        keep.Toggled += (_, _) => _ = KeepContent(keep.IsOn);
        page.Children.Add(Ui.Card(Ui.Row(Ui.Label(Tr.T("Keep headers and bodies"), Tr.T("The start of each body, in memory only. They can hold passwords.")), keep)));
        note = Ui.Note("");
        page.Children.Add(note);
        rows.Clear();
        list = new ListView { SelectionMode = ListViewSelectionMode.None, IsItemClickEnabled = true, MaxHeight = 560 };
        list.ItemClick += (_, e) =>
        {
            if (rows.FirstOrDefault(r => ReferenceEquals(r.Value.row.Content, e.ClickedItem) || ReferenceEquals(r.Value.row, e.ClickedItem)) is { Value.row: not null } hit
                && live.Events.Find(x => x.Id == hit.Key) is { } at) _ = Show(at);
        };
        page.Children.Add(list);
        ShowRows();
    }

    /// Only what changed: the place somebody reads at stays.
    private void ShowRows()
    {
        note.Text = problem ?? (Model.Config.Mitm?.On == true
            ? Tr.T("Nothing yet. Open one of the sites in an app: its requests appear here while this page is open.")
            : Tr.T("HTTPS interception is off."));
        note.Visibility = problem is not null || live.Events.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        clear.IsEnabled = live.Events.Count > 0;
        var there = live.Events.Select(e => e.Id).ToHashSet();
        foreach (var id in rows.Keys.Where(id => !there.Contains(id)).ToList())
        {
            list.Items.Remove(rows[id].row);
            rows.Remove(id);
        }
        foreach (var e in live.Events)
        {
            var shown = e.Title + "\n" + e.Detail;
            if (rows.TryGetValue(e.Id, out var had) && had.shown == shown) continue;
            var row = had.row ?? new ListViewItem { HorizontalContentAlignment = HorizontalAlignment.Stretch };
            var title = Ui.Text(e.Title);
            (title.TextWrapping, title.TextTrimming) = (TextWrapping.NoWrap, TextTrimming.CharacterEllipsis);
            var text = Ui.Stack(2, title, Ui.Note(e.Detail));
            text.Margin = new Thickness(0, 6, 0, 6);
            row.Content = text;
            AutomationProperties.SetName(row, shown);
            if (had.row is null) list.Items.Insert(0, row);
            rows[e.Id] = (shown, row);
        }
    }

    /// For screenshots: the first or second request with its contents.
    private async Task ForTest()
    {
        await KeepContent(true);
        await Show(new Exchange { Id = Environment.GetEnvironmentVariable("SNAKE_OPEN") == "request" ? 1 : 2 });
    }

    private async Task Follow(int mine)
    {
        while (turns == mine)
        {
            if (Model.Problem is null && MainWindow.Main.AppWindow.IsVisible) await Read();
            await Task.Delay(1000);
        }
    }

    private async Task Read()
    {
        var (mine, after) = (turn, live.Seq);
        try
        {
            var more = await Model.Helper.LiveAsync(after);
            if (mine != turn) return;
            live.Add(more, after);
            problem = null;
        }
        catch (Exception e)
        {
            if (mine != turn) return;
            problem = Model.Said(e);
        }
        Redraw();
        ShowRows();
    }

    /// Empties the list at once; it comes back when the helper refuses.
    private async Task Clear()
    {
        turn++;
        var was = live.Events;
        live.Events = [];
        ShowRows();
        string? why = null;
        try { live.Seq = Math.Max(live.Seq, (await Model.Helper.ClearLiveAsync()).Seq); }
        catch (Exception e) { (live.Events, why) = (was, Model.Said(e)); }
        turn++;
        ShowRows();
        if (why is not null) await Ui.Tell(Root, Tr.T("Could not clear the list"), why);
    }

    /// Of several quick choices the last counts.
    private async Task KeepContent(bool on)
    {
        if (on == (wanted ?? live.Content)) return;
        wanted = on;
        KeepAsShown();
        if (sending) return;
        sending = true;
        string? why = null;
        while (wanted is { } w)
        {
            try
            {
                var got = await Model.Helper.KeepContentAsync(w);
                turn++;
                live.Content = got.Content;
                if (wanted == w) break;
            }
            catch (Exception e)
            {
                why = Model.Said(e);
                break;
            }
        }
        (wanted, sending) = (null, false);
        Redraw();
        if (why is not null) await Ui.Tell(Root, Model.NotSaved, why);
    }

    /// One request and its answer.
    private async Task Show(Exchange e)
    {
        var form = Ui.Stack(8);
        void Fill()
        {
            form.Children.Clear();
            void Line(string label, string? value)
            {
                if (string.IsNullOrEmpty(value)) return;
                var text = Ui.Text(value);
                text.IsTextSelectionEnabled = true;
                form.Children.Add(Ui.Stack(2, Ui.Note(label), text));
            }
            Line(Tr.T("Address"), $"{e.Method} https://{e.Host}{e.Path}".ControlsShown());
            Line(Tr.T("Program"), e.App.Path ?? e.App.Id);
            Line(Tr.T("Time"), e.Time.ToLocalTime().ToString("T"));
            Line(Tr.T("Answer"), e.Outcome);
            Line(Tr.T("Problem"), string.IsNullOrEmpty(e.Error) ? null : Format.Sentence(e.Error).ControlsShown());
            Line(Tr.T("Sent"), Exchange.Size(e.Sent));
            Line(Tr.T("Received"), Exchange.Size(e.Received));
            Line(Tr.T("Content rules"), string.Join("\n", e.Matches.Select(x => $"{x.Rule} \u00b7 {(x.Count == 1 ? Tr.T("1 match") : Tr.F($"{x.Count} matches"))}")));
            form.Children.Add(new ExchangeContents(e));
        }
        Fill();
        var dialog = Editors.Dialog(Root, e.Host.ControlsShown(), form, 640);
        (dialog.PrimaryButtonText, dialog.CloseButtonText, dialog.DefaultButton) = ("", Tr.T("Close"), ContentDialogButton.Close);
        var open = true;
        async Task Look()
        {
            // The list has no headers and bodies; and it may not be over.
            while (open)
            {
                try { e = await Model.Helper.ExchangeAsync(e.Id); }
                catch (Exception x)
                {
                    form.Children.Add(Ui.Info(InfoBarSeverity.Error, "", Model.Said(x)));
                    return;
                }
                Fill();
                if (e.Done) return;
                await Task.Delay(1000);
            }
        }
        _ = Look();
        await Ui.InTurn(dialog);
        open = false;
    }
}
