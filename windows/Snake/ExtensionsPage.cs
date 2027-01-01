using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;
using Windows.UI;

namespace Snake;

/// The extensions of this computer: scripts that rules ask. Never shown for
/// a computer that this one manages: whether code runs is asked on itself.
public sealed class ExtensionsPage : LivePage
{
    private readonly MainWindow window;
    private List<ExtensionInfo> infos = [];
    private string? problem;
    /// Counts what the person did: an answer asked for before is dropped.
    private int turn;
    /// Counts how often the page came on or left the screen; odd: on it.
    private int turns;

    public ExtensionsPage(AppModel model, MainWindow window) : base(model)
    {
        this.window = window;
        Loaded += (_, _) =>
        {
            if (turns % 2 == 0) _ = Follow(++turns);
        };
        Unloaded += (_, _) => { if (turns % 2 == 1) turns++; };
    }

    private bool Known => Model.Status?.Knows("extensions") ?? true;
    private bool Watchable => Model.Status?.Knows("extensions_watch") == true;

    /// What the helper says of the saved code; null: it has other code yet.
    private ExtensionInfo? Info(ExtensionCode x) => infos.FirstOrDefault(i => ExtensionCode.Key(i.Name) == ExtensionCode.Key(x.Name) && i.Code == x.Code);

    protected override string Key() => Json.Write(new
    {
        Model.Problem, Known, Watchable, why = problem,
        l = Model.Config.Extensions.Select(x => new { x.Name, d = Details(x), i = Info(x) is { } i ? new { i.Allowed, i.Closed, i.HasSwitches, i.HasStorage } : null }).ToList(),
    });

