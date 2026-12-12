using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;

namespace Snake;

/// The policies: which programs and destinations go through which tunnel.
public sealed class PoliciesPage(AppModel model, Window window) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, Model.Config.Policies, t = Model.Config.Tunnels.Select(t => new { t.Id, t.Name }).ToList(), Model.Config.Mode });

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Title("Policies"), Ui.Button("New policy", Ui.Glyph.Add, () => _ = Edit(null), accent: true)));
        if (HelperProblem(page)) return;
        page.Children.Add(Ui.Note("A connection follows the first policy in this list that matches it. A connection no policy matches goes out directly."));
        var list = Model.Config.Policies;
        if (list.Count == 0)
        {
            page.Children.Add(Ui.Card(Ui.Text("No policies yet."), Ui.Note("A policy says, for example, \"Firefox and everything it starts go through the Tokyo tunnel\".")));
            return;
        }
        for (var i = 0; i < list.Count; i++)
        {
            var p = list[i];
            var id = p.Id;
            var on = new ToggleSwitch { IsOn = p.Enabled, OnContent = "", OffContent = "", MinWidth = 0 };
            on.Toggled += async (_, _) =>
            {
                var want = on.IsOn;
                if (Model.Config.Policies.FirstOrDefault(x => x.Id == id)?.Enabled == want) return;
                await Report(await Model.Save(c => c.Policies.First(x => x.Id == id).Enabled = want));
            };
            var up = Ui.Button("", null, () => _ = Move(id, -1));
            up.Content = Ui.Icon("\uE70E", 12);
            up.IsEnabled = i > 0;
            ToolTipService.SetToolTip(up, "Move up");
            var down = Ui.Button("", null, () => _ = Move(id, 1));
            down.Content = Ui.Icon("\uE70D", 12);
            down.IsEnabled = i < list.Count - 1;
            ToolTipService.SetToolTip(down, "Move down");
            var glyph = p.Kind switch { PolicyKind.Block => Ui.Glyph.Blocked, PolicyKind.Direct => Ui.Glyph.Globe, _ => Ui.Glyph.Vpn };
            page.Children.Add(Ui.Card(Ui.Row(
                Ui.Lead(Ui.Icon(glyph, 20), Ui.Label(p.Name.Length > 0 ? p.Name : $"Policy {p.Id}", Does(p) + " " + Covers(p))),
                Ui.Across(8, on, up, down, Ui.Button("Edit", Ui.Glyph.Edit, () => _ = Edit(id)), Ui.Button("Remove", Ui.Glyph.Delete, () => _ = Remove(id))))));
        }
    }

    private string Does(Policy p)
    {
        switch (p.Kind)
        {
            case PolicyKind.Block: return "Blocks.";
            case PolicyKind.Direct: return "Goes out directly.";
        }
        var names = p.Tunnels.Select(id => Model.Config.Tunnels.FirstOrDefault(t => t.Id == id)?.Name ?? id).ToList();
        var through = names.Count == 0 ? "No tunnel chosen." : "Through " + string.Join(", then ", names) + ".";
        return through + (p.KillSwitch == true ? " Kill switch on." : " Kill switch off.");
    }

    private static string Covers(Policy p)
    {
        var parts = new List<string>();
        void Count(int n, string one, string many) { if (n > 0) parts.Add(n == 1 ? $"1 {one}" : $"{n} {many}"); }
        Count(p.Apps.Count, "program", "programs");
        Count(p.Domains.Count, "name", "names");
        Count(p.Asns.Count, "network number", "network numbers");
        Count(p.Cidrs.Count, "address range", "address ranges");
        Count(p.Lists.Count, "rule list", "rule lists");
        return parts.Count == 0 ? "Covers everything." : "Covers " + string.Join(", ", parts) + ".";
    }

    private async Task Move(int id, int by)
    {
        await Report(await Model.Save(c =>
        {
            var i = c.Policies.FindIndex(x => x.Id == id);
            var j = i + by;
            if (i < 0 || j < 0 || j >= c.Policies.Count) return;
            (c.Policies[i], c.Policies[j]) = (c.Policies[j], c.Policies[i]);
        }));
    }

    private async Task Remove(int id)
    {
        var p = Model.Config.Policies.FirstOrDefault(x => x.Id == id);
        if (p is null) return;
        if (!await Ui.Confirm(XamlRoot, $"Remove \"{p.Name}\"?", "Its connections then follow the next policy that matches, or go out directly.", "Remove")) return;
        await Report(await Model.Save(c => c.Policies.RemoveAll(x => x.Id == id)));
    }

    private static TextBox Box(string header, string placeholder, IEnumerable<string> lines) => new()
    {
        Header = header, PlaceholderText = placeholder, Text = Lines.Join(lines), AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap,
        MinHeight = 64, MaxHeight = 140, IsSpellCheckEnabled = false,
    };

    /// The editor, for a new policy (id null) or an existing one. It stays
    /// open with the helper's words when the helper refuses the policy.
    private async Task Edit(int? id)
    {
        var p = id is null ? Model.Config.NewPolicy() : Model.Config.Copy().Policies.FirstOrDefault(x => x.Id == id);
        if (p is null) return;

        var name = new TextBox { Header = "Name", Text = p.Name, PlaceholderText = "Work, Streaming, Games…" };
        var kind = new RadioButtons { Header = "What happens to matching connections", MaxColumns = 3 };
        kind.Items.Add("Go through a tunnel");
        kind.Items.Add("Go out directly");
        kind.Items.Add("Are blocked");
        kind.SelectedIndex = (int)p.Kind;

        var tunnelBoxes = new List<(string id, CheckBox box)>();
        var tunnels = Ui.Stack(4, Ui.Text("Tunnels"));
        foreach (var t in Model.Config.Tunnels)
        {
            var box = new CheckBox { Content = t.Name, IsChecked = p.Tunnels.Contains(t.Id) };
            tunnelBoxes.Add((t.Id, box));
            tunnels.Children.Add(box);
        }
        if (Model.Config.Tunnels.Count == 0) tunnels.Children.Add(Ui.Note("No tunnels yet: import one on the Tunnels page first."));
        else tunnels.Children.Add(Ui.Note("With more than one, the first that works is used."));
        var kill = new ToggleSwitch
        {
            Header = "Kill switch", IsOn = p.KillSwitch == true,
            OnContent = "On: when no tunnel works, these connections are refused", OffContent = "Off: when no tunnel works, these connections go out directly",
        };

        var offered = Model.Status?.Home?.Policies.Select(r => r.Name).ToList() ?? [];
        if (!string.IsNullOrEmpty(p.RouterPolicy) && !offered.Contains(p.RouterPolicy)) offered.Add(p.RouterPolicy);
        var router = new ComboBox { Header = "At home, use the router's", HorizontalAlignment = HorizontalAlignment.Stretch };
        router.Items.Add("Nothing (the router's own rules decide)");
        foreach (var r in offered) router.Items.Add(r);
        router.SelectedIndex = string.IsNullOrEmpty(p.RouterPolicy) ? 0 : offered.IndexOf(p.RouterPolicy) + 1;
        var routerPart = Ui.Stack(4, router, Ui.Note("In connected mode at home, the router carries these connections through its policy with this name."));
        routerPart.Visibility = Model.Config.Mode == Mode.Connected ? Visibility.Visible : Visibility.Collapsed;
        var tunnelPart = Ui.Stack(12, tunnels, kill, routerPart);
        void ShowParts() => tunnelPart.Visibility = kind.SelectedIndex == 0 ? Visibility.Visible : Visibility.Collapsed;
        kind.SelectionChanged += (_, _) => ShowParts();
        ShowParts();

        var apps = Box("Programs (one per line)", "C:\\Program Files\\Mozilla Firefox\\firefox.exe\r\nname:curl", AppRules.SetChildren(p.Apps, false));
        var children = new CheckBox { Content = "Include programs these programs start", IsChecked = AppRules.AllHaveChildren(p.Apps) };
        var pick = Ui.Button("Add a program…", Ui.Glyph.OpenFile, () => { });
        pick.Click += async (_, _) =>
        {
            var picker = new FileOpenPicker(window.AppWindow.Id) { SuggestedStartLocation = PickerLocationId.ComputerFolder };
            picker.FileTypeFilter.Add(".exe");
            var picked = await picker.PickSingleFileAsync();
            if (picked is null) return;
            var have = Lines.Split(apps.Text);
            if (!have.Contains(picked.Path, StringComparer.OrdinalIgnoreCase)) have.Add(picked.Path);
            apps.Text = Lines.Join(have);
        };
        var except = Box("Except these programs", "", p.ExcludeApps);
        var domains = Box("Names (one per line)", "example.com\r\n*.example.org", p.Domains);
        var asns = new TextBox { Header = "Network numbers (ASN)", PlaceholderText = "AS13335, 15169", Text = string.Join(", ", p.Asns.Select(a => "AS" + a)) };
        var cidrs = Box("Address ranges", "203.0.113.0/24\r\n2001:db8::/32", p.Cidrs);
        var listBoxes = new List<(string name, CheckBox box)>();
        var lists = Ui.Stack(4);
        if (Model.Config.RuleLists.Count > 0) lists.Children.Add(Ui.Text("Rule lists"));
        foreach (var l in Model.Config.RuleLists)
        {
            var box = new CheckBox { Content = l.Name, IsChecked = p.Lists.Contains(l.Name) };
            listBoxes.Add((l.Name, box));
            lists.Children.Add(box);
        }

        var order = p.Tunnels.ToList();
        var problem = new InfoBar { Severity = InfoBarSeverity.Error, IsClosable = false, IsOpen = false, Title = "Not saved" };
        var form = Ui.Stack(14, problem, name, kind, tunnelPart,
            Ui.Heading("What it covers"),
            Ui.Note("Leave everything empty to cover all connections. With programs and destinations both filled in, a connection must match both."),
            apps, Ui.Across(12, pick, children),
            Ui.Note("A program is its full path, or name:curl for any program with that file name."),
            except, domains, asns, cidrs, lists);
        form.Width = 480;
        var scroll = new ScrollViewer { Content = form, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(0, 0, 16, 0) };
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, Title = id is null ? "New policy" : "Edit policy", Content = scroll, PrimaryButtonText = "Save", CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        // Saving happens while the dialog is open, so a refusal can be shown in it.
        dialog.PrimaryButtonClick += async (_, args) =>
        {
            var wait = args.GetDeferral();
            try
            {
                string? said;
                var numbers = Lines.Asns(asns.Text);
                if (name.Text.Trim().Length == 0) said = "Give the policy a name.";
                else if (numbers is null) said = "A network number is a number such as 13335 or AS13335.";
                else
                {
                    p.Name = name.Text.Trim();
                    p.Kind = (PolicyKind)Math.Max(0, kind.SelectedIndex);
                    var isTunnel = p.Kind == PolicyKind.Tunnel;
                    p.Tunnels = isTunnel ? tunnelBoxes.Where(t => t.box.IsChecked == true).Select(t => t.id).ToList() : [];
                    // Keep the order the policy already had for its tunnels.
                    p.Tunnels = p.Tunnels.OrderBy(t => { var at = order.IndexOf(t); return at < 0 ? int.MaxValue : at; }).ToList();
                    p.KillSwitch = isTunnel ? kill.IsOn : null;
                    p.RouterPolicy = isTunnel && router.SelectedIndex > 0 ? (string)router.SelectedItem : null;
                    p.Apps = AppRules.SetChildren(Lines.Split(apps.Text), children.IsChecked == true);
                    p.ExcludeApps = Lines.Split(except.Text);
                    p.Domains = Lines.Split(domains.Text);
                    p.Asns = numbers;
                    p.Cidrs = Lines.Split(cidrs.Text);
                    p.Lists = p.Lists.Where(l => listBoxes.All(b => b.name != l)).Concat(listBoxes.Where(b => b.box.IsChecked == true).Select(b => b.name)).ToList();
                    said = await Model.Save(c =>
                    {
                        var at = c.Policies.FindIndex(x => x.Id == p.Id);
                        if (at >= 0) c.Policies[at] = p;
                        else c.Policies.Add(p);
                    });
                }
                if (said is not null)
                {
                    problem.Message = said;
                    problem.IsOpen = true;
                    args.Cancel = true;
                }
            }
            finally
            {
                wait.Complete();
            }
        };
        await dialog.ShowAsync();
        Rebuild();
    }

    private async Task Report(string? problem)
    {
        if (problem is not null) await Ui.Tell(XamlRoot, "Not saved", problem);
        Rebuild();
    }
}
