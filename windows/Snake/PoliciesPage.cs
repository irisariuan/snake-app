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
        t = Model.Config.Tunnels.Select(t => new { t.Id, t.Label }).ToList(), Model.Status?.Stopped, home = Model.Status?.Home?.Key,
        ways = Model.Status?.Policies?.Select(w => w.Text).ToList(), paused = Model.Status?.Paused is not null,
    });

    /// policy:<id>:<tab number>, folder:<name>, test.
    protected override void Open(string[] what)
    {
        switch (what[0])
        {
            case "policy": _ = Edit(int.Parse(what[1]), what.Length > 2 ? int.Parse(what[2]) : 0, tryRules: what.Length > 3 && what[3] == "try"); break;
            case "test": _ = TestDialog.Show(Model, Root, "mail.example.org"); break;
            case "path": _ = ShowPath(int.Parse(what[1])); break;
            case "folder": _ = EditFolder(what[1]); break;
            // For screenshots: the Work folder collapsed.
            case "collapse": Prefs.Set(Folded("Work"), false); Rebuild(); break;
            // For screenshots: the Work folder moved up one block with its arrows.
            // For screenshots: "Browsers" dragged into the Meetings folder, held under its policy.
            case "drag":
                // Folders open (an earlier picture may have closed one).
                Prefs.Set(Folded("Work"), true);
                Prefs.Set(Folded("Meetings"), true);
                Rebuild();
                DispatcherQueue.TryEnqueue(async () =>
                {
                    await Task.Delay(1000); // laid out first
                    FindList()?.ShowDragForPicture(ListRow.OfPolicy(1), ListRow.OfPolicy(4), 0.7);
                });
                break;
            case "folder-arrows": Prefs.Set(Folded("Work"), true); _ = Step(ListRow.OfFolder("Work"), -1); break;
        }
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Title(Titled(Tr.T("Policies"))), Ui.Across(8,
            Editing(Ui.Button(Tr.T("Test a connection"), null, () => _ = TestDialog.Show(Model, Root))),
            Editing(Ui.Button(Tr.T("New folder"), null, () => _ = EditFolder(null))),
            Editing(Ui.Button(Tr.T("New policy"), Ui.Glyph.Add, () => _ = Edit(null), accent: true)))));
        if (HelperProblem(page)) return;
        page.Children.Add(Ui.Note(Tr.T("A connection follows the first policy in this list that matches it; the numbers show the order. A connection no policy matches goes out directly. A setting a policy leaves alone comes from its folder, then the folders that one is in, then from the Default page.")));
        var c = Model.Config;
        var list = c.Policies;
        if (list.Count == 0)
            page.Children.Add(Ui.Card(Ui.Text(Tr.T("No policies yet.")), Ui.Note(Tr.T("A policy says, for example, \"Firefox and everything it starts go through the Tokyo tunnel\"."))));
        // The number column is as wide as the longest number, no wider.
        var numberWidth = Ui.TextWidth(list.Count.ToString());
        // Each profile keeps its own switches: the rows show the running one's.
        var shown = c.ShownProfile(Model.Status);
        // The list: rows indented by depth, folders that open and close,
        // rows and folders that drag (PolicyListView) or step with arrows.
        var tree = new PolicyTree(c);
        page.Children.Add(new PolicyListView(c,
            row => row.IsFolder
                ? FolderHeader(row.Folder!, c.Policies.Count(p => c.IsIn(p.Folder, row.Folder!)), tree.Rows(row.Folder).Count(r => r.IsFolder))
                : PolicyRow(c, c.Policies.First(p => p.Id == row.Policy), numberWidth, shown),
            IsOpen,
            (name, open) => Prefs.Set(Folded(name), open),
            async (row, folder, index) =>
            {
                // Another app changed the list during the drag: the place is no
                // longer the one that was shown.
                if (Order(c) == Order(Model.Config)) await Report(await Model.Save(cfg => cfg.Move(row, folder, index)));
                else Rebuild();
            },
            on => HoldRedraw = on,
            row =>
            {
                if (row.IsFolder) return c.FolderChain(row.Folder).Any(f => f.Off == true) ? 0.6 : 1;
                var p = c.Policies.First(x => x.Id == row.Policy);
                return !c.IsOn(p, shown) ? 0.6 : 1;
            }));
        if (c.Folders.Count > 0 && list.Count > 0)
            page.Children.Add(Ui.Note(Tr.T("Drag a policy or a folder to move it, or use its arrows. A drop line's indent shows how deep it lands.")));
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")] private static extern void keybd_event(byte key, byte scan, uint flags, nuint extra);

    private static string Order(ClientConfig c) => Json.Write(new { p = c.Policies.Select(p => new { p.Id, p.Folder }), f = c.Folders.Select(f => new { f.Name, f.Parent, f.At }) });

    private Grid PolicyRow(ClientConfig c, Policy p, double numberWidth, int? shown)
    {
        var id = p.Id;
        // The running profile's switch (no profile: the policy's own).
        var on = new ToggleSwitch { IsOn = c.SwitchOn(id, shown), OnContent = "", OffContent = "", MinWidth = 0 };
        on.Toggled += async (_, _) =>
        {
            var want = on.IsOn;
            if (Model.Config.SwitchOn(id, shown) == want) return;
            await Report(await Model.Save(cfg => cfg.SetSwitch(id, want, shown)));
        };
        var row = ListRow.OfPolicy(id);
        var up = Editors.Up(() => _ = Step(row, -1));
        up.IsEnabled = c.CanStep(row, -1, f => !IsOpen(f));
        var down = Editors.Down(() => _ = Step(row, 1));
        down.IsEnabled = c.CanStep(row, 1, f => !IsOpen(f));
        var glyph = p.Kind switch { PolicyKind.Block => Ui.Glyph.Blocked, PolicyKind.Direct => Ui.Glyph.Globe, PolicyKind.Via => Ui.Glyph.Network, _ => Ui.Glyph.Vpn };
        // The number sits where a folder's arrow sits, so a level lines up.
        var number = new TextBlock { Text = (c.Policies.IndexOf(p) + 1).ToString(), MinWidth = 28, Width = Math.Max(28, numberWidth), TextAlignment = TextAlignment.Center, Foreground = Ui.Brush("TextFillColorSecondaryBrush"), VerticalAlignment = VerticalAlignment.Center };
        // What it covers, then how its connections go right now (the
        // helper's phrases, the same on every app).
        var way = PolicyWays.Line(p, c, Model.Status, shown);
        var lead = Ui.Lead(Ui.Icon(glyph, 20), Ui.Label(p.Name.Length > 0 ? p.Name : Tr.F($"Policy {p.Id}"), Covers(p) + (way is null ? "" : " " + way + ".")));
        var left = new Grid { ColumnSpacing = 8 };
        left.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        left.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        left.Children.Add(number);
        Grid.SetColumn(lead, 1);
        left.Children.Add(lead);
        return Ui.Row(left, Ui.Across(8, on, PathDialog.Button(p.Name, () => _ = ShowPath(id)), up, down, Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => _ = Edit(id)), Editors.Remove(() => _ = Remove(id))));
    }

    private async Task ShowPath(int id)
    {
        if (Model.Config.Policies.Find(p => p.Id == id) is { } p) await PathDialog.Show(Model, Root, NetworkPath.OfPolicy(id), p.Name.Length > 0 ? p.Name : Tr.F($"Policy {id}"));
    }

    private PolicyListView? FindList()
    {
        var stack = new Stack<DependencyObject>([this]);
        while (stack.Count > 0)
        {
            var d = stack.Pop();
            if (d is PolicyListView v) return v;
            for (var i = 0; i < Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChildrenCount(d); i++) stack.Push(Microsoft.UI.Xaml.Media.VisualTreeHelper.GetChild(d, i));
        }
        return null;
    }

    /// Whether the person left a folder open (the default) or closed.
    private bool IsOpen(string folder) => Prefs.Get(Folded(folder), true);

    /// Where that is kept: apart for each computer.
    private string Folded(string folder) => "folderOpen:" + (Model.Computer is { } c ? c.Id + ":" : "") + folder;

    private Grid FolderHeader(string name, int count, int folders)
    {
        var f = Model.Config.Folders.FirstOrDefault(x => x.Name == name);
        var says = new List<string>();
        if (f?.Off == true) says.Add(Tr.T("turned off"));
        if (f?.Tunnels is { Count: > 0 }) says.Add(Tr.T("has its own tunnels"));
        if (f?.KillSwitch is { } k) says.Add(k ? Tr.T("kill switch on") : Tr.T("kill switch off"));
        if (f?.Leak is { IsEmpty: false }) says.Add(Tr.T("has leak protection settings"));
        says.Insert(0, count == 1 ? Tr.T("1 policy") : Tr.F($"{count} policies"));
        if (folders > 0) says.Insert(1, folders == 1 ? Tr.T("1 folder") : Tr.F($"{folders} folders"));
        var label = Ui.Lead(Ui.Icon("\uE8B7", 16), Ui.Label(name, string.Join(", ", says) + "."));
        // The whole folder moves, with all in it: past the row next to it,
        // into an open folder next to it, or out at its folder's edge.
        var c = Model.Config;
        var me = ListRow.OfFolder(name);
        var up = Editors.Up(() => _ = Step(me, -1));
        up.IsEnabled = c.CanStep(me, -1, f => !IsOpen(f));
        var down = Editors.Down(() => _ = Step(me, 1));
        down.IsEnabled = c.CanStep(me, 1, f => !IsOpen(f));
        ToolTipService.SetToolTip(up, Tr.T("Move the folder up"));
        ToolTipService.SetToolTip(down, Tr.T("Move the folder down"));
        return Ui.Row(label, Ui.Across(8, up, down, Ui.Button(Tr.T("Folder settings"), null, () => _ = EditFolder(name))));
    }

    private static string Covers(Policy p)
    {
        var parts = new List<string>();
        void Count(int n, string one, string many) { if (n > 0) parts.Add(n == 1 ? one : many); }
        Count(p.Apps.Count, Tr.T("1 program"), Tr.F($"{p.Apps.Count} programs"));
        Count(p.Domains.Count, Tr.T("1 site"), Tr.F($"{p.Domains.Count} sites"));
        Count(p.Asns.Count, Tr.T("1 network"), Tr.F($"{p.Asns.Count} networks"));
        Count(p.Cidrs.Count, Tr.T("1 address range"), Tr.F($"{p.Cidrs.Count} address ranges"));
        Count(p.Lists.Count, Tr.T("1 rule list"), Tr.F($"{p.Lists.Count} rule lists"));
        if (p.AllTraffic == true) return p.Apps.Count == 0 ? Tr.T("Covers all traffic.") : Tr.F($"Covers all traffic of {parts[0]}.");
        return parts.Count == 0 ? Tr.T("No rules yet: covers nothing.") : Tr.F($"Covers {string.Join(", ", parts)}.");
    }

    /// An arrow: within a block a swap; at a folder's edge the policy steps
    /// into the next block (or over a collapsed folder), see Editing.Move.
    /// One arrow step of a policy or a folder; closed folders are passed in one step.
    private async Task Step(ListRow row, int by) => await Report(await Model.Save(cfg => cfg.Step(row, by, f => !IsOpen(f))));

    private async Task Remove(int id)
    {
        var p = Model.Config.Policies.FirstOrDefault(x => x.Id == id);
        if (p is null) return;
        if (!await Ui.Confirm(Root, Tr.F($"Remove \"{p.Name}\"?"), Tr.T("Its connections then follow the next policy that matches, or go out directly."), Tr.T("Remove"))) return;
        await Report(await Model.Save(cfg => cfg.Policies.RemoveAll(x => x.Id == id)));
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
            if (menu.Items.Count == 0) menu.Items.Add(new MenuFlyoutItem { Text = Tr.T("None found"), IsEnabled = false });
        };
        return menu;
    }

    /// The editor, for a new policy (id null) or an existing one. It stays
    /// open with the helper's words when the helper refuses the policy.
    private async Task Edit(int? id, int tab = 0, bool tryRules = false)
    {
        var c = Model.Config;
        var p = id is null ? c.NewPolicy() : c.Copy().Policies.FirstOrDefault(x => x.Id == id);
        if (p is null) return;
        var changed = id is null ? null : Model.Watch(x => new { p = x.Policies.Find(y => y.Id == id), on = x.Profiles.Where(y => y.Policies.Contains(id.Value)).Select(y => y.Id).Order() });
        var known = c.Policies.Select(x => x.Id).ToHashSet();

        // Rules
        var name = new TextBox { Header = Tr.T("Name"), Text = p.Name, PlaceholderText = Tr.T("Work, Streaming, Games…") };
        var (folder, readFolder) = Editors.Named(Tr.T("Folder"), c.FolderNames(), p.Folder, Tr.T("New folder…"));
        var all = new CheckBox { Content = Tr.T("Route all traffic"), IsChecked = p.AllTraffic == true };
        var apps = new RuleEditor(Model.Helper, RulesText.ModeApps, Tr.T("Apps"), RulesText.Apps(p), @"app:C:\Program Files\App\app.exe", filesHere: Model.Computer is null);
        var sites = new RuleEditor(Model.Helper, RulesText.ModeSites, Tr.T("Sites"), RulesText.Sites(p), "example.com", filesHere: Model.Computer is null) { Apps = apps };
        var pick = Ui.Button(Tr.T("Add app…"), Ui.Glyph.OpenFile, () => { });
        pick.Click += async (_, _) =>
        {
            var picker = new FileOpenPicker(window.AppWindow.Id) { SuggestedStartLocation = PickerLocationId.ComputerFolder };
            picker.FileTypeFilter.Add(".exe");
            var picked = await picker.PickSingleFileAsync();
            if (picked is not null) apps.AddLine("app:" + picked.Path);
        };
        var running = Ui.Button(Tr.T("Add running process"), null, () => { });
        running.Flyout = RunningMenu(path => apps.AddLine("app:" + path));
        var pickFolder = Ui.Button(Tr.T("Add folder…"), Ui.Glyph.OpenFile, () => { });
        pickFolder.Click += async (_, _) =>
        {
            var picker = new FolderPicker(window.AppWindow.Id) { SuggestedStartLocation = PickerLocationId.ComputerFolder };
            var picked = await picker.PickSingleFolderAsync();
            if (picked is not null) apps.AddLine("app:folder:" + picked.Path);
        };
        // Rule lists are picked, not typed.
        var listBoxes = c.RuleLists.Select(l => (l.Name, box: new CheckBox { Content = l.Name, IsChecked = p.Lists.Contains(l.Name) })).ToList();
        foreach (var gone in p.Lists.Where(n => c.RuleLists.All(l => l.Name != n)))
            listBoxes.Add((gone, new CheckBox { Content = gone + Tr.T(" (no longer saved)"), IsChecked = true }));
        // Profiles this policy is in; a new one joins the running profile
        // (else the default) so it works right away.
        var runningProfile = Model.Status?.Profile?.Id ?? c.DefaultProfile;
        var profileBoxes = c.Profiles.Select(pr => (pr.Id, box: new CheckBox
        {
            Content = pr.Name, IsChecked = id is null ? pr.Id == runningProfile : pr.Policies.Contains(p.Id),
        })).ToList();
        // With profiles, the policy's own switch counts only while none runs.
        var ownSwitch = new CheckBox { Content = Tr.T("When no profile runs"), IsChecked = p.Enabled };
        // "Route all traffic" takes every site, so the Sites box and the rule
        // lists are hidden. They stay in the policy and are not used
        // meanwhile. An older helper leaves private networks out, and goes
        // by the saved rules all the same.
        var knowsPrivate = Model.Status?.Knows("all_private") ?? true;
        var both = Ui.Note(Tr.T("With apps and sites both listed, a connection must match one of each."));
        var hiddenNote = Ui.Note("");
        var sitesPart = Ui.Stack(12, Ui.Heading(Tr.T("Sites")),
            Ui.Note(Tr.T("Names (example.com, *.example.org), networks (asn:13335) and address ranges (cidr:203.0.113.0/24). app[tag=web]:example.com is for the programs with that tag only, app:(name:curl):example.com for one program that needs no line above.")),
            sites.View);
        if (listBoxes.Count > 0)
        {
            sitesPart.Children.Add(Ui.Heading(Tr.T("Rule lists")));
            foreach (var (_, box) in listBoxes) sitesPart.Children.Add(box);
            sitesPart.Children.Add(Ui.Note(Tr.T("The rules of a list count as if they stood in this policy. Change the lists themselves under Rule lists.")));
        }
        // The text of a box that was never on the screen is not read back.
        var savedSites = RulesText.Sites(p);
        var sitesSeen = false;
        string SitesText() => sitesSeen ? sites.Text() : savedSites;
        void ShowSites(bool show)
        {
            sitesSeen |= show;
            both.Visibility = sitesPart.Visibility = show ? Visibility.Visible : Visibility.Collapsed;
            var note = show ? null : !knowsPrivate ? Tr.T("The Snake that runs the policies is older: with this on, private networks still stay outside the tunnel and saved rules still count. Update it to change that.") : RulesText.HiddenNote(SitesText(), listBoxes.Count(x => x.box.IsChecked == true));
            hiddenNote.Text = note ?? "";
            hiddenNote.Visibility = note is null ? Visibility.Collapsed : Visibility.Visible;
        }
        all.Checked += (_, _) => ShowSites(false);
        all.Unchecked += (_, _) => ShowSites(true);
        ShowSites(all.IsChecked != true);
        var rulesTab = Ui.Stack(12, name, folder,
            Ui.Stack(2, all, Ui.Note(Tr.T("Takes every destination of its programs, or of every program when it names none, private networks behind the tunnel included. Only the network the computer is on now stays direct. A private address the tunnel does not lead to cannot be reached. First in the list it works like an ordinary VPN; last it catches what no other policy took.")), hiddenNote),
            both,
            Ui.Heading(Tr.T("Apps")),
            Ui.Note(Tr.T("One rule per line, coloured as it is read; a wavy line marks a problem. Suggestions come as you type (Ctrl+Space). Lines starting with # are notes and are not kept.")),
            new Expander
            {
                Header = Tr.T("How to write app rules"), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
                Content = Ui.Stack(6,
                    Ui.Note(Tr.T(@"app:C:\Program Files\App\app.exe is one program by its full path; app:name:curl a file name anywhere (wildcards and name:/regex/ work); app:pid:1234 one running process. !app: leaves a program out; app:children: also covers the programs it starts.")),
                    Ui.Note(Tr.T(@"By location: app:folder:C:\Tools takes every program in that folder and the folders inside it, app:exact:C:\Tools\a.exe that one file, and app:where: a pattern over the whole path, ignoring case. In a pattern * ? [a-z] stay inside one folder name and ** spans folders (where:C:\Users\*\Downloads\**), where:~text means the path contains the text, and where:re: starts a regular expression.")),
                    Ui.Note(Tr.T(@"Only some sites of a program: app[tag=web;route=false]:C:\Program Files\App\app.exe gives the program a name, and lines such as app[tag=web]:example.com under Sites say what is routed for it. Without route=false the program is covered as usual. Programs with the same tag are a group."))),
            },
            // They look on this computer.
            apps.View, Model.Computer is null ? Ui.Across(8, pick, running, pickFolder) : Ui.Across(8),
            sitesPart);
        var knowsDrop = Model.Status?.Knows("drop_mode") ?? true;
        var blocked = new RadioButtons { Header = Tr.T("Blocked connections are"), MaxColumns = 2, IsEnabled = knowsDrop };
        blocked.Items.Add(Tr.T("Refused at once"));
        blocked.Items.Add(Tr.T("Left unanswered"));
        blocked.SelectedIndex = p.Pretends ? 1 : 0;
        rulesTab.Children.Add(blocked);
        rulesTab.Children.Add(knowsDrop
            ? Ui.Note(Tr.T("For drop: rules and for a policy that blocks. Left unanswered, a connection opens and stays silent, so the app does not learn that it is blocked and waits. A rule can say it for itself: drop[type=pretend]:ads.example.com or drop[type=reject]:ads.example.com."))
            : Editors.Older(false));
        rulesTab.Children.Add(Ui.Note(Tr.T("A blocked site’s name is still looked up. To refuse the lookup too, write drop[blockDNS=true]:ads.example.com.")));
        rulesTab.Children.Add(Ui.Note(Tr.T("Some apps use an address without looking up a name. A route: rule can match the address’s own name too: route[matchReverseDNS=true]:**.example.com. Many addresses have no such name or only a general one, so do not rely on it alone.")));
        if (profileBoxes.Count > 0)
        {
            rulesTab.Children.Add(Ui.Heading(Tr.T("On in")));
            rulesTab.Children.Add(Ui.Note(Tr.T("Each profile keeps its own on and off for every policy: switching profile switches the policies too. The switch in the policy list changes the profile running now.")));
            foreach (var (_, box) in profileBoxes) rulesTab.Children.Add(box);
            rulesTab.Children.Add(ownSwitch);
        }

        // Away
        var kind = new RadioButtons { Header = Tr.T("Away from saved routers, matching connections"), MaxColumns = 1 };
        kind.Items.Add(Tr.T("Go through my tunnels"));
        kind.Items.Add(Tr.T("Go via a saved router, which routes them by its own rules"));
        kind.Items.Add(Tr.T("Go out directly"));
        kind.Items.Add(Tr.T("Are blocked"));
        kind.SelectedIndex = (int)p.Kind;
        var inherited = c.Inherited(p.Folder);
        var inheritedNames = inherited.tunnels.Select(c.TunnelLabel).ToList();
        var knowsSelection = Model.Status?.Knows("selection") ?? true;
        var first = new RadioButtons { Header = Tr.T("Use first"), MaxColumns = 2, IsEnabled = knowsSelection };
        first.Items.Add(Tr.T("The top one"));
        first.Items.Add(Tr.T("The fastest"));
        first.SelectedIndex = p.Fastest ? 1 : 0;
        var firstNote = Ui.Note("");
        var tunnelsTitle = Ui.Heading("");
        void ShowFirst()
        {
            tunnelsTitle.Text = first.SelectedIndex == 1 ? Tr.T("Tunnels") : Tr.T("Tunnels, in priority order");
            firstNote.Text = first.SelectedIndex == 1
            ? Tr.T("The tunnel that answers fastest is tried first, then the others from the top. It changes only for one that is clearly faster, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake opens a connection through each every 2 minutes while you use them.")
            : Tr.T("The tunnels are tried in the order above.");
        }
        first.SelectionChanged += (_, _) => ShowFirst();
        ShowFirst();
        var (tunnels, readTunnels) = Editors.TunnelOrder(c, p.Tunnels,
            inheritedNames.Count > 0 ? Tr.F($"None ticked: the tunnels of the folder, or of the Default page, are used ({string.Join(Tr.T(", then "), inheritedNames)}).") : Tr.T("Tick at least one tunnel."), first);
        var (kill, readKill) = Editors.Tri(Tr.T("Kill switch: when no tunnel works"), p.KillSwitch, Tr.F($"As the folder or the Default page says (now: {(inherited.kill ? Tr.T("refuse") : Tr.T("go out directly"))})"),
            Tr.T("Refuse these connections"), Tr.T("Let them go out directly"));
        var knowsCountry = Model.Status?.Knows("country") ?? true;
        var countries = Countries.All(p.Country);
        var country = new ComboBox { Header = Tr.T("Must come out in"), HorizontalAlignment = HorizontalAlignment.Stretch, IsEnabled = knowsCountry };
        country.Items.Add(Tr.T("Any country"));
        foreach (var (_, called) in countries) country.Items.Add(called);
        country.SelectedIndex = countries.FindIndex(x => x.Code == p.Country) + 1;
        var tunnelPart = Ui.Stack(12, tunnelsTitle, tunnels, first, knowsSelection ? firstNote : Editors.Older(false), country,
            knowsCountry ? Ui.Note(Tr.T("A tunnel known to come out in another country is not used by this policy, and when none is left the kill switch decides. Snake asks ipinfo.io through each tunnel where it comes out; until the first answer the tunnel is used.")) : Editors.Older(false),
            kill);
        var via = new ComboBox { Header = Tr.T("Router"), HorizontalAlignment = HorizontalAlignment.Stretch, PlaceholderText = c.Routers.Count == 0 ? Tr.T("No saved routers yet") : Tr.T("Choose a router") };
        foreach (var r in c.Routers) via.Items.Add(r.Shown + (string.IsNullOrEmpty(r.Tunnel) ? Tr.T("  (no tunnel to it yet)") : ""));
        via.SelectedIndex = c.Routers.FindIndex(r => r.Key == p.Via);
        var fallback = new RadioButtons { Header = Tr.T("While that router cannot be reached"), MaxColumns = 1 };
        fallback.Items.Add(Tr.T("Use my tunnels from this policy, then its kill switch"));
        fallback.Items.Add(Tr.T("Block these connections"));
        fallback.SelectedIndex = p.ViaFallback == Words.FallbackBlock ? 1 : 0;
        var viaPart = Ui.Stack(12, via,
            Ui.Note(Tr.F($"On that router's own network the connections go out as they are. Elsewhere they travel through the tunnel of {Model.Here} to the router, which you choose on the Routers page.")),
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
        var which = new ComboBox { Header = Tr.T("Router"), HorizontalAlignment = HorizontalAlignment.Stretch };
        var places = new Grid();
        var readPlaces = new List<(string key, Func<Place?> read)>();
        foreach (var r in c.Routers)
        {
            var place = p.AtRouters?.GetValueOrDefault(r.Key);
            var setUp = place is { IsEmpty: false };
            var (box, read) = Editors.PlacePicker(c, Model.Status, Model.Here, p, r.Key, place);
            box.Header = Tr.T("On this router's own network, matching connections");
            which.Items.Add(r.Shown + (setUp ? Tr.T("  (set up)") : ""));
            if (setUp)
            {
                places.Children.Add(box);
                readPlaces.Add((r.Key, read));
                continue;
            }
            // Not set up: the policy does what "Other routers" says here,
            // until a choice is made for this router.
            box.Visibility = Visibility.Collapsed;
            var button = Ui.Button(Tr.T("Set up for this router"), null, () => { }, accent: true);
            var waiting = Ui.Stack(8, Ui.Note(Tr.T("Not set up: here this policy does what \"Other routers\" says.")), button);
            button.Click += (_, _) => { waiting.Visibility = Visibility.Collapsed; box.Visibility = Visibility.Visible; };
            places.Children.Add(Ui.Stack(12, waiting, box));
            readPlaces.Add((r.Key, () => box.Visibility == Visibility.Visible ? read() : null));
        }
        var (other, readOther) = Editors.PlacePicker(c, Model.Status, Model.Here, p, null, p.OtherRouters);
        other.Header = Tr.T("At saved routers without a choice of their own");
        which.Items.Add(Tr.T("Other routers"));
        places.Children.Add(Ui.Stack(12, other, Ui.Note(Tr.T("This also counts for routers you save later."))));
        void ShowRouter()
        {
            for (var i = 0; i < places.Children.Count; i++) places.Children[i].Visibility = i == which.SelectedIndex ? Visibility.Visible : Visibility.Collapsed;
        }
        which.SelectionChanged += (_, _) => ShowRouter();
        var homeAt = c.Routers.FindIndex(r => r.Key == Model.Status?.Home?.Key);
        which.SelectedIndex = homeAt >= 0 ? homeAt : 0;
        ShowRouter();
        var routersTab = Ui.Stack(12, which, places);
        if (c.Routers.Count == 0) routersTab.Children.Add(Ui.Note(Tr.F($"No saved routers yet. Save your snake router on the Routers page while {Model.Here} is on its network.")));

        // Leak protection
        var (leak, readLeak) = Editors.LeakEditor(c, Model.Status, p.Leak, inherited.leak, top: false);

        var tabs = new SelectorBar();
        (string, UIElement)[] panes = [(Tr.T("Rules"), rulesTab), (Tr.T("Away"), awayTab), (Tr.T("Routers"), routersTab), (Tr.T("Leak protection"), leak)];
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
        var dialog = Editors.Dialog(Root, id is null ? Tr.T("New policy") : Tr.T("Edit policy"), Ui.Stack(14, problem, tabs, body), 640);
        // For screenshots (SNAKE_OPEN=policy:<id>:0:try): a few typed lines, a problem and suggestions.
        if (tryRules)
            dialog.Opened += async (_, _) =>
            {
                sites.AddLine("asn:abc");
                apps.AddLine("app:pid:abc");
                await Task.Delay(800);
                apps.AddLine("app:fo");
                apps.SuggestAtEnd();
                // PROBE, taken out again before the merge.
                var old = new ComboBox { Header = "old", IsEditable = true, PlaceholderText = "None" };
                foreach (var f in c.FolderNames()) old.Items.Add(f);
                old.Text = "Work";
                void Say(string at) => App.Note("trace", $"PROBE {at}: text='{old.Text}' index={old.SelectedIndex}");
                Say("before loading");
                rulesTab.Children.Insert(0, old);
                await Task.Delay(300); Say("on the screen");
                old.IsDropDownOpen = true; await Task.Delay(500); Say("list open");
                old.IsDropDownOpen = false; await Task.Delay(500); Say("list closed");
                old.Focus(FocusState.Keyboard); await Task.Delay(300); Say("focused");
                name.Focus(FocusState.Keyboard); await Task.Delay(300); Say("focus left");
                var second = new ComboBox { Header = "old, not touched", IsEditable = true, PlaceholderText = "None" };
                foreach (var f in c.FolderNames()) second.Items.Add(f);
                second.Text = "Work";
                rulesTab.Children.Insert(0, second);
                await Task.Delay(300);
                second.Focus(FocusState.Keyboard); await Task.Delay(300);
                name.Focus(FocusState.Keyboard); await Task.Delay(300);
                App.Note("trace", $"PROBE only focused and left: text='{second.Text}' index={second.SelectedIndex}");
                var third = new ComboBox { Header = "old, Escape", IsEditable = true, PlaceholderText = "None" };
                foreach (var f in c.FolderNames()) third.Items.Add(f);
                third.Text = "Work";
                rulesTab.Children.Insert(0, third);
                await Task.Delay(300);
                third.IsDropDownOpen = true; await Task.Delay(500);
                keybd_event(0x1B, 0, 0, 0); keybd_event(0x1B, 0, 2, 0); await Task.Delay(500);
                App.Note("trace", $"PROBE list closed with Escape: open={third.IsDropDownOpen} text='{third.Text}' index={third.SelectedIndex}");
            };
        Editors.OnSave(dialog, problem, async () =>
        {
            if (name.Text.Trim().Length == 0) return Tr.T("Give the policy a name (Rules).");
            if (readFolder() is not { } inFolder) return Tr.T("Give the folder a name.");
            if (await apps.Problem() is { } appsBad) return appsBad;
            if (await sites.Problem() is { } sitesBad)
            {
                ShowSites(true);
                return sitesBad;
            }
            var bad = Rule.Apply(p, [.. RulesText.Read(apps.Text(), SitesText()),
                .. listBoxes.Where(x => x.box.IsChecked == true).Select(x => new Rule(RuleKind.List, x.Name))]);
            if (bad is not null) return bad;
            var (l, leakProblem) = readLeak();
            if (leakProblem is not null) return leakProblem + Tr.T(" (Leak protection)");
            p.Name = name.Text.Trim();
            p.Folder = inFolder;
            p.AllTraffic = all.IsChecked == true;
            p.Kind = (PolicyKind)Math.Max(0, kind.SelectedIndex);
            if (p.Kind == PolicyKind.Via)
            {
                if (via.SelectedIndex < 0) return Tr.T("Choose the router these connections go via (Away).");
                p.Via = c.Routers[via.SelectedIndex].Key;
                p.ViaFallback = fallback.SelectedIndex == 1 ? Words.FallbackBlock : null;
            }
            var usesTunnels = p.Kind == PolicyKind.Tunnel || (p.Kind == PolicyKind.Via && fallback.SelectedIndex == 0);
            p.Tunnels = usesTunnels ? readTunnels() : p.Tunnels;
            p.Fastest = usesTunnels ? first.SelectedIndex == 1 : p.Fastest;
            p.Country = !usesTunnels ? p.Country : country.SelectedIndex > 0 ? countries[country.SelectedIndex - 1].Code : null;
            p.KillSwitch = usesTunnels ? readKill() : p.KillSwitch;
            p.AtRouters ??= new();
            foreach (var (key, read) in readPlaces)
            {
                if (read() is { } place) p.AtRouters[key] = place;
                else p.AtRouters.Remove(key);
            }
            p.OtherRouters = readOther();
            p.Leak = l;
            p.Pretends = blocked.SelectedIndex == 1;
            p.RouterPolicy = null;
            p.Tidy();
            if (changed?.Invoke() is { } elsewhere) return elsewhere;
            // One of this name came while the dialog was open: also when this
            // one was saved before and only the answer was lost.
            if (id is null && Model.Config.Policies.Any(x => x.Name == p.Name && !known.Contains(x.Id)))
            {
                known.UnionWith(Model.Config.Policies.Select(x => x.Id));
                return Tr.F($"\u201c{p.Name}\u201d is on the list already. Save again to add another one, or cancel to keep that one.");
            }
            var newFolder = p.Folder;
            var inProfiles = profileBoxes.Where(b => b.box.IsChecked == true).Select(b => b.Id).ToList();
            if (profileBoxes.Count > 0) p.Enabled = ownSwitch.IsChecked == true;
            return Saved.Behind(Model, Tr.F($"Saving \u201c{p.Name}\u201d"), Model.Save(cfg =>
            {
                // The number may have been taken meanwhile, by another app.
                if (id is null) p.Id = cfg.NextPolicyId();
                cfg.Put(p);
                if (cfg.Profiles.Count > 0) cfg.SetProfilesOf(p.Id, inProfiles);
                if (newFolder is not null && cfg.Folders.All(f => f.Name != newFolder)) cfg.Folders.Add(new Folder { Name = newFolder });
            }));
        });
        await Ui.InTurn(dialog);
        Rebuild();
    }

    /// A folder: its name, a switch for all of its policies, and the
    /// settings its policies get unless they set their own.
    private async Task EditFolder(string? existing)
    {
        var c = Model.Config;
        var f = existing is null ? new Folder() : c.Copy().Folders.FirstOrDefault(x => x.Name == existing) ?? new Folder { Name = existing };
        var changed = existing is null ? null : Model.Watch(x => x.Folders.Find(y => y.Name == existing));
        var name = new TextBox { Header = Tr.T("Name"), Text = f.Name, PlaceholderText = Tr.T("Work, Games, Family…") };
        var off = new ToggleSwitch { Header = Tr.T("Policies in this folder"), IsOn = f.Off != true, OnContent = Tr.T("Work as each one is set"), OffContent = Tr.T("All turned off") };
        // Folders can be in folders: settings come from the innermost out.
        var inFolder = new ComboBox { Header = Tr.T("Inside folder"), HorizontalAlignment = HorizontalAlignment.Stretch };
        inFolder.Items.Add(Tr.T("None (top of the list)"));
        var choices = c.ParentChoices(existing);
        foreach (var n in choices) inFolder.Items.Add(n);
        inFolder.SelectedIndex = string.IsNullOrEmpty(f.Parent) ? 0 : Math.Max(0, choices.IndexOf(f.Parent) + 1);
        // What this folder gets from above: the folder it is in (and so on out), then the Default page.
        var above = c.Inherited(string.IsNullOrEmpty(f.Parent) ? null : f.Parent);
        var outermost = string.IsNullOrEmpty(f.Parent);
        var aboveNames = string.Join(Tr.T(", then "), above.tunnels.Select(c.TunnelLabel));
        var aboveKill = above.kill ? Tr.T("refuse") : Tr.T("go out directly");
        var (tunnels, readTunnels) = Editors.TunnelOrder(c, f.Tunnels ?? [],
            aboveNames.Length == 0 ? Tr.T("None ticked: each policy chooses its own tunnels.")
            : outermost ? Tr.F($"None ticked: the tunnels of the Default page are used ({aboveNames}).") : Tr.F($"None ticked: the tunnels of the folders above, or of the Default page, are used ({aboveNames})."));
        var (kill, readKill) = Editors.Tri(Tr.T("Kill switch: when no tunnel works"), f.KillSwitch,
            outermost ? Tr.F($"As the Default page says (now: {aboveKill})") : Tr.F($"As the folders above or the Default page say (now: {aboveKill})"),
            Tr.T("Refuse the connections"), Tr.T("Let them go out directly"));
        var (leak, readLeak) = Editors.LeakEditor(c, Model.Status, f.Leak, above.leak, top: false);
        var problem = Editors.Problem();
        var form = Ui.Stack(14, problem, name, inFolder, off,
            Ui.Note(Tr.T("A folder only organises the list and gives its policies settings; the order of the list still decides which policy a connection follows.")),
            Ui.Heading(Tr.T("Tunnels for policies that choose none")), tunnels, kill, Ui.Heading(Tr.T("Leak protection")), leak);
        var dialog = Editors.Dialog(Root, existing is null ? Tr.T("New folder") : Tr.T("Folder settings"), form);
        if (existing is not null)
        {
            dialog.SecondaryButtonText = Tr.T("Remove folder");
            // What was in it stays, one level up.
            Editors.OnSecond(dialog, problem, () => Saved.Behind(Model, Tr.F($"Deleting the folder \u201c{existing}\u201d"), Model.Save(cfg => cfg.RenameFolder(existing, ""))));
        }
        Editors.OnSave(dialog, problem, async () =>
        {
            var to = name.Text.Trim();
            if (to.Length == 0) return Tr.T("Give the folder a name.");
            if (to != existing && Model.Config.FolderNames().Contains(to)) return Tr.F($"There is a folder \"{to}\" already.");
            var (l, leakProblem) = readLeak();
            if (leakProblem is not null) return leakProblem;
            f.Off = off.IsOn ? null : true;
            f.Tunnels = readTunnels();
            f.KillSwitch = readKill();
            f.Leak = l;
            f.Tidy();
            var parent = inFolder.SelectedIndex > 0 ? choices[inFolder.SelectedIndex - 1] : null;
            if (parent == to) return Tr.T("A folder cannot be inside itself.");
            if (changed?.Invoke() is { } elsewhere) return elsewhere;
            return Saved.Behind(Model, Tr.F($"Saving the folder \u201c{to}\u201d"), Model.Save(cfg =>
            {
                if (existing is not null && existing != to) cfg.RenameFolder(existing, to);
                f.Name = to;
                var at = cfg.Folders.FindIndex(x => x.Name == to);
                if (at >= 0)
                {
                    // Where it sits stays as saved until PutFolder moves it.
                    f.Parent = cfg.Folders[at].Parent;
                    f.At = cfg.Folders[at].At;
                    cfg.Folders[at] = f;
                }
                else
                {
                    f.Parent = null;
                    cfg.Folders.Add(f);
                }
                if (parent is not null && existing is not null && existing != to && parent == existing) parent = to;
                cfg.PutFolder(to, parent);
            }));
        });
        await Ui.InTurn(dialog);
        Rebuild();
    }

    private async Task Report(string? problem)
    {
        // Undone with a refused change before it: that one's message already said so.
        if (problem is not null && problem != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Model.NotSaved, problem);
        Rebuild();
    }
}