    /// For screenshots (SNAKE_OPEN): edit, try, allow, permissions, storage.
    protected override void Open(string[] what)
    {
        if (Model.Config.Extensions is not [var first, var second, .., var last]) return;
        if (what[0] == "allow") _ = Ask(second.Name);
        else if (what[0] == "permissions") _ = Ask(last.Name, allowed: true);
        else if (what[0] == "storage") _ = Storage(last.Name);
        else if (what[0] is "edit" or "try") _ = Edit(first, first.Name, what[0] == "try");
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Title(Tr.T("Extensions")), Known ? Editing(Ui.Button(Tr.T("New extension"), Ui.Glyph.Add, () => _ = Edit(new ExtensionCode { Code = ExtensionCode.Start }, null), accent: true)) : null));
        if (HelperProblem(page)) return;
        if (!Known)
        {
            page.Children.Add(Editors.Older(false));
            return;
        }
        if (problem is not null) page.Children.Add(Ui.Info(InfoBarSeverity.Error, "", Format.Sentence(problem)));
        if (Model.Config.Extensions.Count == 0)
            page.Children.Add(Ui.Note(Tr.T("An extension is a small script in JavaScript that you write. A rule asks it whether a policy takes a connection, or lets it change the requests, answers and WebSocket messages of a site. It can also run by itself every few minutes.")));
        foreach (var x in Model.Config.Extensions)
        {
            var name = x.Name;
            var info = Info(x);
            var buttons = Ui.Across(8);
            if (info?.Closed == true) buttons.Children.Add(Ui.Button(Tr.T("Permissions…"), null, () => _ = Ask(name, allowed: true), accent: true));
            else if (info?.Allowed == false) buttons.Children.Add(Ui.Button(Tr.T("Allow…"), null, () => _ = Ask(name), accent: true));
            if (x.From is null) buttons.Children.Add(Editing(Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => { if (Model.Config.Extension(name) is { } now) _ = Edit(now, now.Name); })));
            // Of a router: it is only looked at.
            else if (info?.Allowed == true) buttons.Children.Add(Ui.Button(Tr.T("Show the code"), null, () => _ = Ask(name, allowed: true)));
            var menu = new MenuFlyout();
            void Item(string text, Action click)
            {
                var item = new MenuFlyoutItem { Text = text };
                item.Click += (_, _) => click();
                menu.Items.Add(item);
            }
            if (info?.Allowed == true && (Watchable || info.HasSwitches)) Item(Tr.T("Permissions…"), () => _ = Ask(name, allowed: true));
            if (info?.HasStorage == true) Item(Tr.T("Storage…"), () => _ = Storage(name));
            Item(Tr.T("Log"), () => _ = Log(name));
            if (info?.Allowed == true) Item(Tr.T("Do not allow any more"), () => _ = Stop(name));
            var more = Editors.Small("\uE712", Tr.F($"More for {name}"), () => { });
            more.Flyout = menu;
            buttons.Children.Add(more);
            if (x.From is null) buttons.Children.Add(Editing(Editors.Remove(() => _ = Delete(name))));
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Code, 20), Ui.Label(name, Details(x))), buttons)));
        }
        page.Children.Add(Ui.Note(Tr.T("Use one with the rule extension:NAME in a policy, or with extension:example.com;run:NAME in its MITM tab. An extension has no access to files. What else it needs, such as a storage or the network, its code asks for, and you switch each on by itself. It runs only after you have allowed its code on this device, and again after each change.")));
    }

    private string Details(ExtensionCode x)
    {
        var info = Info(x);
        var users = Model.Config.PoliciesAsking(x.Name);
        string?[] parts =
        [
            info switch
            {
                null => null,
                { Allowed: false, Before: null } => Tr.T("Does not run: you have not allowed it here yet"),
                { Allowed: false } => Tr.T("Does not run: its code changed since you allowed it"),
                { Paused: not null } => Tr.T("Paused: it failed several times"),
                { Watch: true } => Tr.T("Only watches: its log says what it would do"),
                _ => Tr.T("Allowed"),
            },
            users.Count switch
            {
                0 => Tr.T("no policy uses it"),
                1 => Tr.F($"used by \u201c{users[0].Name}\u201d"),
                _ => Tr.F($"used by {users.Count} policies"),
            },
        ];
        var said = string.Join(" · ", parts.OfType<string>());
        if (x.From is { } from) said = Tr.F($"From the router \u201c{Model.Config.RouterName(from.Router)}\u201d: it can be changed on the router only.") + "\n" + said;
        if (info?.Closed == true) said += "\n" + Tr.T("It could know more by now than you were told, so it reaches no site and changes no page. Look at its permissions again.");
        return info is { Allowed: true, Problem: { Length: > 0 } why } ? said + "\n" + Format.Sentence(why).ControlsShown() : said;
    }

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
            var got = await Model.Helper.ExtensionsAsync();
            if (mine != turn) return;
            (infos, problem) = (got, null);
        }
        catch (Exception e)
        {
            if (mine == turn) problem = Model.Said(e);
        }
        Redraw();
    }

    /// Shown at once; it is allowed again when the helper refuses.
    private async Task Stop(string name)
    {
        var was = infos;
        turn++;
        infos = [.. was.Select(i => ExtensionCode.Key(i.Name) != ExtensionCode.Key(name) ? i : new ExtensionInfo { Name = i.Name, Code = i.Code, Wishes = i.Wishes })];
        Redraw();
        string? why = null;
        try { infos = await Model.Helper.AllowExtensionAsync(name, null); }
        catch (Exception e) { (infos, why) = (was, Model.Said(e)); }
        turn++;
        Redraw();
        if (why is not null) await Ui.Tell(Root, Model.NotSaved, why);
    }

    private async Task Delete(string name)
    {
        var asks = Model.Config.PoliciesAsking(name).FirstOrDefault();
        if (!await Ui.Confirm(Root, Tr.F($"Delete the extension \u201c{name}\u201d?"), asks is null ? "" : Tr.F($"The policy \u201c{asks.Name}\u201d asks it. Its rule then gets no answer."), Tr.T("Delete"))) return;
        if (await Model.Save(c => c.RemoveExtension(name)) is { } no && no != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Model.NotSaved, no);
        Rebuild();
    }

    /// Asks whether an extension may run on this computer. allowed: it may
    /// already, so its code is only shown, unless it changes.
    private async Task Ask(string name, bool allowed = false)
    {
        ShownCode? shown = null;
        var body = Ui.Stack(12);
        var refusal = Editors.Problem();
        refusal.Title = "";
        var code = new CodeBox(Tr.T("The code")) { Height = 340 };
        code.View.Visibility = Visibility.Collapsed;
        var dialog = Editors.Dialog(Root, name, Ui.Stack(12, refusal, body, code.View), 720);
        // The doors that are switched on.
        HashSet<string> open = [], before = [];
        // It is to change nothing. null: as the helper has it. What the person
        // chose outlives a refusal, or the next click would allow more.
        bool? watch = null;
        var watchable = Watchable;
        body.Tag = new Editors.Holds(() => shown is null || open.SetEquals(before) && (watch is null || watch == (shown.Watch ?? false)) ? null : "changed");
        void Asks(bool on, bool switches = false)
        {
            dialog.Title = on ? Tr.F($"Allow \u201c{name}\u201d?") : name;
            dialog.PrimaryButtonText = on ? Tr.T("Allow") : switches ? Tr.T("Save") : "";
            dialog.CloseButtonText = on ? Tr.T("Not now") : switches ? Tr.T("Cancel") : Tr.T("Close");
        }
        Asks(!allowed);
        dialog.DefaultButton = ContentDialogButton.None;
        dialog.IsPrimaryButtonEnabled = false;
        // Counts the readings: an answer about the code before is dropped.
        var reading = 0;

        async Task Read()
        {
            var mine = ++reading;
            // Allow counts for what is shown, so it waits until that is there.
            shown = null;
            dialog.IsPrimaryButtonEnabled = false;
            code.View.Visibility = Visibility.Collapsed;
            body.Children.Clear();
            body.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.T("Reading the code…"))));
            InfoBar? bad = null;
            try
            {
                var s = await Model.Helper.ShownCodeAsync(name);
                if (mine != reading) return;
                body.Children.Clear();
                var asks = !allowed || s.Changed;
                Asks(asks, watchable || s.HasSwitches);
                open = [.. s.Wishes.Where(w => w.Open == true).Select(w => w.Door)];
                before = [.. open];
                body.Children.Add(Ui.Text(!asks ? Tr.T("You have allowed this code on this device.") : s.Changed ? Tr.T("Its code changed since you allowed it on this device. Read what is new before you allow it again.")
                    : Tr.T("Read the code before you allow it. It runs on this device only, and Snake asks again when the code changes.")));
                // Always all that it may see: which functions the code has is
                // known only from running it, and it can have others the next time.
                body.Children.Add(Ui.Stack(4,
                    Ui.Text("• " + Tr.T("It learns the site, address and app of each connection that a rule asks it about.")),
                    Ui.Text("• " + Tr.T("It can read and change all of the requests, answers and WebSocket messages that a MITM rule gives it, also passwords and what keeps you logged in.")),
                    Ui.Text("• " + (s.HasSwitches ? Tr.T("It has no access to files, nor to anything it does not ask for here.") : Tr.T("It has no access to files or the network.")))));
                if (watchable)
                {
                    var box = new CheckBox { Content = Ui.Text(Tr.T("Only watch: it runs, but changes nothing. Its log says what it would have done.")), IsChecked = watch ?? s.Watch ?? false };
                    box.Click += (_, _) => watch = box.IsChecked == true;
                    body.Children.Add(box);
                }
                if (s.HasSwitches) body.Children.Add(Wishes(s, open));
                if (!asks && infos.FirstOrDefault(i => ExtensionCode.Key(i.Name) == ExtensionCode.Key(name))?.Closed == true)
                    body.Children.Add(Ui.Heading(Tr.T("It is closed off for now, as it could know more than you were told. Save to allow it with what is listed here.")));
                if (s.Odd) body.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", Tr.T("The code has characters that cannot be seen, or that change how others look. They are written as \\u{…} below. Allow it only if you know why they are there.")));
                if (s.Changed)
                {
                    var only = new CheckBox { Content = Tr.T("Show only what changed") };
                    only.Click += (_, _) => code.Show(only.IsChecked == true ? [.. s.Lines.Where(l => !string.IsNullOrEmpty(l.Kind))] : s.Lines);
                    body.Children.Add(only);
                }
                code.Show(s.Lines);
                code.View.Visibility = Visibility.Visible;
                shown = s;
                dialog.IsPrimaryButtonEnabled = true;
                var check = await Model.Helper.CheckExtensionAsync(s.Code);
                if (mine != reading) return;
                if (check.Error is { } e) bad = Ui.Info(InfoBarSeverity.Warning, "", Tr.F($"The code does not run yet. {e.Shown}"));
            }
            catch (Exception e)
            {
                if (mine != reading) return;
                if (shown is null) body.Children.Clear();
                bad = Ui.Info(InfoBarSeverity.Error, "", Format.Sentence(Model.Said(e)));
            }
            if (bad is not null) body.Children.Add(bad);
        }

        Editors.OnSave(dialog, refusal, async () =>
        {
            if (shown is not { } s) return Tr.T("Reading the code…");
            turn++;
            try
            {
                infos = await Model.Helper.AllowExtensionAsync(name, s.Code, new([.. s.Wishes.Select(w => w.Door).Where(open.Contains)], s.Knows, watchable && (watch ?? s.Watch ?? false)));
                return null;
            }
            catch (Exception e)
            {
                // The code may be another one now: it is read and shown again.
                _ = Read();
                (dialog.Content as ScrollViewer)?.ChangeView(null, 0, null);
                return Format.Sentence(Model.Said(e));
            }
            finally { turn++; }
        });
        _ = Read();
        await Ui.InTurn(dialog);
        Rebuild();
    }

    /// What the code asks for, off unless it was on before, and what could go
    /// out through it. A switch changes open.
    private static StackPanel Wishes(ShownCode s, HashSet<string> open)
    {
        var view = Ui.Stack(4, Ui.Heading(Tr.T("It also asks for this. It runs without it too, so switch on only what you want:")));
        foreach (var w in s.Wishes)
        {
            if (!w.HasSwitch)
            {
                view.Children.Add(Ui.Note(w.Shown));
                continue;
            }
            var box = new CheckBox { Content = Ui.Text(w.Shown), IsChecked = open.Contains(w.Door) };
            box.Click += (_, _) =>
            {
                if (box.IsChecked == true) open.Add(w.Door);
                else open.Remove(w.Door);
            };
            view.Children.Add(box);
        }
        if (s.Say.Count > 0)
            view.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", string.Join("\n", s.Say.Select(x => "• " + Tr.Said(x).ControlsShown()).Prepend(s.Warning))));
        return view;
    }

    /// What an extension stored, its own and what it shares.
    private async Task Storage(string name)
    {
        var failed = Editors.Problem();
        failed.Title = "";
        var list = Ui.Stack(12, new ProgressRing { IsActive = true, Width = 16, Height = 16, HorizontalAlignment = HorizontalAlignment.Left });
        var dialog = Editors.Dialog(Root, Tr.F($"Storage of \u201c{name}\u201d"), Ui.Stack(12, failed, list), 640);
        dialog.PrimaryButtonText = "";
        dialog.CloseButtonText = Tr.T("Close");
        dialog.DefaultButton = ContentDialogButton.Close;
        List<ExtensionStorage> all = [];
        // As they were before they were emptied, until that is done.
        Dictionary<string, ExtensionStorage> before = [];
        var emptied = 0;
        var closed = false;

        void Say(string? why)
        {
            failed.Message = why ?? "";
            failed.IsOpen = why is not null;
        }

        void Draw(IEnumerable<ExtensionStorage> now)
        {
            all = [.. now];
            list.Children.Clear();
            foreach (var s in all)
            {
                var sure = new Flyout();
                var yes = Ui.Button(Tr.T("Empty"), Ui.Glyph.Delete, () =>
                {
                    sure.Hide();
                    _ = Empty(s);
                });
                sure.Content = Ui.Stack(8, Ui.Text(Tr.T("Delete everything in this storage?")), yes);
                var empty = Ui.Button(Tr.T("Empty…"), null, () => { });
                empty.Flyout = sure;
                empty.IsEnabled = s.Count > 0 || s.Holds.Count > 0;
                var part = Ui.Stack(6, Ui.Row(Ui.Label(s.Title, s.Detail), empty));
                if (s.Holds.Count > 0) part.Children.Add(Ui.Text(string.Join("\n", s.Holds.Select(x => "• " + Tr.Said(x).ControlsShown()).Prepend(Tr.T("It can hold:")))));
                foreach (var v in s.Values)
                {
                    var text = Ui.Text(v.Shown);
                    text.FontFamily = CodeBox.Mono;
                    text.IsTextSelectionEnabled = true;
                    part.Children.Add(text);
                }
                if (s.Count > s.Values.Count) part.Children.Add(Ui.Note(Tr.F($"Only the first {s.Values.Count} are shown.")));
                list.Children.Add(Ui.Card(part));
            }
        }

        // Shown at once; one that the helper did not empty comes back.
        async Task Empty(ExtensionStorage s)
        {
            var mine = ++emptied;
            Say(null);
            before.TryAdd(s.Area, s);
            Draw(all.Select(x => x.Area == s.Area ? s.Emptied() : x));
            try
            {
                var now = await Model.Helper.EmptyExtensionStorageAsync(name, s.Area);
                before.Remove(s.Area);
                // What is still being emptied may not be in this answer.
                if (mine == emptied) Draw(now.Select(x => before.ContainsKey(x.Area) ? x.Emptied() : x));
            }
            catch (Exception e)
            {
                if (before.Remove(s.Area, out var was)) Draw(all.Select(x => x.Area == s.Area ? was : x));
                var why = Format.Sentence(Model.Said(e));
                if (closed) await Ui.Tell(Root, Tr.F($"Could not empty the storage of \u201c{name}\u201d"), why);
                else Say(why);
            }
        }

        async Task Read()
        {
            try { Draw(await Model.Helper.ExtensionStorageAsync(name)); }
            catch (Exception e)
            {
                list.Children.Clear();
                Say(Format.Sentence(Model.Said(e)));
            }
        }
        _ = Read();
        await Ui.InTurn(dialog);
        closed = true;
    }

    /// What a script wrote, and why answers of it are missing.
    private async Task Log(string name)
    {
        var failed = Editors.Problem();
        failed.Title = "";
        var list = Ui.Stack(2);
        var dialog = Editors.Dialog(Root, Tr.F($"Log of \u201c{name}\u201d"), Ui.Stack(12, failed, list), 640);
        dialog.PrimaryButtonText = "";
        dialog.SecondaryButtonText = Tr.T("Clear");
        dialog.CloseButtonText = Tr.T("Close");
        dialog.DefaultButton = ContentDialogButton.Close;
        // Counts the clearings: an answer from before one is old.
        var clearing = 0;
        var closed = false;
        List<ExtensionLogLine> lines = [];
        string? drawn = null;

        void Say(string? why)
        {
            failed.Message = why ?? "";
            failed.IsOpen = why is not null;
        }

        void Draw(List<ExtensionLogLine> now)
        {
            lines = now;
            dialog.IsSecondaryButtonEnabled = now.Count > 0;
            var text = Json.Write(now);
            if (text == drawn) return;
            drawn = text;
            list.Children.Clear();
            if (now.Count == 0) list.Children.Add(Ui.Note(Tr.T("Nothing yet. A script writes here with log(\"text\"). What it writes is not saved.")));
            foreach (var l in Enumerable.Reverse(now))
            {
                var row = Ui.Text(l.Shown);
                row.FontFamily = CodeBox.Mono;
                row.IsTextSelectionEnabled = true;
                if (l.Problem == true) row.Ink("SystemFillColorCriticalBrush");
                list.Children.Add(row);
            }
        }

        async Task Read()
        {
            while (!closed)
            {
                var mine = clearing;
                try
                {
                    var now = await Model.Helper.ExtensionLogAsync(name);
                    if (mine == clearing)
                    {
                        Draw(now);
                        Say(null);
                    }
                }
                catch (Exception e) { if (mine == clearing) Say(Format.Sentence(Model.Said(e))); }
                await Task.Delay(2000);
            }
        }

        async Task Clear()
        {
            var was = lines;
            clearing++;
            Draw([]);
            try { await Model.Helper.ClearExtensionLogAsync(name); }
            catch (Exception e)
            {
                Draw(was);
                Say(Format.Sentence(Model.Said(e)));
            }
            clearing++;
        }

        dialog.SecondaryButtonClick += (sender, args) =>
        {
            args.Cancel = true; // it stays open
            _ = Clear();
        };
        _ = Read();
        await Ui.InTurn(dialog);
        closed = true;
    }

    /// The name and code of an extension; old null: a new one.
    private async Task Edit(ExtensionCode x, string? old, bool tryAtOnce = false)
    {
        var changed = old is null ? null : Model.Watch(c => c.Extension(old));
        var bad = Editors.Problem();
        var name = Ui.Typed(Tr.T("Name"), x.Name, "work-hours");
        var code = new CodeBox(Tr.T("The code"), Model.Helper, () => CodeColours.Script) { MinHeight = 220, MaxHeight = 380 };
        code.Text = x.Code;
        code.View.Tag = new Editors.Holds(() => code.Touched && code.Text != x.Code ? code.Text : null);
        var state = new ContentControl { HorizontalContentAlignment = HorizontalAlignment.Stretch, IsTabStop = false };
        var form = Ui.Stack(12, bad, name);
        if (old is null)
        {
            var begin = new ComboBox { Header = Tr.T("Begin with"), HorizontalAlignment = HorizontalAlignment.Stretch };
            List<string> starts = [ExtensionCode.Start, ExtensionCode.StartMessages];
            begin.Items.Add(Tr.T("Choosing connections"));
            begin.Items.Add(Tr.T("Changing requests and answers"));
            if (Model.Status?.Knows("extensions_websocket") == true)
            {
                starts.Add(ExtensionCode.StartSocket);
                begin.Items.Add(Tr.T("Changing the messages of a WebSocket"));
            }
            if (Model.Status?.Knows("extensions_timer") == true)
            {
                starts.Add(ExtensionCode.StartTimer);
                begin.Items.Add(Tr.T("Running every few minutes"));
            }
            if (Model.Status?.Knows("hiss_extensions") == true)
            {
                starts.Add(ExtensionCode.StartNames);
                begin.Items.Add(Tr.T("Functions and triggers for rules"));
            }
            begin.SelectedIndex = 0;
            begin.SelectionChanged += (_, _) => { if (begin.SelectedIndex >= 0) code.Text = starts[begin.SelectedIndex]; };
            // What the person wrote is not replaced.
            code.Changed += () => begin.IsEnabled = code.Text.Length == 0 || starts.Contains(code.Text);
            form.Children.Add(begin);
        }
        var tries = new TryPanel(Model);
        var title = old is null ? Tr.T("New extension") : Tr.T("Extension");
        var dialog = Editors.Dialog(Root, title, Ui.Stack(0, form, tries.View), 720);
        // Enter belongs to the code.
        dialog.DefaultButton = ContentDialogButton.None;
        ExtensionTrial? check = null;
        var version = 0;
        var tryIt = Ui.Button(Tr.T("Try it"), Ui.Glyph.Play, () => Try(true));
        tryIt.IsEnabled = false;
        var file = Ui.Button(Tr.T("Open a file…"), Ui.Glyph.OpenFile, () => _ = FromFile());
        foreach (var part in new UIElement[] { Ui.Heading(Tr.T("The code")), code.View, state, Ui.Across(8, tryIt, file), Ui.Note(Tr.T("“Try it” asks the code about a connection or request that was there. That changes no real traffic.")) })
            form.Children.Add(part);

        tries.View.Visibility = Visibility.Collapsed;

        void Try(bool on)
        {
            form.Visibility = on ? Visibility.Collapsed : Visibility.Visible;
            tries.View.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            dialog.Title = on ? Tr.T("Try it") : title;
            dialog.IsPrimaryButtonEnabled = !on;
            (dialog.Content as ScrollViewer)?.ChangeView(null, 0, null, true);
            if (on) tries.Open(code.Text, check?.Info?.Names ?? []);
        }
        tries.Back = () => Try(false);
        dialog.Closing += (_, args) =>
        {
            // Escape and Cancel lead back to the code, which is not saved yet.
            if (tries.View.Visibility != Visibility.Visible || args.Result != ContentDialogResult.None) return;
            args.Cancel = true;
            Try(false);
        };

        async Task FromFile()
        {
            var picker = new FileOpenPicker(window.AppWindow.Id);
            picker.FileTypeFilter.Add("*");
            try
            {
                if (await picker.PickSingleFileAsync() is not { } picked) return;
                code.Text = await ExtensionCode.FromFile(picked.Path);
                if (name.Text.Trim().Length == 0) name.Text = ExtensionCode.NameOf(Path.GetFileName(picked.Path));
                Editors.Say(bad, null);
            }
            catch (Exception e)
            {
                Editors.Say(bad, Format.Sentence(e.Message));
            }
        }

        // Once nothing was typed for a moment.
        async Task Check(bool wait)
        {
            var mine = ++version;
            if (wait) await Task.Delay(600);
            if (mine != version) return;
            try
            {
                var got = await Model.Helper.CheckExtensionAsync(code.Text);
                if (mine != version) return;
                check = got;
                code.BadLine = got.Error?.Line ?? 0;
                state.Content = got switch
                {
                    { Error: { } e } => Ui.Info(InfoBarSeverity.Error, "", e.Shown),
                    { Info.Names.Count: > 0 } => Ui.Note(Tr.F($"The code runs. It has: {string.Join(", ", got.Info!.Names)}.")),
                    _ => Ui.Info(InfoBarSeverity.Warning, "", Tr.T("The code runs, but it has none of the functions that Snake calls.")),
                };
            }
            catch (Exception e)
            {
                if (mine != version) return;
                check = null;
                state.Content = Ui.Info(InfoBarSeverity.Error, "", Format.Sentence(Model.Said(e)));
            }
            tryIt.IsEnabled = check?.Info?.CanTry == true;
            if (tryAtOnce && tryIt.IsEnabled) Try(true);
            tryAtOnce = false;
        }
        code.Changed += () =>
        {
            tryIt.IsEnabled = false;
            _ = Check(true);
        };
        state.Content = Ui.Note(Tr.T("Checking the code…"));
        dialog.Opened += (_, _) => _ = Check(false);

        Editors.OnSave(dialog, bad, () =>
        {
            ExtensionCode Typed()
            {
                var typed = Json.Read<ExtensionCode>(Json.Write(x));
                (typed.Name, typed.Code) = (name.Text, code.Text);
                return typed;
            }
            if (changed?.Invoke() is { } elsewhere) return Task.FromResult<Saved>(elsewhere);
            if (Model.Config.Copy().SaveExtension(Typed(), old) is { } no) return Task.FromResult<Saved>(no);
            var saved = Typed();
            return Task.FromResult(Saved.Behind(Model, Tr.F($"Saving \u201c{saved.Name.Trim()}\u201d"), Model.Save(c => c.SaveExtension(Json.Read<ExtensionCode>(Json.Write(saved)), old))));
        });
        await Ui.InTurn(dialog);
        version++;
        Rebuild();
    }
}

