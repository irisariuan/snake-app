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
        own = KnowsOwn, updates = Model.Config.UpdatesWaiting(),
    });

    /// What interception rules need of the person: only there until that is done.
    private void Notices(StackPanel page)
    {
        if (Model.Config.WaitingForYes() is { Count: > 0 } waiting)
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, "", Tr.F($"Interception rules wait for your yes in the MITM tab of these policies: {string.Join(", ", waiting)}.")));
        if (Model.Config.UpdatesWaiting() is { Count: > 0 } updates)
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, "", Tr.F($"These MITM rule lists have a new version that waits for your yes on the Rule Lists page: {string.Join(", ", updates.Select(MitmLists.Shown))}.")));
    }

    /// A followed policy can be made the person's own.
    private bool KnowsOwn => Model.Status?.Knows("follow_own") == true;

    /// policy:<id>:<tab number>, folder:<name>, test.
    protected override void Open(string[] what)
    {
        switch (what[0])
        {
            case "followed" when Model.Config.Policies.Find(p => p.From is not null) is { } first: _ = Edit(first.Id, what.Length > 1 ? int.Parse(what[1]) : 0); break;
            case "followed-own" when Model.Config.Policies.Find(p => p.From is not null) is { } first: _ = MakeOwn(first.Id); break;
            case "policy": _ = Edit(int.Parse(what[1]), what.Length > 2 ? int.Parse(what[2]) : 0, tryRules: what.Length > 3 && what[3] == "try", openRule: what.Length > 3 && what[3] == "rule"); break;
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
        // Interception is only this computer's own.
        if (Model.Computer is null) Notices(page);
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
        var lead = Ui.Lead(Ui.Icon(glyph, 20), Ui.Label(p.Name.Length > 0 ? p.Name : Tr.F($"Policy {p.Id}"), (p.From is { } from ? Tr.F($"From \u201c{c.RouterName(from.Router)}\u201d") + ". " : "") + Covers(p) + (way is null ? "" : " " + way + ".")));
        var left = new Grid { ColumnSpacing = 8 };
        left.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        left.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        left.Children.Add(number);
        Grid.SetColumn(lead, 1);
        left.Children.Add(lead);
        var remove = Editors.Remove(() => _ = Remove(id));
        // The router's would come back.
        remove.IsEnabled = p.From is null;
        var path = PathDialog.Button(p.Name, () => _ = ShowPath(id));
        var edit = Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => _ = Edit(id));
        // The router's stays in its folder, until it is the person's own.
        if (p.From is not null && KnowsOwn)
            return Ui.Row(left, Ui.Across(8, on, path, Ui.Button(Tr.T("Make it your own…"), null, () => _ = MakeOwn(id)), edit));
        return Ui.Row(left, Ui.Across(8, on, path, up, down, edit, remove));
    }

    /// Asks each time whether the person's own replaces the router's.
    private async Task MakeOwn(int id)
    {
        if (Model.Config.Policies.Find(p => p.Id == id) is not { From: not null } p) return;
        var ask = new ContentDialog
        {
            XamlRoot = Root, Title = Tr.F($"Make \u201c{p.Name}\u201d your own?"),
            Content = Ui.Text(Tr.T("You can edit and move your own policy, and it no longer changes with the router. If it replaces the router's, you can bring that one back in the settings of the router's folder. If you keep both, the router's is switched off here. On the router's own network the router still decides, until you change that in the policy.")),
            PrimaryButtonText = Tr.T("Replace it"), SecondaryButtonText = Tr.T("Keep both"), CloseButtonText = Tr.T("Cancel"),
            DefaultButton = ContentDialogButton.Close,
        };
        var answer = await Ui.InTurn(ask);
        if (answer == ContentDialogResult.None) return;
        var why = await Model.MakeOwn(id, answer == ContentDialogResult.Secondary);
        await Report(why is null || why == AppModel.UndoneWithEarlier ? why : Tr.F($"\u201c{p.Name}\u201d still follows the router. ") + why);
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
        var followed = f?.From is not null;
        var label = Ui.Lead(Ui.Icon(followed ? Ui.Glyph.Network : "\uE8B7", 16), Ui.Label(name, (followed ? Tr.T("Follows this router") + ". " : "") + string.Join(", ", says) + "."));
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
        return Ui.Row(label, Ui.Across(8, up, down, Ui.Button(Tr.T("Folder settings"), null, () =>
        {
            // A router's folder has no settings of its own: what is followed.
            if (Model.Config.FollowedRouter(name) is { } router) _ = FollowDialog.Show(Model, Root, router.Key);
            else _ = EditFolder(name);
        })));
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
        if (p is null or { From: not null }) return;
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

    /// The editor with a connection's rule added that is not saved yet (from
    /// the Activity page; this page need not be on screen).
    public Task Use(RuleUse use) => Edit(use.PolicyId, use: use);

    /// The editor, for a new policy (id null) or an existing one. It stays
    /// open with the helper's words when the helper refuses the policy.
    private async Task Edit(int? id, int tab = 0, bool tryRules = false, bool openRule = false, RuleUse? use = null)
    {
        var c = Model.Config;
        var p = id is null ? c.NewPolicy(Model.Computer is null && Model.Status?.Knows("mitm_auto") == true) : c.Copy().Policies.FirstOrDefault(x => x.Id == id);
        if (p is null) return;
        if (p.From is not null)
        {
            await EditFollowed(p, tab);
            return;
        }
        var changed = id is null ? null : Model.Watch(x => new { p = x.Policies.Find(y => y.Id == id), on = x.Profiles.Where(y => y.Policies.Contains(id.Value)).Select(y => y.Id).Order() });
        var known = c.Policies.Select(x => x.Id).ToHashSet();

        // Rules
        var name = new TextBox { Header = Tr.T("Name"), Text = p.Name, PlaceholderText = Tr.T("Work, Streaming, Games…") };
        var (folder, readFolder) = Editors.Named(Tr.T("Folder"), c.OpenFolders(), p.Folder, Tr.T("New folder…"));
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
                    Ui.Note(Tr.T(@"app:C:\Program Files\App\app.exe is one program by its full path; app:name:curl a file name anywhere (wildcards and name:/regex/ work); app:pid:1234 one running process. !app: leaves a program out; app:children: also covers the programs it starts. app:children[depth=1]: covers only those it starts itself, depth=2 also what those start, and so on.")),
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
        rulesTab.Children.Add(Ui.Note(Tr.T("To connect to another server in place of a site’s own, write redirect:old.example.com;to:new.example.com. An address works on either side. The app keeps the old name. While Snake intercepts the old site (MITM tab), it asks the new server for the new name and gives the app its own certificate. Otherwise the new server is asked for the old name and needs a certificate for it.")));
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
        var (first, readFirst) = Editors.UseFirst(Model.Status, p);
        first.IsEnabled = knowsSelection;
        var firstNote = Ui.Note("");
        var tunnelsTitle = Ui.Heading("");
        void ShowFirst()
        {
            tunnelsTitle.Text = first.SelectedIndex != 0 ? Tr.T("Tunnels") : Tr.T("Tunnels, in priority order");
            firstNote.Text = Editors.UseFirstNote(Model.Status, readFirst());
        }
        first.SelectionChanged += (_, _) => ShowFirst();
        ShowFirst();
        var (tunnels, readTunnels) = Editors.TunnelOrder(c, p.Tunnels,
            inheritedNames.Count > 0 ? Tr.F($"None ticked: the tunnels of the folder, or of the Default page, are used ({string.Join(Tr.T(", then "), inheritedNames)}).") : Tr.T("Tick at least one tunnel."), first);
        var (kill, readKill) = Editors.Tri(Tr.T("Kill switch: when no tunnel works"), p.KillSwitch, Editors.AsAbove(Editors.LevelAbove, inherited.kill ? Tr.T("refuse") : Tr.T("go out directly")),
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
        var which = new ComboBox { Header = Tr.T("Router"), HorizontalAlignment = HorizontalAlignment.Stretch, Tag = Editors.Holds.Nothing };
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
        if (c.Routers.Count == 0) routersTab.Children.Add(Ui.Note(Tr.F($"No saved routers yet. Save your Snake router on the Routers page while {Model.Here} is on its network.")));

        // Leak protection
        var (leak, readLeak) = Editors.LeakEditor(c, Model.Status, p.Leak, inherited.leak, Editors.LevelAbove);

        // What it opens
        var rulesSeen = false;
        var mitm = new SitesTab(Model, p, () => !rulesSeen ? p.TakesNothing()
            : all.IsChecked != true && string.IsNullOrWhiteSpace(apps.Text() + SitesText()) && !listBoxes.Any(x => x.box.IsChecked == true), () =>
            {
                var q = p.Copy();
                if (!rulesSeen) return q;
                // The apps do not count here. A line with a mistake leaves the rules as they were.
                Rule.Apply(q, [.. RulesText.Read("", SitesText()), .. listBoxes.Where(x => x.box.IsChecked == true).Select(x => new Rule(RuleKind.List, x.Name))]);
                q.AllTraffic = all.IsChecked == true;
                return q;
            });

        var tabs = new SelectorBar();
        (string, UIElement)[] panes = [(Tr.T("Rules"), rulesTab), (Tr.T("Away"), awayTab), (Tr.T("Routers"), routersTab), (Tr.T("Leak protection"), leak), (Tr.T("MITM"), mitm.View)];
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
            rulesSeen |= at == 0;
            if (at == panes.Length - 1) mitm.Shown();
        }
        tabs.SelectionChanged += (_, _) => ShowTab();
        tabs.SelectedItem = tabs.Items[Math.Clamp(tab, 0, tabs.Items.Count - 1)];
        ShowTab();

        var problem = Editors.Problem();
        var dialog = Editors.Dialog(Root, id is null ? Tr.T("New policy") : Tr.T("Edit policy"), Ui.Stack(14, problem, tabs, body), 640);
        // For screenshots (SNAKE_OPEN=policy:<id>:0:try): a few typed lines, a problem and suggestions.
        if (openRule) mitm.OpenRule();
        if (tryRules)
            dialog.Opened += async (_, _) =>
            {
                sites.AddLine("asn:abc");
                apps.AddLine("app:pid:abc");
                await Task.Delay(800);
                apps.AddLine("app:fo");
                apps.SuggestAtEnd();
            };
        Editors.OnSave(dialog, problem, async () =>
        {
            if (name.Text.Trim().Length == 0) return Tr.T("Give the policy a name (Rules).");
            if (readFolder() is not { } inFolder)
            {
                tabs.SelectedItem = tabs.Items[0];
                return Tr.T("Give the folder a name.");
            }
            // Typed: nothing goes in the folder of a router's policies.
            if (Model.Config.Folders.Any(f => f.Name == inFolder && f.From is not null))
            {
                tabs.SelectedItem = tabs.Items[0];
                return Tr.F($"There is a folder \"{inFolder}\" already.");
            }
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
            if (await mitm.Problem() is { } mitmBad) return mitmBad;
            mitm.Apply(p);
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
            if (usesTunnels) p.UseFirst = readFirst();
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
                if (id is null) cfg.PutBefore(p.Id, use?.Before);
                if (cfg.Profiles.Count > 0) cfg.SetProfilesOf(p.Id, inProfiles);
                if (newFolder is not null && cfg.Folders.All(f => f.Name != newFolder)) cfg.Folders.Add(new Folder { Name = newFolder });
            }));
        });
        // After OnSave, which has looked by then at what the dialog holds: the rule counts as a change. Once, as "Edit again" opens the same dialog.
        var added = use is null;
        dialog.Opened += (_, _) =>
        {
            if (added) return;
            added = true;
            if (id is null) name.Text = use!.Name;
            (use!.Rule.Rule.Kind == RuleKind.Program ? apps : sites).AddLine(use.Rule.Text);
        };
        await Ui.InTurn(dialog);
        if (IsLoaded) Rebuild();
    }

    /// A policy of a followed router. Its switches are saved here; the rest is changed on the router, when its owner allowed that.
    /// Where it goes is chosen there (FollowDialog has its tunnels).
    private async Task EditFollowed(Policy p, int tab)
    {
        var c = Model.Config;
        var id = p.Id;
        var from = p.From!;
        var may = Model.Status?.MayEdit(p) == true;
        var opened = p.Copy();
        var were = c.Profiles.Where(x => x.Policies.Contains(id)).Select(x => x.Id).ToHashSet();
        // What is the person's own does not count.
        var changed = Model.Watch(x =>
        {
            if (x.Policies.Find(y => y.Id == id)?.Copy() is not { } q) return null;
            (q.Enabled, q.Folder, q.Mitm, q.Content, q.MitmLists, q.MitmAuto, q.MitmHeld) = (true, null, [], [], [], false, null);
            return q;
        });

        var note = Ui.Note(may ? Tr.T("What you change here is saved on the router, for every device that uses this policy. Its switches are only yours.")
            : Tr.T("Only the router can change this policy. Its switches are yours."));
        var asFollowed = Ui.Note("");
        asFollowed.Visibility = Visibility.Collapsed;

        // Followed by an older helper, it is in an ordinary folder.
        var folders = c.OpenFolders();
        var folder = new ComboBox { Header = Tr.T("Folder"), HorizontalAlignment = HorizontalAlignment.Stretch };
        folder.Items.Add(Tr.T("None"));
        foreach (var f in folders) folder.Items.Add(f);
        folder.SelectedIndex = string.IsNullOrEmpty(p.Folder) ? 0 : folders.IndexOf(p.Folder) + 1;
        var folderFixed = c.Folders.Any(f => f.Name == p.Folder && f.From is not null);
        if (folderFixed) folder.Visibility = Visibility.Collapsed;
        var profileBoxes = c.Profiles.Select(pr => (pr.Id, box: new CheckBox { Content = pr.Name, IsChecked = pr.Policies.Contains(id) })).ToList();
        var ownSwitch = new CheckBox { Content = Tr.T("When no profile runs"), IsChecked = p.Enabled };

        var name = new TextBox { Header = Tr.T("Name"), Text = p.Name };
        var savedSites = RulesText.Sites(p);
        var sites = may ? new RuleEditor(Model.Helper, RulesText.ModeSites, Tr.T("Sites"), savedSites, "example.com", filesHere: false) : null;
        // The router's lists; one that is gone still shows, to be switched off.
        var listBoxes = c.RuleLists.Where(l => l.From?.Router == from.Router).Select(l => l.Name).Concat(p.Lists).Distinct()
            .Select(n => (Name: n, box: new CheckBox { Content = c.FindList(n) is null ? n + Tr.T(" (no longer saved)") : n, IsChecked = p.Lists.Contains(n) })).ToList();
        var blocked = new RadioButtons { Header = Tr.T("Blocked connections are"), MaxColumns = 2, IsEnabled = Model.Status?.Knows("drop_mode") ?? true };
        blocked.Items.Add(Tr.T("Refused at once"));
        blocked.Items.Add(Tr.T("Left unanswered"));
        blocked.SelectedIndex = p.Pretends ? 1 : 0;

        var rules = Ui.Stack(12, name);
        if (p.AllTraffic == true)
        {
            rules.Children.Add(new CheckBox { Content = Tr.T("Route all traffic"), IsChecked = true, IsEnabled = false });
            if (p.AllTrafficRules == true) rules.Children.Add(Ui.Note(Tr.T("Its rules only block sites or leave them out.")));
        }
        rules.Children.Add(Ui.Heading(Tr.T("Sites")));
        rules.Children.Add(sites?.View ?? Editors.RulesToRead(savedSites));
        if (listBoxes.Count > 0)
        {
            rules.Children.Add(Ui.Heading(Tr.T("Rule lists")));
            foreach (var (_, box) in listBoxes) rules.Children.Add(box);
        }
        rules.Children.Add(blocked);
        // The box to read is not in what is off: it can still be scrolled.
        if (!may) foreach (var x in rules.Children.OfType<Control>().Where(x => x is not TextBox { IsReadOnly: true })) x.IsEnabled = false;

        var own = Ui.Stack(12, Ui.Heading(Tr.F($"From the router \u201c{c.RouterName(from.Router)}\u201d")), asFollowed, note, folder);
        var makes = Ui.Button(Tr.T("Make it your own…"), null, () => { });
        var unsaved = Ui.Note(Tr.T("Save or cancel your changes first."));
        unsaved.Visibility = Visibility.Collapsed;
        if (KnowsOwn)
        {
            own.Children.Add(makes);
            own.Children.Add(unsaved);
        }
        if (profileBoxes.Count > 0)
        {
            own.Children.Add(Ui.Heading(Tr.T("On in")));
            foreach (var (_, box) in profileBoxes) own.Children.Add(box);
            own.Children.Add(ownSwitch);
        }
        var rulesTab = Ui.Stack(12, own, rules);

        // The options other policies have beside their tunnels.
        // Off until it is known whether it is forced on (ReadNotes).
        var kill = new CheckBox { Content = Tr.T("Kill switch"), IsChecked = p.KillSwitch == true, IsEnabled = false };
        var (first, readFirst) = Editors.UseFirst(Model.Status, p);
        first.IsEnabled = Model.Status?.Knows("selection") ?? true;
        var firstNote = Ui.Note("");
        void ShowFirst()
        {
            firstNote.Text = first.IsEnabled ? Editors.UseFirstNote(Model.Status, readFirst(), listed: false) : Tr.T("The Snake that runs the policies is older and would not keep this. Update it first.");
            firstNote.Visibility = firstNote.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
        }
        first.SelectionChanged += (_, _) => ShowFirst();
        ShowFirst();
        var countries = Countries.All(p.Country);
        var country = new ComboBox { Header = Tr.T("Must come out in"), HorizontalAlignment = HorizontalAlignment.Stretch, IsEnabled = Model.Status?.Knows("country") ?? true };
        country.Items.Add(Tr.T("Any country"));
        foreach (var (_, called) in countries) country.Items.Add(called);
        country.SelectedIndex = countries.FindIndex(x => x.Code == p.Country) + 1;
        var (leak, readLeak) = Editors.FollowedLeak(c, Model.Status, p.Leak);
        var options = Ui.Stack(12, Ui.Heading(Tr.T("Tunnels")), kill, Ui.Note(Tr.T("When none of the tunnels works, block these connections instead of letting them out directly.")), first, firstNote, country,
            Ui.Note(Tr.T("Which tunnels it uses is chosen on the router. The kill switch is always on here while one of them is not on this device.")),
            Ui.Heading(Tr.T("Leak protection")), leak);
        UIElement optionsTab = may ? options : Editors.Off(options);

        var tabs = new SelectorBar();
        tabs.Items.Add(new SelectorBarItem { Text = Tr.T("Rules") });
        tabs.Items.Add(new SelectorBarItem { Text = Tr.T("Leak protection") });
        tabs.Items.Add(new SelectorBarItem { Text = Tr.T("MITM") });
        var rulesSeen = false;
        var mitm = new SitesTab(Model, p, p.TakesNothing, () =>
        {
            var q = opened.Copy();
            // Unchanged, the router's rules stay as they are written there.
            if (rulesSeen && sites?.Text() is { } text && text != savedSites.Replace("\r\n", "\n")) Rule.Apply(q, RulesText.Read("", text));
            if (rulesSeen) q.Lists = [.. listBoxes.Where(x => x.box.IsChecked == true).Select(x => x.Name)];
            return q;
        });
        void ShowTab()
        {
            var at = tabs.Items.IndexOf(tabs.SelectedItem);
            rulesTab.Visibility = at < 1 ? Visibility.Visible : Visibility.Collapsed;
            rulesSeen |= at < 1;
            mitm.View.Visibility = at == 2 ? Visibility.Visible : Visibility.Collapsed;
            if (at == 2) mitm.Shown();
            optionsTab.Visibility = at == 1 ? Visibility.Visible : Visibility.Collapsed;
        }
        tabs.SelectionChanged += (_, _) => ShowTab();
        tabs.SelectedItem = tabs.Items[Math.Clamp(tab, 0, 2)];
        ShowTab();

        async Task ReadNotes()
        {
            if (await Model.ReadFollowing() is not { } following) return;
            var notes = following.NotesOf(id);
            asFollowed.Text = string.Join("\n", (notes?.Notes ?? []).Select(Tr.Said));
            asFollowed.Visibility = notes?.Notes.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            // On whatever the router says: not to be changed from here.
            if (may) kill.IsEnabled = notes?.KillForced != true;
        }
        _ = ReadNotes();

        // The router's part as it is typed; null: problem says what is wrong.
        // Made from the policy as it was opened, so that a newer one is never
        // taken for a change of the person.
        async Task<(Policy? policy, string? problem)> Typed()
        {
            var q = opened.Copy();
            if (name.Text.Trim().Length == 0) return (null, Tr.T("Give the policy a name (Rules)."));
            if (name.Text != p.Name) q.Name = name.Text.Trim();
            var lists = listBoxes.Where(x => x.box.IsChecked == true).Select(x => x.Name).ToList();
            // Unchanged, the router's rules stay as they are written there.
            var text = sites!.Text();
            // In the router's order.
            lists = [.. opened.Lists.Where(lists.Contains), .. lists.Except(opened.Lists)];
            if (text == savedSites.Replace("\r\n", "\n")) q.Lists = lists;
            else
            {
                if (await sites.Problem() is { } wrong) return (null, wrong);
                if (Rule.Apply(q, [.. RulesText.Read("", text), .. lists.Select(l => new Rule(RuleKind.List, l))]) is { } bad) return (null, bad);
            }
            var (l, leakProblem) = readLeak();
            if (leakProblem is not null) return (null, leakProblem + Tr.T(" (Leak protection)"));
            q.Leak = l;
            q.Pretends = blocked.SelectedIndex == 1;
            q.UseFirst = readFirst();
            q.Country = country.SelectedIndex > 0 ? countries[country.SelectedIndex - 1].Code : null;
            if (kill.IsEnabled && kill.IsChecked != (p.KillSwitch == true)) q.KillSwitch = kill.IsChecked == true;
            return (q, null);
        }

        var problem = Editors.Problem();
        var dialog = Editors.Dialog(Root, Tr.T("Edit policy"), Ui.Stack(14, problem, tabs, rulesTab, optionsTab, mitm.View), 640);
        Editors.OnSave(dialog, problem, async () =>
        {
            if (Model.Config.Policies.Find(x => x.Id == id) is not { From: not null } has) return Tr.T("This was changed or removed while it was open here. Save again to replace that change, or cancel to keep it.");
            has = has.Copy();
            Policy? typed = null;
            if (may)
            {
                (typed, var wrong) = await Typed();
                if (typed is null) return wrong;
                if (typed.SameOnRouter(opened)) typed = null;
            }
            if (await mitm.Problem() is { } mitmBad) return mitmBad;
            // Only a change of the router's part can replace a newer one.
            if (typed is not null && changed() is { } elsewhere) return elsewhere;
            var to = folderFixed ? opened.Folder ?? "" : folder.SelectedIndex > 0 ? folders[folder.SelectedIndex - 1] : "";
            var inProfiles = profileBoxes.Where(b => b.box.IsChecked == true).Select(b => b.Id).ToHashSet();
            var kept = opened.Copy();
            if (to != (opened.Folder ?? "")) kept.Folder = to.Length > 0 ? to : null;
            if (profileBoxes.Count > 0) kept.Enabled = ownSwitch.IsChecked == true;
            mitm.Apply(kept);
            Task<string?>? mine = null, theirs = null;
            if (kept.Folder != opened.Folder || kept.Enabled != opened.Enabled || !kept.SameSites(opened) || !inProfiles.SetEquals(were))
                mine = Model.Save(cfg => cfg.SaveOwn(kept, opened, inProfiles, were));
            if (typed is not null) theirs = Model.EditFollowed(has, typed);
            if (mine is null && theirs is null) return (string?)null;
            // The second is undone with the first, which then has the reason.
            async Task<string?> Both()
            {
                var refused = mine is null ? null : await mine;
                var also = theirs is null ? null : await theirs;
                return refused ?? also;
            }
            return Saved.Behind(Model, Tr.F($"Saving \u201c{(typed ?? has).Name}\u201d"), Both());
        });
        makes.Click += async (_, _) =>
        {
            var inProfiles = profileBoxes.Where(b => b.box.IsChecked == true).Select(b => b.Id);
            var to = folderFixed ? opened.Folder ?? "" : folder.SelectedIndex > 0 ? folders[folder.SelectedIndex - 1] : "";
            var edited = !were.SetEquals(inProfiles) || (profileBoxes.Count > 0 && ownSwitch.IsChecked != opened.Enabled) || to != (opened.Folder ?? "") || mitm.Edited
                || (may && (await Typed()).policy?.SameOnRouter(opened) != true);
            unsaved.Visibility = edited ? Visibility.Visible : Visibility.Collapsed;
            if (edited) return;
            // The question comes after the editor: only one dialog shows at a time.
            Editors.Close(dialog);
            await MakeOwn(id);
        };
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
        var level = outermost ? Tr.T("As the Default page") : Tr.F($"As “{f.Parent}”");
        var aboveKill = above.kill ? Tr.T("refuse") : Tr.T("go out directly");
        var (tunnels, readTunnels) = Editors.TunnelOrder(c, f.Tunnels ?? [],
            aboveNames.Length == 0 ? Tr.T("None ticked: each policy chooses its own tunnels.")
            : outermost ? Tr.F($"None ticked: the tunnels of the Default page are used ({aboveNames}).") : Tr.F($"None ticked: the tunnels of the folders above, or of the Default page, are used ({aboveNames})."));
        var (kill, readKill) = Editors.Tri(Tr.T("Kill switch: when no tunnel works"), f.KillSwitch,
            Editors.AsAbove(level, aboveKill),
            Tr.T("Refuse the connections"), Tr.T("Let them go out directly"));
        var (leak, readLeak) = Editors.LeakEditor(c, Model.Status, f.Leak, above.leak, level);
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
