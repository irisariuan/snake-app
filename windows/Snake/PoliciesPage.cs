using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;

namespace Snake;

/// The policies: which programs and destinations go where, at which place.
public sealed class PoliciesPage(AppModel model, Window window) : LivePage(model)
{
    protected override string Key() => Json.Write(new
    {
        Model.Problem, Model.Config.Policies, Model.Config.Folders, Model.Config.Profiles, rp = Model.Status?.Profile?.Id, Model.Config.Global, Model.Config.Routers,
        t = Model.Config.Tunnels.Select(t => new { t.Id, t.Name }).ToList(), Model.Status?.Stopped, home = Model.Status?.Home?.Key,
    });

    /// policy:<id>:<tab number>, folder:<name>.
    protected override void Open(string[] what)
    {
        switch (what[0])
        {
            case "policy": _ = Edit(int.Parse(what[1]), what.Length > 2 ? int.Parse(what[2]) : 0); break;
            case "folder": _ = EditFolder(what[1]); break;
        }
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Title("Policies"), Ui.Across(8,
            Ui.Button("New folder", null, () => _ = EditFolder(null)),
            Ui.Button("New policy", Ui.Glyph.Add, () => _ = Edit(null), accent: true))));
        if (HelperProblem(page)) return;
        page.Children.Add(Ui.Note("A connection follows the first policy in this list that matches it; the numbers show the order. A connection no policy matches goes out directly. " +
            "A setting a policy leaves alone comes from its folder, then from the defaults on the Settings page."));
        var c = Model.Config;
        var list = c.Policies;
        if (list.Count == 0)
            page.Children.Add(Ui.Card(Ui.Text("No policies yet."), Ui.Note("A policy says, for example, \"Firefox and everything it starts go through the Tokyo tunnel\".")));
        string? folder = null;
        // The number column is as wide as the longest number, no wider.
        var numberWidth = Ui.TextWidth(list.Count.ToString());
        var runningNow = c.Profiles.FirstOrDefault(x => x.Id == Model.Status?.Profile?.Id);
        for (var i = 0; i < list.Count; i++)
        {
            var p = list[i];
            var id = p.Id;
            if ((p.Folder ?? "") != (folder ?? ""))
            {
                folder = p.Folder;
                page.Children.Add(FolderHeader(folder));
            }
            var on = new ToggleSwitch { IsOn = p.Enabled, OnContent = "", OffContent = "", MinWidth = 0 };
            on.Toggled += async (_, _) =>
            {
                var want = on.IsOn;
                if (Model.Config.Policies.FirstOrDefault(x => x.Id == id)?.Enabled == want) return;
                await Report(await Model.Save(cfg => cfg.Policies.First(x => x.Id == id).Enabled = want));
            };
            var up = Editors.Up(() => _ = Move(id, -1));
            up.IsEnabled = c.CanMove(id, -1);
            var down = Editors.Down(() => _ = Move(id, 1));
            down.IsEnabled = c.CanMove(id, 1);
            var glyph = p.Kind switch { PolicyKind.Block => Ui.Glyph.Blocked, PolicyKind.Direct => Ui.Glyph.Globe, PolicyKind.Via => Ui.Glyph.Network, _ => Ui.Glyph.Vpn };
            var number = new TextBlock { Text = (i + 1).ToString(), Width = numberWidth, TextAlignment = TextAlignment.Right, Foreground = Ui.Brush("TextFillColorSecondaryBrush"), VerticalAlignment = VerticalAlignment.Center };
            var idle = runningNow is not null && !runningNow.Policies.Contains(p.Id);
            var lead = Ui.Lead(Ui.Icon(glyph, 20), Ui.Label(p.Name.Length > 0 ? p.Name : $"Policy {p.Id}", Does(p) + " " + Covers(p) + (idle ? $" Not in {runningNow!.Name}, the profile running now." : "")));
            var left = new Grid { ColumnSpacing = 12 };
            left.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            left.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            left.Children.Add(number);
            Grid.SetColumn(lead, 1);
            left.Children.Add(lead);
            var card = Ui.Card(Ui.Row(left, Ui.Across(8, on, up, down, Ui.Button("Edit", Ui.Glyph.Edit, () => _ = Edit(id)), Editors.Remove(() => _ = Remove(id)))));
            if (!string.IsNullOrEmpty(folder)) card.Margin = new Thickness(24, 0, 0, 0);
            if (!c.IsOn(p) || idle) card.Opacity = 0.6;
            page.Children.Add(card);
        }
        // Folders without policies still show, so they can be filled or removed.
        foreach (var f in c.Folders.Where(f => list.All(p => p.Folder != f.Name))) page.Children.Add(FolderHeader(f.Name));
    }

    private UIElement FolderHeader(string? name)
    {
        if (string.IsNullOrEmpty(name)) return Ui.Heading("Not in a folder");
        var f = Model.Config.Folders.FirstOrDefault(x => x.Name == name);
        var says = new List<string>();
        if (f?.Off == true) says.Add("turned off");
        if (f?.Tunnels is { Count: > 0 }) says.Add("has its own tunnels");
        if (f?.KillSwitch is { } k) says.Add("kill switch " + (k ? "on" : "off"));
        if (f?.Leak is { IsEmpty: false }) says.Add("has leak protection settings");
        var label = Ui.Lead(Ui.Icon("\uE8B7", 16), Ui.Label(name, says.Count == 0 ? null : "Folder: " + string.Join(", ", says) + "."));
        return Ui.Row(label, Ui.Button("Folder settings", null, () => _ = EditFolder(name)));
    }

    private string Does(Policy p)
    {
        var c = Model.Config;
        string away;
        switch (p.Kind)
        {
            case PolicyKind.Block: away = "Blocks."; break;
            case PolicyKind.Direct: away = "Goes out directly."; break;
            case PolicyKind.Via:
                away = $"Via the router {c.RouterName(p.Via)}" + (p.ViaFallback == Words.FallbackBlock ? ", else blocked." : ", else own tunnels.");
                break;
            default:
                var names = c.TunnelsOf(p).Select(id => c.Tunnels.FirstOrDefault(t => t.Id == id)?.Name ?? id).ToList();
                away = (names.Count == 0 ? "No tunnel chosen." : "Through " + string.Join(", then ", names) + ".") + (c.KillSwitchOf(p) ? " Kill switch on." : " Kill switch off.");
                break;
        }
        var special = p.AtRouters?.Count(e => !e.Value.IsEmpty) ?? 0;
        if (special > 0) away += special == 1 ? " Its own choice at 1 router." : $" Its own choice at {special} routers.";
        return away;
    }

    private static string Covers(Policy p)
    {
        var parts = new List<string>();
        void Count(int n, string one, string many) { if (n > 0) parts.Add(n == 1 ? $"1 {one}" : $"{n} {many}"); }
        Count(p.Apps.Count, "program", "programs");
        Count(p.Domains.Count, "site", "sites");
        Count(p.Asns.Count, "network", "networks");
        Count(p.Cidrs.Count, "address range", "address ranges");
        Count(p.Lists.Count, "rule list", "rule lists");
        if (p.AllTraffic == true) return p.Apps.Count == 0 ? "Covers all traffic." : $"Covers all traffic of {parts[0]}.";
        return parts.Count == 0 ? "No rules yet: covers nothing." : "Covers " + string.Join(", ", parts) + ".";
    }

    private async Task Move(int id, int by) => await Report(await Model.Save(cfg => cfg.Move(id, by)));

    private async Task Remove(int id)
    {
        var p = Model.Config.Policies.FirstOrDefault(x => x.Id == id);
        if (p is null) return;
        if (!await Ui.Confirm(XamlRoot, $"Remove \"{p.Name}\"?", "Its connections then follow the next policy that matches, or go out directly.", "Remove")) return;
        await Report(await Model.Save(cfg => cfg.Policies.RemoveAll(x => x.Id == id)));
    }

    /// The rule list of the editor: one row per rule, each with its kind.
    private sealed class RuleRows(ClientConfig config, RuleKind[] Kinds)
    {
        public static readonly RuleKind[] Apps = [RuleKind.Program, RuleKind.NotProgram];
        public static readonly RuleKind[] Sites = [RuleKind.Site, RuleKind.Asn, RuleKind.Range, RuleKind.List];
        public readonly StackPanel View = new() { Spacing = 6 };
        private readonly List<(ComboBox kind, TextBox value, CheckBox children)> rows = [];

        public void Add(RuleKind kind, string value)
        {
            var k = new ComboBox { Width = 170 };
            foreach (var one in Kinds) k.Items.Add(Rule.Word(one));
            k.SelectedIndex = Array.IndexOf(Kinds, kind);
            var isProgram = kind is RuleKind.Program or RuleKind.NotProgram;
            var starts = new CheckBox { Content = "and what it starts", IsChecked = isProgram && AppRules.HasChildren(value), MinWidth = 0 };
            var v = new TextBox { Text = isProgram ? AppRules.SetChildren([value], false)[0] : value, IsSpellCheckEnabled = false, HorizontalAlignment = HorizontalAlignment.Stretch };
            void Hint()
            {
                var now = Kinds[Math.Max(0, k.SelectedIndex)];
                v.PlaceholderText = now switch
                {
                    RuleKind.Program or RuleKind.NotProgram => @"C:\Program Files\App\app.exe, folder:C:\Tools, where:C:\Users\*\Downloads\**, name:curl or pid:1234",
                    RuleKind.Site => "example.com or *.example.org",
                    RuleKind.Asn => "AS13335",
                    RuleKind.Range => "203.0.113.0/24",
                    _ => config.RuleLists.Count > 0 ? "One of: " + string.Join(", ", config.RuleLists.Select(l => l.Name)) : "The name of a rule list",
                };
                starts.Visibility = now is RuleKind.Program or RuleKind.NotProgram ? Visibility.Visible : Visibility.Collapsed;
            }
            k.SelectionChanged += (_, _) => Hint();
            Hint();
            var row = new Grid { ColumnSpacing = 8 };
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            row.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
            var entry = (k, v, starts);
            var remove = Editors.Remove(() =>
            {
                rows.Remove(entry);
                View.Children.Remove(row);
            });
            row.Children.Add(k);
            Grid.SetColumn(v, 1);
            row.Children.Add(v);
            Grid.SetColumn(starts, 2);
            row.Children.Add(starts);
            Grid.SetColumn(remove, 3);
            row.Children.Add(remove);
            rows.Add(entry);
            View.Children.Add(row);
        }

        public List<Rule> Read() => rows.Where(r => r.value.Text.Trim().Length > 0).Select(r =>
        {
            var kind = Kinds[Math.Max(0, r.kind.SelectedIndex)];
            var text = r.value.Text.Trim();
            if (kind is RuleKind.Program or RuleKind.NotProgram) text = AppRules.SetChildren([text], r.children.IsChecked == true)[0];
            return new Rule(kind, text);
        }).ToList();
    }

    /// The programs running in this sign-in session, sorted by name;
    /// one without a readable path is added as name:<file>.
    private static MenuFlyout RunningMenu(Action<string> add)
    {
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            var me = System.Diagnostics.Process.GetCurrentProcess().SessionId;
            var seen = new Dictionary<string, string>(StringComparer.OrdinalIgnoreCase);
            foreach (var proc in System.Diagnostics.Process.GetProcesses())
            {
                using (proc)
                {
                    try
                    {
                        if (proc.SessionId != me || proc.Id == Environment.ProcessId) continue;
                        string rule;
                        try { rule = proc.MainModule?.FileName ?? "name:" + proc.ProcessName + ".exe"; }
                        catch (Exception) { rule = "name:" + proc.ProcessName + ".exe"; }
                        seen.TryAdd(rule, proc.ProcessName);
                    }
                    catch (Exception) { }
                }
            }
            foreach (var (rule, shown) in seen.OrderBy(x => x.Value, StringComparer.OrdinalIgnoreCase))
            {
                var item = new MenuFlyoutItem { Text = shown };
                ToolTipService.SetToolTip(item, rule);
                item.Click += (_, _) => add(rule);
                menu.Items.Add(item);
            }
            if (menu.Items.Count == 0) menu.Items.Add(new MenuFlyoutItem { Text = "None found", IsEnabled = false });
        };
        return menu;
    }

    /// The editor, for a new policy (id null) or an existing one. It stays
    /// open with the helper's words when the helper refuses the policy.
    private async Task Edit(int? id, int tab = 0)
    {
        var c = Model.Config;
        var p = id is null ? c.NewPolicy() : c.Copy().Policies.FirstOrDefault(x => x.Id == id);
        if (p is null) return;

        // Rules
        var name = new TextBox { Header = "Name", Text = p.Name, PlaceholderText = "Work, Streaming, Games…" };
        var folder = new ComboBox { Header = "Folder", IsEditable = true, HorizontalAlignment = HorizontalAlignment.Stretch, PlaceholderText = "None" };
        foreach (var f in c.FolderNames()) folder.Items.Add(f);
        folder.Text = p.Folder ?? "";
        var all = new CheckBox { Content = "Route all traffic", IsChecked = p.AllTraffic == true };
        var apps = new RuleRows(c, RuleRows.Apps);
        var sites = new RuleRows(c, RuleRows.Sites);
        void Put(RuleKind k, string v) => (RuleRows.Apps.Contains(k) ? apps : sites).Add(k, v);
        foreach (var r in Rule.Of(p)) Put(r.Kind, r.Value);
        var pick = Ui.Button("Add app…", Ui.Glyph.OpenFile, () => { });
        pick.Click += async (_, _) =>
        {
            var picker = new FileOpenPicker(window.AppWindow.Id) { SuggestedStartLocation = PickerLocationId.ComputerFolder };
            picker.FileTypeFilter.Add(".exe");
            var picked = await picker.PickSingleFileAsync();
            if (picked is not null) apps.Add(RuleKind.Program, picked.Path);
        };
        var running = Ui.Button("Add running process", null, () => { });
        running.Flyout = RunningMenu(path => apps.Add(RuleKind.Program, path));
        var pickFolder = Ui.Button("Add folder…", Ui.Glyph.OpenFile, () => { });
        pickFolder.Click += async (_, _) =>
        {
            var picker = new FolderPicker(window.AppWindow.Id) { SuggestedStartLocation = PickerLocationId.ComputerFolder };
            var picked = await picker.PickSingleFolderAsync();
            if (picked is not null) apps.Add(RuleKind.Program, "folder:" + picked.Path);
        };
        var typedApp = Ui.Button("Type one", Ui.Glyph.Add, () => apps.Add(RuleKind.Program, ""));
        var quick = new TextBox { PlaceholderText = "Type or paste sites, networks or ranges, one per line, then press Add", AcceptsReturn = true, MaxHeight = 90, IsSpellCheckEnabled = false, HorizontalAlignment = HorizontalAlignment.Stretch };
        var add = Ui.Button("Add", Ui.Glyph.Add, () =>
        {
            var lines = Lines.Split(quick.Text);
            if (lines.Count == 0) sites.Add(RuleKind.Site, "");
            foreach (var line in lines) Put(Rule.Guess(line), line);
            quick.Text = "";
        });
        // Profiles this policy is in; a new one joins the running profile
        // (else the default) so it works right away.
        var runningProfile = Model.Status?.Profile?.Id ?? c.DefaultProfile;
        var profileBoxes = c.Profiles.Select(pr => (pr.Id, box: new CheckBox
        {
            Content = pr.Name, IsChecked = id is null ? pr.Id == runningProfile : pr.Policies.Contains(p.Id),
        })).ToList();
        var rulesTab = Ui.Stack(12, name, folder,
            Ui.Stack(2, all, Ui.Note("Takes every destination of its programs, or of every program when it names none, except the local network. First in the list it works like an ordinary VPN; last it catches what no other policy took.")),
            Ui.Note("With apps and sites both listed, a connection must match one of each."),
            Ui.Heading("Apps"),
            Ui.Note("A program is its full path, name:curl for a file name anywhere (wildcards and name:/regex/ work), or pid:1234 for one running process."),
            Ui.Note(@"By location: folder:C:\Tools takes every program in that folder and the folders inside it, exact:C:\Tools\a.exe takes that one file, and where: takes a pattern over the whole path, ignoring case. In a pattern * ? [a-z] stay inside one folder name and ** spans folders (where:C:\Users\*\Downloads\**), where:~text means the path contains the text, and where:re: starts a regular expression."),
            apps.View, Ui.Across(8, pick, running, pickFolder, typedApp),
            Ui.Heading("Sites"),
            Ui.Note("Names (example.com, *.example.org), networks (AS13335), address ranges (203.0.113.0/24) or a rule list."),
            sites.View, Ui.Row(quick, add));
        if (profileBoxes.Count > 0)
        {
            rulesTab.Children.Add(Ui.Heading("Profiles"));
            rulesTab.Children.Add(Ui.Note("The policy only works while one of its profiles runs (Profiles page)."));
            foreach (var (_, box) in profileBoxes) rulesTab.Children.Add(box);
        }

        // Away
        var kind = new RadioButtons { Header = "Away from saved routers, matching connections", MaxColumns = 1 };
        kind.Items.Add("Go through my tunnels");
        kind.Items.Add("Go via a saved router, which routes them by its own rules");
        kind.Items.Add("Go out directly");
        kind.Items.Add("Are blocked");
        kind.SelectedIndex = (int)p.Kind;
        var inherited = c.Inherited(p.Folder);
        var inheritedNames = inherited.tunnels.Select(t => c.Tunnels.FirstOrDefault(x => x.Id == t)?.Name ?? t).ToList();
        var (tunnels, readTunnels) = Editors.TunnelOrder(c, p.Tunnels,
            inheritedNames.Count > 0 ? "None ticked: the folder's or the defaults' tunnels are used (" + string.Join(", then ", inheritedNames) + ")." : "Tick at least one tunnel.");
        var (kill, readKill) = Editors.Tri("Kill switch: when no tunnel works", p.KillSwitch, $"As the folder or the defaults say (now: {(inherited.kill ? "refuse" : "go out directly")})",
            "Refuse these connections", "Let them go out directly");
        var tunnelPart = Ui.Stack(12, Ui.Heading("Tunnels, in priority order"), tunnels, kill);
        var via = new ComboBox { Header = "Router", HorizontalAlignment = HorizontalAlignment.Stretch, PlaceholderText = c.Routers.Count == 0 ? "No saved routers yet" : "Choose a router" };
        foreach (var r in c.Routers) via.Items.Add(r.Shown + (string.IsNullOrEmpty(r.Tunnel) ? "  (no tunnel to it yet)" : ""));
        via.SelectedIndex = c.Routers.FindIndex(r => r.Key == p.Via);
        var fallback = new RadioButtons { Header = "While that router cannot be reached", MaxColumns = 1 };
        fallback.Items.Add("Use my tunnels from this policy, then its kill switch");
        fallback.Items.Add("Block these connections");
        fallback.SelectedIndex = p.ViaFallback == Words.FallbackBlock ? 1 : 0;
        var viaPart = Ui.Stack(12, via,
            Ui.Note("On that router's own network the connections go out as they are. Elsewhere they travel through this computer's tunnel to the router, which you choose on the Routers page."),
            fallback);
        var awayTab = Ui.Stack(12, kind, viaPart, tunnelPart);
        void ShowParts()
        {
            viaPart.Visibility = kind.SelectedIndex == (int)PolicyKind.Via ? Visibility.Visible : Visibility.Collapsed;
            var needsTunnels = kind.SelectedIndex == (int)PolicyKind.Tunnel || (kind.SelectedIndex == (int)PolicyKind.Via && fallback.SelectedIndex == 0);
            tunnelPart.Visibility = needsTunnels ? Visibility.Visible : Visibility.Collapsed;
        }
        kind.SelectionChanged += (_, _) => ShowParts();
        fallback.SelectionChanged += (_, _) => ShowParts();
        ShowParts();

        // Routers: one tab, with the router chosen at the top. "Other
        // routers" is what counts at saved routers without a choice of
        // their own.
        var which = new ComboBox { Header = "Router", HorizontalAlignment = HorizontalAlignment.Stretch };
        var places = new Grid();
        var readPlaces = new List<(string key, Func<Place?> read)>();
        foreach (var r in c.Routers)
        {
            var place = p.AtRouters?.GetValueOrDefault(r.Key);
            var setUp = place is { IsEmpty: false };
            var (box, read) = Editors.PlacePicker(c, Model.Status, p, r.Key, place);
            box.Header = "On this router's own network, matching connections";
            which.Items.Add(r.Shown + (setUp ? "  (set up)" : ""));
            if (setUp)
            {
                places.Children.Add(box);
                readPlaces.Add((r.Key, read));
                continue;
            }
            // Not set up: the policy does what "Other routers" says here,
            // until a choice is made for this router.
            box.Visibility = Visibility.Collapsed;
            var button = Ui.Button("Set up for this router", null, () => { }, accent: true);
            var waiting = Ui.Stack(8, Ui.Note("Not set up: here this policy does what \"Other routers\" says."), button);
            button.Click += (_, _) => { waiting.Visibility = Visibility.Collapsed; box.Visibility = Visibility.Visible; };
            places.Children.Add(Ui.Stack(12, waiting, box));
            readPlaces.Add((r.Key, () => box.Visibility == Visibility.Visible ? read() : null));
        }
        var (other, readOther) = Editors.PlacePicker(c, Model.Status, p, null, p.OtherRouters);
        other.Header = "At saved routers without a choice of their own";
        which.Items.Add("Other routers");
        places.Children.Add(Ui.Stack(12, other, Ui.Note("This also counts for routers you save later.")));
        void ShowRouter()
        {
            for (var i = 0; i < places.Children.Count; i++) places.Children[i].Visibility = i == which.SelectedIndex ? Visibility.Visible : Visibility.Collapsed;
        }
        which.SelectionChanged += (_, _) => ShowRouter();
        var homeAt = c.Routers.FindIndex(r => r.Key == Model.Status?.Home?.Key);
        which.SelectedIndex = homeAt >= 0 ? homeAt : 0;
        ShowRouter();
        var routersTab = Ui.Stack(12, which, places);
        if (c.Routers.Count == 0) routersTab.Children.Add(Ui.Note("No saved routers yet. Save your snake router on the Routers page while this computer is on its network."));

        // Leak protection
        var (leak, readLeak) = Editors.LeakEditor(p.Leak, inherited.leak, top: false);

        var tabs = new SelectorBar();
        (string, UIElement)[] panes = [("Rules", rulesTab), ("Away", awayTab), ("Routers", routersTab), ("Leak protection", leak)];
        var body = new Grid();
        foreach (var (text, pane) in panes)
        {
            tabs.Items.Add(new SelectorBarItem { Text = text });
            body.Children.Add(pane);
        }
        void ShowTab()
        {
            var at = Math.Max(0, tabs.Items.IndexOf(tabs.SelectedItem));
            for (var i = 0; i < panes.Length; i++) panes[i].Item2.Visibility = i == at ? Visibility.Visible : Visibility.Collapsed;
        }
        tabs.SelectionChanged += (_, _) => ShowTab();
        tabs.SelectedItem = tabs.Items[Math.Clamp(tab, 0, tabs.Items.Count - 1)];
        ShowTab();

        var problem = Editors.Problem();
        var dialog = Editors.Dialog(XamlRoot, id is null ? "New policy" : "Edit policy", Ui.Stack(14, problem, tabs, body), 640);
        Editors.OnSave(dialog, problem, async () =>
        {
            if (name.Text.Trim().Length == 0) return "Give the policy a name (Rules).";
            var bad = Rule.Apply(p, [.. apps.Read(), .. sites.Read()]);
            if (bad is not null) return bad;
            var (l, leakProblem) = readLeak();
            if (leakProblem is not null) return leakProblem + " (Leak protection)";
            p.Name = name.Text.Trim();
            p.Folder = folder.Text.Trim();
            p.AllTraffic = all.IsChecked == true;
            p.Kind = (PolicyKind)Math.Max(0, kind.SelectedIndex);
            if (p.Kind == PolicyKind.Via)
            {
                if (via.SelectedIndex < 0) return "Choose the router these connections go via (Away).";
                p.Via = c.Routers[via.SelectedIndex].Key;
                p.ViaFallback = fallback.SelectedIndex == 1 ? Words.FallbackBlock : null;
            }
            var usesTunnels = p.Kind == PolicyKind.Tunnel || (p.Kind == PolicyKind.Via && fallback.SelectedIndex == 0);
            p.Tunnels = usesTunnels ? readTunnels() : p.Tunnels;
            p.KillSwitch = usesTunnels ? readKill() : p.KillSwitch;
            p.AtRouters ??= new();
            foreach (var (key, read) in readPlaces)
            {
                if (read() is { } place) p.AtRouters[key] = place;
                else p.AtRouters.Remove(key);
            }
            p.OtherRouters = readOther();
            p.Leak = l;
            p.RouterPolicy = null;
            p.Tidy();
            var newFolder = p.Folder;
            var inProfiles = profileBoxes.Where(b => b.box.IsChecked == true).Select(b => b.Id).ToList();
            return await Model.Save(cfg =>
            {
                cfg.Put(p);
                if (cfg.Profiles.Count > 0) cfg.SetProfilesOf(p.Id, inProfiles);
                if (newFolder is not null && cfg.Folders.All(f => f.Name != newFolder)) cfg.Folders.Add(new Folder { Name = newFolder });
            });
        });
        await dialog.ShowAsync();
        Rebuild();
    }

    /// A folder: its name, a switch for all of its policies, and the
    /// settings its policies get unless they set their own.
    private async Task EditFolder(string? existing)
    {
        var c = Model.Config;
        var f = existing is null ? new Folder() : c.Copy().Folders.FirstOrDefault(x => x.Name == existing) ?? new Folder { Name = existing };
        var name = new TextBox { Header = "Name", Text = f.Name, PlaceholderText = "Work, Games, Family…" };
        var off = new ToggleSwitch { Header = "Policies in this folder", IsOn = f.Off != true, OnContent = "Work as each one is set", OffContent = "All turned off" };
        var globalNames = (c.Global?.Tunnels ?? []).Select(t => c.Tunnels.FirstOrDefault(x => x.Id == t)?.Name ?? t).ToList();
        var (tunnels, readTunnels) = Editors.TunnelOrder(c, f.Tunnels ?? [],
            globalNames.Count > 0 ? "None ticked: the defaults' tunnels are used (" + string.Join(", then ", globalNames) + ")." : "None ticked: each policy chooses its own tunnels.");
        var (kill, readKill) = Editors.Tri("Kill switch: when no tunnel works", f.KillSwitch, $"As the defaults say (now: {(c.Global?.KillSwitch == true ? "refuse" : "go out directly")})",
            "Refuse the connections", "Let them go out directly");
        var (leak, readLeak) = Editors.LeakEditor(f.Leak, c.Global?.Leak, top: false);
        var problem = Editors.Problem();
        var form = Ui.Stack(14, problem, name, off,
            Ui.Note("A folder only organises the list and gives its policies settings; the order of the list still decides which policy a connection follows."),
            Ui.Heading("Tunnels for policies that choose none"), tunnels, kill, Ui.Heading("Leak protection"), leak);
        var dialog = Editors.Dialog(XamlRoot, existing is null ? "New folder" : "Folder settings", form);
        if (existing is not null)
        {
            dialog.SecondaryButtonText = "Remove folder";
            dialog.SecondaryButtonClick += async (_, args) =>
            {
                var wait = args.GetDeferral();
                // Its policies stay, outside any folder.
                var said = await Model.Save(cfg => cfg.RenameFolder(existing, ""));
                if (said is not null) { problem.Message = said; problem.IsOpen = true; args.Cancel = true; }
                wait.Complete();
            };
        }
        Editors.OnSave(dialog, problem, async () =>
        {
            var to = name.Text.Trim();
            if (to.Length == 0) return "Give the folder a name.";
            if (to != existing && c.FolderNames().Contains(to)) return $"There is a folder \"{to}\" already.";
            var (l, leakProblem) = readLeak();
            if (leakProblem is not null) return leakProblem;
            f.Off = off.IsOn ? null : true;
            f.Tunnels = readTunnels();
            f.KillSwitch = readKill();
            f.Leak = l;
            f.Tidy();
            return await Model.Save(cfg =>
            {
                if (existing is not null && existing != to) cfg.RenameFolder(existing, to);
                f.Name = to;
                var at = cfg.Folders.FindIndex(x => x.Name == to);
                if (at >= 0) cfg.Folders[at] = f;
                else cfg.Folders.Add(f);
            });
        });
        await dialog.ShowAsync();
        Rebuild();
    }

    private async Task Report(string? problem)
    {
        if (problem is not null) await Ui.Tell(XamlRoot, "Not saved", problem);
        Rebuild();
    }
}