/// Asks code about a connection or request that the person picks: a part of
/// the editor's dialog, as a window shows one dialog at a time.
internal sealed class TryPanel(AppModel model)
{
    public StackPanel View { get; } = Ui.Stack(12);
    public Action Back { get; set; } = () => { };
    private string code = "";
    private int turn;

    public async void Open(string text, List<string> functions)
    {
        code = text;
        var mine = ++turn;
        List<FlowRecord> records = [];
        List<Exchange> requests = [];
        string? problem = null;
        Begin(Back);
        View.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }));
        var connections = functions.Contains("connection");
        bool ofRequest = functions.Contains("request"), ofAnswer = functions.Contains("answer");
        try
        {
            if (connections) records = [.. (await model.Helper.RecordsAsync()).OrderByDescending(r => r.Time).Take(50)];
            if (ofRequest || ofAnswer)
                requests = [.. (await model.Helper.LiveAsync(0)).Events.Where(e => e.HasContent == true && !e.WebSocket).OrderByDescending(e => e.Id).Take(50)];
        }
        catch (Exception e) { problem = Format.Sentence(model.Said(e)); }
        if (mine != turn) return;
        Draw();

        void Draw()
        {
            Begin(Back);
            if (problem is not null) View.Children.Add(Ui.Info(InfoBarSeverity.Error, "", problem));
            if (connections)
            {
                View.Children.Add(Ui.Heading(Tr.T("Connections")));
                if (records.Count == 0 && problem is null) View.Children.Add(Ui.Note(Tr.T("No connections yet. Open a site, then come back.")));
                foreach (var r in records)
                    View.Children.Add(Pick(First(r.Name, r.ReverseName, r.Dst), string.Join(" · ", new[] { r.IsLookup ? Tr.T("Name lookup") : r.Dst, r.App.DisplayName }.Where(t => t.Length > 0)), new(r), Draw));
            }
            if (!ofRequest && !ofAnswer) return;
            View.Children.Add(Ui.Heading(Tr.T("Requests")));
            if (requests.Count == 0 && problem is null) View.Children.Add(Ui.Note(Tr.T("No requests are kept. Switch on Live traffic on the Activity page and open an intercepted site, then come back.")));
            foreach (var e in requests)
            {
                var site = e.Host + e.Path;
                var how = $"{e.Method} · {(e.Status is > 0 ? e.Status + " · " : "")}{e.Time.ToLocalTime():T}";
                if (ofRequest) View.Children.Add(Pick(site, how + " · " + Tr.T("Try the request"), new(null, e.Id), Draw));
                if (ofAnswer && e.Status is > 0) View.Children.Add(Pick(site, how + " · " + Tr.T("Try the answer"), new(null, e.Id, true), Draw));
            }
        }
    }

    private static string First(params string?[] names) => names.First(n => !string.IsNullOrEmpty(n)) ?? "";

    private void Begin(Action back)
    {
        View.Children.Clear();
        View.Children.Add(Ui.Button(Tr.T("Back"), "\uE72B", back));
    }

    private Button Pick(string title, string detail, ExtensionSample sample, Action list)
    {
        static string Cut(string t) => t.Length > 300 ? t[..300] : t;
        var b = Ui.Button("", null, () => Show(sample, list));
        b.Content = Ui.Label(Cut(title).ControlsShown(), Cut(detail).ControlsShown());
        (b.HorizontalAlignment, b.HorizontalContentAlignment) = (HorizontalAlignment.Stretch, HorizontalAlignment.Left);
        return b;
    }

    private async void Show(ExtensionSample sample, Action list)
    {
        var mine = ++turn;
        // Back meanwhile: the answer is not shown any more.
        Begin(() =>
        {
            turn++;
            list();
        });
        View.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.T("Asking the code…"))));
        UIElement[] parts;
        try { parts = Result(await model.Helper.TryExtensionAsync(code, sample), sample); }
        catch (Exception e) { parts = [Ui.Info(InfoBarSeverity.Error, "", Format.Sentence(model.Said(e)))]; }
        if (mine != turn) return;
        Begin(list);
        foreach (var p in parts) View.Children.Add(p);
    }

    private static UIElement[] Result(ExtensionTrial t, ExtensionSample sample)
    {
        var parts = new List<UIElement>();
        if (t.Error is { } e) parts.Add(Ui.Info(InfoBarSeverity.Error, "", e.Shown));
        if (t.Outcome is { } said)
        {
            var text = Ui.Heading(said);
            text.TextWrapping = TextWrapping.Wrap;
            parts.Add(text);
        }
        if (t.BodyNote is { } note) parts.Add(Ui.Note(note));
        if (t.Edited == true) parts.Add(Ui.Note(Tr.T("Snake had already changed this message before it was kept, maybe with this extension.")));
        if (t.Log.Count > 0)
        {
            var log = Ui.Text(string.Join("\n", t.Log.Select(l => l.ControlsShown())));
            (log.FontFamily, log.IsTextSelectionEnabled) = (CodeBox.Mono, true);
            parts.AddRange([Ui.Heading(Tr.T("Log")), log]);
        }
        if (t.Lines.Count > 0)
        {
            var title = sample.Connection is not null ? Tr.T("What it was told") : t.Did?.Reply == true ? Tr.T("Its answer") : Tr.T("The message");
            var box = new CodeBox(title) { MaxHeight = 360 };
            box.Show(t.Lines);
            parts.AddRange([Ui.Heading(title), box.View]);
        }
        return [.. parts];
    }
}

