using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// On the page of a device: the state of a computer this one manages, and
/// its pages, which are the ones of this computer. open shows one of them,
/// by its name.
public sealed class ComputerSections(AppModel there, Action<string> open, Action rebuild)
{
    private static XamlRoot Root => MainWindow.Main.Content.XamlRoot;

    private static readonly (string Page, string Title, string Glyph, string About)[] pages =
    [
        ("policies", Tr.T("Policies"), Ui.Glyph.Shield, Tr.T("Which programs and sites go through which tunnel")),
        ("lists", Tr.T("Rule lists"), Ui.Glyph.List, Tr.T("Lists of sites that policies share")),
        ("tunnels", Tr.T("Exits"), Ui.Glyph.Vpn, Tr.T("Add, change and remove its exits and tunnels")),
        ("profiles", Tr.T("Profiles"), "\uE77B", Tr.T("Sets of policies, by network")),
        ("router", Tr.T("Routers"), Ui.Glyph.Network, Tr.T("Working with my router")),
        ("server", Tr.T("Snake Server"), Ui.Glyph.Server, Tr.T("Devices that connect through it")),
        ("activity", Tr.T("Activity"), Ui.Glyph.History, Tr.T("The connections of its programs")),
        ("settings", Tr.T("Default"), "\uE713", Tr.T("Settings for every policy")),
        ("diagnostics", Tr.T("Diagnostics"), Ui.Glyph.Diagnostic, Tr.T("Look up a name in DNS, and read what Snake did lately.")),
    ];

    /// Only what is drawn: the counters change at every look.
    public object Key
    {
        get
        {
            var s = there.Status;
            return new
            {
                there.Problem, there.Computer?.Name, there.PolicySwitches, there.FullAccess, Known = s is not null,
                Paused = s?.Paused?.Text(DateTimeOffset.Now), s?.Trouble, s?.ModeText, s?.Version, s?.Router, s?.Stopped,
                Tunnels = s?.Tunnels.Select(t => new { t.Id, t.Label, t.ShortState, t.Running, t.Healthy, t.IsRestarting, Health = there.HealthText(t), Checking = there.Checking.Contains(t.Id) }),
            };
        }
    }

    public void Build(StackPanel page)
    {
        page.Children.Add(Ui.Heading(Tr.T("On that device")));
        if (there.Problem is { } why)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.F($"{there.Here} cannot be reached"), why));
            return;
        }
        if (there.Status is not { } s)
        {
            page.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.F($"Connecting to {there.Here}…"))));
            return;
        }
        page.Children.Add(s.Paused is { } pause
            ? Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Pause, 28), Ui.Stack(2, Ui.Big(pause.Text(DateTimeOffset.Now)),
                    Ui.Note(Tr.T("Everything there goes out directly, as if Snake were off: no policies, no kill switches.")))),
                Ui.Button(Tr.T("Resume"), Ui.Glyph.Play, () => _ = Tell(Tr.T("could not resume"), there.SetPause(null)), accent: true)))
            : Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(s.Trouble || s.Router && s.Stopped == true ? Ui.Glyph.Warning : Ui.Glyph.Completed, 28), Ui.Stack(2, Ui.Big(s.Router && s.Stopped == true ? Tr.F($"Snake is off on {there.Here}.") : s.Trouble ? Tr.T("A tunnel is not working") : Tr.T("Routing")), Ui.Note(s.Router ? Tr.F($"Snake {s.Version}") : Tr.F($"{s.ModeText}. Helper {s.Version}.")))),
                s.Router ? null : OverviewPage.PauseMenu(m => _ = Tell(Tr.T("could not pause"), there.SetPause(m))))));
        foreach (var p in pages.Where(p => there.FullAccess || (p.Page == "server" && !s.Router)))
        {
            var button = Ui.Button(Tr.T("Open"), null, () => open(p.Page));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, Tr.F($"Open the page {p.Title}"));
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(p.Glyph, 20), Ui.Label(p.Title, p.About)), button)));
        }

        // All an older Snake lets another computer do with its policies.
        if (!there.FullAccess)
        {
            page.Children.Add(Ui.Note(s.Router ? Tr.T("This is a router. Everything else is set on its own page.") : Tr.T("Update Snake there to change its policies and tunnels and see its activity from this computer.")));
            page.Children.Add(Ui.Heading(Tr.T("Policies")));
            if (there.PolicySwitches is not { } list) page.Children.Add(Ui.Note(Tr.T("Asking…")));
            else if (list.Count == 0) page.Children.Add(Ui.Card(Ui.Text(Tr.T("No policies."))));
            else
                foreach (var x in list) page.Children.Add(Ui.Card(Ui.Row(Ui.Label(x.Name, x.Detail), Switch(x))));
        }

        if (s.Tunnels.Count > 0) page.Children.Add(Ui.Heading(Tr.T("Tunnels")));
        foreach (var t in s.Tunnels)
        {
            var restart = Ui.Button(Tr.T("Restart"), Ui.Glyph.Refresh, () => _ = Tell(Tr.F($"could not restart \u201c{t.Label}\u201d"), there.RestartTunnel(t.Id)));
            restart.IsEnabled = t.Running && !t.IsRestarting;
            var check = Ui.Button(Tr.T("Check now"), Ui.Glyph.Check, () => _ = Tell(Tr.F($"could not check \u201c{t.Label}\u201d"), there.CheckTunnel(t.Id)));
            check.IsEnabled = t.Running && !there.Checking.Contains(t.Id);
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(t.Healthy ? Ui.Glyph.Completed : t.Running ? Ui.Glyph.Warning : Ui.Glyph.Blocked, 20), Ui.Label(t.Label, t.ShortState, more: there.HealthText(t), bad: t.Health?.Down == true)), s.Router ? null : Ui.Across(8, check, PathDialog.Button(t.Label, () => _ = PathDialog.Show(there, Root, NetworkPath.OfTunnel(t.Id), t.Label), t.Running), restart))));
        }
    }

    private ToggleSwitch Switch(PolicySwitch p)
    {
        var toggle = new ToggleSwitch { IsOn = p.On, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, p.Name);
        toggle.Toggled += (_, _) =>
        {
            if (there.PolicySwitches?.Find(x => x.Id == p.Id) is { } now && now.On != toggle.IsOn)
                _ = Tell(Tr.F($"could not switch \u201c{p.Name}\u201d {(toggle.IsOn ? Tr.T("on") : Tr.T("off"))}"), there.SwitchPolicy(p, toggle.IsOn));
        };
        return toggle;
    }

    private async Task Tell(string what, Task<string?> doing)
    {
        if (await doing is not { } problem) return;
        rebuild();
        await Ui.Tell(Root, $"{there.Here} {what}", problem);
    }
}