/// A box for code: to type in, with the line of an error marked, or to read
/// lines with what changed. One text box, so that thousands of lines are fine.
internal sealed class CodeBox
{
    public static FontFamily Mono { get; } = new("Cascadia Mono, Consolas");
    /// So many coloured words are quick to draw in one box.
    private const int MostParts = 4000;
    private readonly RichEditBox edit;
    private string shown = "", given = "";
    private bool applying, composing;
    /// The text that undo or redo gave, which has its colours and mark of then.
    /// Painted again, nothing could be redone: only where they are others now.
    private string? stepped;
    private readonly PaintedTexts inks = new(), marks = new();
    private readonly Strokes strokes = new();
    /// Letters came or went. The box also says that it changed once for each colour, later.
    private bool typedIn;
    /// There was ever a colour or a mark: before, no text can have one.
    private bool inked, marked;
    /// The line that is marked (0: none, null: not known).
    private int? badLine = 0;
    /// The marks of lines that are only to read.
    private List<Mark> read = [];
    /// It was never on the screen: the text cannot be read back before.
    private bool unseen = true;

    /// A colour behind letters: how much of it there is, of 255.
    private readonly record struct Mark(int Start, int End, int Rgb, byte Alpha);

    private bool Dark => edit.ActualTheme == ElementTheme.Dark;

    private readonly IHelperApi? helper;
    private readonly Func<string?>? type;
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer timer;
    /// The colours of a text of this length, and the text and type they were asked for (null: not yet).
    private List<RulePart> parts = [];
    private int length;
    private (string Text, string? Type)? coloured;
    /// Typed since: a letter that was deleted and typed again has no colour of its own.
    private bool retyped;
    private int asked;

    /// The text can be another one than at first. (One of a box that was
    /// never on the screen is not read back.)
    public bool Touched { get; private set; }

    /// The person typed, or a text was put in.
    public event Action? Changed;

    public FrameworkElement View => edit;
    public double Height { set => edit.Height = value; }
    public double MinHeight { set => edit.MinHeight = value; }
    public double MaxHeight { set => edit.MaxHeight = value; }

    /// helper and type: to colour what is typed; type: as in a Content-Type
    /// header, null when it is no code now.
    public CodeBox(string name, IHelperApi? helper = null, Func<string?>? type = null)
    {
        (this.helper, this.type) = (helper, type);
        edit = new RichEditBox
        {
            AcceptsReturn = true, IsSpellCheckEnabled = false, IsTextPredictionEnabled = false, TextWrapping = TextWrapping.NoWrap, HorizontalAlignment = HorizontalAlignment.Stretch,
            FontFamily = Mono, FontSize = 13, ClipboardCopyFormat = RichEditClipboardFormat.PlainText, DisabledFormattingAccelerators = DisabledFormattingAccelerators.All,
        };
        ScrollViewer.SetHorizontalScrollBarVisibility(edit, ScrollBarVisibility.Auto);
        ScrollViewer.SetVerticalScrollBarVisibility(edit, ScrollBarVisibility.Auto);
        AutomationProperties.SetName(edit, name);
        // Plain text only: formatted text could be there and not be seen.
        edit.AllowDrop = false;
        edit.Paste += (_, args) =>
        {
            args.Handled = true;
            _ = Paste();
        };
        edit.TextChanging += (_, e) => typedIn |= e.IsContentChanging;
        edit.TextChanged += (_, _) =>
        {
            // Before it is seen only the program changes it.
            if (applying || unseen || !typedIn) return;
            typedIn = false;
            if (Now() == shown) return;
            shown = Now();
            if (shown != stepped) WasTyped();
            Touched = true;
            Recolour();
            Changed?.Invoke();
        };
        timer = edit.DispatcherQueue.CreateTimer();
        (timer.Interval, timer.IsRepeating) = (TimeSpan.FromMilliseconds(150), false);
        timer.Tick += (_, _) => _ = Ask();
        edit.SizeChanged += (_, e) =>
        {
            if (!unseen || e.NewSize.Height <= 0) return;
            unseen = false;
            shown = Now();
            _ = Ask();
        };
        // A change of the colours would break off what an input method puts together.
        edit.TextCompositionStarted += (_, _) => composing = true;
        edit.TextCompositionEnded += (_, _) =>
        {
            composing = false;
            Recolour();
        };
        if (helper is not null)
        {
            edit.PreviewKeyDown += (_, e) =>
            {
                if (composing || UndoSteps.Asked(e.Key) is not { } back) return;
                e.Handled = true;
                Step(back);
            };
            UndoSteps.InMenus(edit, Step, () => { });
        }
        Ui.ThemeChanged(edit, () =>
        {
            if (read.Count > 0) Paint(read);
            else if (badLine is > 0 and var line) BadLine = line;
            PaintAgain();
        });
        // The box puts all its text in one colour then.
        edit.IsEnabledChanged += (_, _) => edit.DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, PaintAgain);
        void PaintAgain()
        {
            strokes.Lost();
            PaintLetters();
        }
    }

    /// A box in a form, for a body or the like.
    public static CodeBox Typed(string header, string text, double height, IHelperApi helper, Func<string?> type)
    {
        var box = new CodeBox(header, helper, type) { MinHeight = height };
        box.edit.Header = header;
        if (text.Length > 0) box.Text = text;
        box.edit.Tag = new Editors.Holds(() => box.Text.Replace("\r\n", "\r").Replace('\n', '\r'));
        return box;
    }

    /// Undo (back) or redo, over the colours and marks.
    private void Step(bool back)
    {
        if (composing || !UndoSteps.Take(edit.Document, back, Now)) return;
        stepped = Now();
        // It came with its colours and mark of then.
        (coloured, badLine) = (null, null);
        strokes.Lost();
        Recolour();
    }

    /// The text came by typing or the like, not by undo or redo.
    private void WasTyped()
    {
        (stepped, retyped) = (null, true);
        inks.Typed(shown);
        strokes.Typed(shown);
        marks.Typed(shown);
    }

    /// The text was put in, also where it is the same as before: without its colours and mark.
    private void Anew()
    {
        WasTyped();
        strokes.Lost();
        (coloured, badLine) = (null, null);
    }

    /// The text or its type may be another one: asks for the colours once
    /// nothing was typed for a moment.
    public void Recolour()
    {
        if (helper is null || unseen) return;
        timer.Stop();
        timer.Start();
    }

    private async Task Ask()
    {
        if (helper is null || composing) return;
        var (text, kind) = (Now(), type?.Invoke());
        if (coloured == (text, kind) && !retyped) return;
        var mine = ++asked;
        List<RulePart> got = [];
        if (kind is not null && text.Length > 0)
        {
            try { got = (await helper.ColoursAsync(text, kind)).Parts; }
            catch (Exception) { return; } // an older helper, or none: the letters stay as they are
        }
        // Typed on meanwhile: that is asked about next.
        if (mine != asked || composing || Now() != text) return;
        var plain = !inked || coloured is not null && parts.Count == 0;
        (coloured, retyped) = ((text, kind), false);
        (parts, length) = (got, text.Length);
        var look = CodeColours.Look(parts, Dark);
        if (got.Count == 0 && plain || text == stepped && inks.IsRight(text, look))
        {
            inks.Painted(text, look);
            strokes.Right(text, Inks(text));
        }
        else PaintLetters();
    }

    /// Colours the letters that do not have their colour yet. The marks of
    /// lines are behind them and stay.
    private void PaintLetters()
    {
        if (parts.Count == 0 && coloured is null) return;
        var (text, reading) = (Now(), edit.IsReadOnly);
        applying = true;
        edit.IsReadOnly = false;
        try { UndoSteps.Draw(edit.Document, strokes.To(text, Inks(text))); }
        finally
        {
            edit.IsReadOnly = reading;
            applying = false;
        }
        if (helper is null) return;
        inked |= parts.Count > 0;
        inks.Painted(text, CodeColours.Look(parts, Dark));
    }

    /// How each letter has to look.
    private Ink[] Inks(string text)
    {
        var dark = Dark;
        var all = new Ink[text.Length];
        Array.Fill(all, new Ink(dark ? 0xFFFFFFu : 0u));
        foreach (var p in CodeColours.Fitting(parts, Math.Min(length, text.Length)).Take(MostParts))
            if (CodeColours.Rgb(p.Kind, dark) is { } c) all.AsSpan(p.Start, p.Len).Fill(new Ink(c));
        return all;
    }

    private async Task Paste()
    {
        try
        {
            var from = Windows.ApplicationModel.DataTransfer.Clipboard.GetContent();
            if (!from.Contains(Windows.ApplicationModel.DataTransfer.StandardDataFormats.Text)) return;
            var at = edit.Document.Selection;
            at.SetText(TextSetOptions.None, await from.GetTextAsync());
            strokes.Lost();
            at.SetRange(at.EndPosition, at.EndPosition);
            if (Now() != shown) return;
            // The same text, pasted over itself: nothing else notices it.
            Anew();
            Recolour();
            Changed?.Invoke();
        }
        catch (Exception) { } // another program holds the clipboard: nothing is pasted
    }

    /// The text with \n between lines. One that nobody changed is as it was
    /// put in: other line ends would make it other code.
    public string Text
    {
        get => unseen || Now() is var now && now == Lines(given) ? given : Now();
        set
        {
            Touched |= given.Length > 0 && value != given;
            given = value;
            edit.Document.SetText(TextSetOptions.None, value);
            edit.Document.ClearUndoRedoHistory(); // Ctrl+Z does not empty the box
            shown = Now();
            Anew();
            Recolour();
            Changed?.Invoke();
        }
    }

    private static string Lines(string text) => text.Replace("\r\n", "\n").Replace('\r', '\n').Replace('\v', '\n'); // \v: Shift+Enter

    private string Now()
    {
        edit.Document.GetText(TextGetOptions.None, out var t);
        t = Lines(t);
        return t.EndsWith('\n') ? t[..^1] : t;
    }

    /// Marks a line (0: none).
    public int BadLine
    {
        set
        {
            var text = Now();
            var plain = !marked || badLine == 0;
            badLine = value;
            var look = Dark ? -value : value;
            if (!(value == 0 && plain || text == stepped && marks.IsRight(text, look)))
            {
                Paint(value > 0 && Extensions.LineRange(text, value) is { } at ? [new Mark(at.Start, at.End, 0xC42B1C, 90)] : []);
                marked |= value > 0;
            }
            marks.Painted(text, look);
        }
    }

    /// Shows lines to read.
    public void Show(List<ShownLine> lines)
    {
        var text = new System.Text.StringBuilder();
        (parts, read) = ([], []);
        foreach (var l in lines)
        {
            var start = text.Length;
            text.Append((l.Number?.ToString(System.Globalization.CultureInfo.InvariantCulture) ?? "").PadLeft(5)).Append(' ').Append(string.IsNullOrEmpty(l.Kind) ? " " : l.Kind).Append(' ');
            foreach (var p in CodeColours.Fitting(l.Parts, l.Text.Length)) parts.Add(new RulePart { Start = text.Length + p.Start, Len = p.Len, Kind = p.Kind });
            text.Append(l.Text);
            (int Rgb, byte Alpha)? colour = l.Kind == "+" ? (0x2E9E4F, 60) : l.Kind == "-" ? (0xC42B1C, 60) : l.Odd == true ? (0xE08A00, 70) : null;
            if (colour is { } c)
            {
                // Lines alike that follow each other are one mark.
                if (read.Count > 0 && read[^1] is var last && last.End == start - 1 && (last.Rgb, last.Alpha) == c) read[^1] = last with { End = text.Length };
                else read.Add(new Mark(start, text.Length, c.Rgb, c.Alpha));
            }
            text.Append('\n');
        }
        if (text.Length > 0) text.Length--;
        edit.TextWrapping = TextWrapping.Wrap;
        // A box that is only for reading refuses a text too.
        edit.IsReadOnly = false;
        edit.Document.SetText(TextSetOptions.None, text.ToString());
        strokes.Lost();
        Paint(read);
        length = text.Length;
        PaintLetters();
        edit.IsReadOnly = true;
        edit.Document.Selection.SetRange(0, 0);
    }

    private void Paint(List<Mark> marks)
    {
        var (doc, reading, dark) = (edit.Document, edit.IsReadOnly, Dark);
        // The box draws no half-clear marks: mixed with its background here.
        Color Mixed(Mark m)
        {
            byte Mix(int shift) => (byte)((((m.Rgb >> shift) & 255) * m.Alpha + (dark ? 0x2D : 0xFF) * (255 - m.Alpha)) / 255);
            return Color.FromArgb(255, Mix(16), Mix(8), Mix(0));
        }
        applying = true;
        edit.IsReadOnly = false;
        doc.BatchDisplayUpdates();
        doc.BeginUndoGroup(); // or each colour is a step to undo, and pushes out what was typed
        try
        {
            doc.GetRange(0, int.MaxValue).CharacterFormat.BackgroundColor = TextConstants.AutoColor;
            foreach (var m in marks) doc.GetRange(m.Start, m.End).CharacterFormat.BackgroundColor = Mixed(m);
        }
        finally
        {
            doc.EndUndoGroup();
            doc.ApplyDisplayUpdates();
            edit.IsReadOnly = reading;
            applying = false;
        }
    }
}
