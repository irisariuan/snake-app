using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Other computers with Snake that this one manages, and the devices that
/// may manage this one. All on the same network.
public sealed class ComputersPage : LivePage
{
    /// Shows a computer, or one of its pages, by the page's name.
    private readonly Action<AppModel, string?> open;
    private bool shown;

    public ComputersPage(AppModel model, Action<AppModel, string?> open) : base(model)
    {
        this.open = open;
        Loaded += async (_, _) =>
        {
            if (shown) return;
            shown = true;
            while (shown)
            {
                if (Model.Status is not null) await Model.RefreshComputers();
                await Task.Delay(2000);
            }
        };
        Unloaded += (_, _) => shown = false;
    }

    public override bool NeedsSettings => false;

    protected override string Key() => Json.Write(new
    {
        Model.Problem, Known = Model.Status is not null, Model.Status?.Stopped, Model.Computers, Model.ComputersProblem, Model.Control, Model.ControlProblem,
    });

    /// computers-add, computers-pair, computers-computer, or a page of a
    /// computer, such as computers-server (for pictures).
    protected override async void Open(string[] what)
    {
        await Model.RefreshComputers();
        if (Model.Computers is not [var first, ..]) return;
        switch (what[0])
        {
            case "computers-computer": open(Model.Remote(first), null); break;
            case "computers-add": await PairingDialog.Show(Model, Root, toManage: true); break;
            case "computers-pair": await ServerDialogs.Pair(Model, Root, toManage: true); break;
            case var page when page.StartsWith("computers-"): open(Model.Remote(first), page["computers-".Length..]); break;
        }
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title(Tr.T("Computers")));
        if (HelperProblem(page)) return;
        Others(page);
        ThisOne(page);
    }

    private void Others(StackPanel page)
    {
        var add = Ui.Button(Tr.T("Add a computer…"), Ui.Glyph.Add, () => _ = PairingDialog.Show(Model, Root, toManage: true), accent: true);
        add.IsEnabled = Model.Computers is not null;
        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Computers you manage")), add));
        page.Children.Add(Ui.Note(Tr.T("Manage Snake on another PC, a Mac or a Linux computer on the same network, as you manage a router.")));
        if (Model.Computers is not { } list)
        {
            page.Children.Add(Model.ComputersProblem is { } why ? Ui.Info(InfoBarSeverity.Warning, Tr.T("Computers are not available"), why) : Ui.Note(Tr.T("Asking the helper…")));
            return;
        }
        if (list.Count == 0) page.Children.Add(Ui.Card(Ui.Text(Tr.T("No computer yet."))));
        foreach (var c in list)
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Computer, 20), Ui.Label(c.Name, c.Addr)), Ui.Across(8,
                Ui.Button(Tr.T("Open"), null, () => open(Model.Remote(c), null)),
                Ui.Button(Tr.T("Edit…"), null, () => _ = Edit(c)),
                Editors.Remove(() => _ = Remove(c.Name, Tr.T("This computer can no longer manage it, until you pair again. This computer also stays on its list of devices: remove it there too."),
                    () => Model.RemoveComputer(c)))))));
    }

    private void ThisOne(StackPanel page)
    {
        page.Children.Add(Ui.Heading(Tr.T("This computer")));
        if (Model.Status?.Stopped == true)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("Routing is stopped"), Tr.T("No device can manage this computer until routing starts on the Overview page.")));
            return;
        }
        if (Model.Control is not { } v)
        {
            page.Children.Add(Model.ControlProblem is { } why ? Ui.Info(InfoBarSeverity.Warning, Tr.T("Not available"), why) : Ui.Note(Tr.T("Asking the helper…")));
            return;
        }
        if (v.FileError is { } damaged)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("The list of devices cannot be read, so nothing can be changed here"), Tr.Said(damaged)));
            return;
        }
        var toggle = new ToggleSwitch { IsOn = v.On, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, Tr.T("Let other devices manage this computer"));
        toggle.Toggled += (_, _) =>
        {
            if (toggle.IsOn != Model.Control?.On) _ = Change(Model.SetControl(toggle.IsOn));
        };
        var card = Ui.Card(Ui.Row(Ui.Label(Tr.T("Let other devices manage this computer"),
            Tr.T("Only devices you pair here, and only on the same network. They can do almost everything you can do here: see your activity and your tunnels' keys, and change every setting. They cannot stop the helper or choose who manages this computer.")), toggle));
        var rows = (StackPanel)card.Child;
        page.Children.Add(card);
        if (v.On && v.Status is { On: true, Error: { Length: > 0 } error })
            rows.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("Not running"), Format.Sentence(error)));
        foreach (var c in v.Controllers)
            rows.Children.Add(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Devices, 20), Ui.Label(c.Name)),
                Editors.Remove(() => _ = Remove(c.Name, Tr.T("It can no longer manage this computer, until you pair it again."), () => Model.RemoveController(c)))));
        if (!v.On) return;
        // The helper pairs only once it listens.
        var pair = Ui.Button(Tr.T("Pair a device…"), Ui.Glyph.Link, () => _ = ServerDialogs.Pair(Model, Root, toManage: true));
        pair.IsEnabled = v.Status.Running;
        rows.Children.Add(pair);
    }

    private async Task Remove(string name, string message, Func<Task<string?>> remove)
    {
        if (await Ui.Confirm(Root, Tr.F($"Remove \u201c{name}\u201d?"), message, Tr.T("Remove"))) await Change(remove());
    }

    private async Task Change(Task<string?> change)
    {
        if (await change is not { } problem) return;
        // The helper may have what was shown before: the page is then not redrawn by itself.
        Rebuild();
        await Ui.Tell(Root, Tr.T("Could not save"), problem);
    }

    /// A computer's name on this one, and its address.
    private async Task Edit(Computer c)
    {
        var name = new TextBox { Header = Tr.T("Name"), Text = c.Name };
        var address = new TextBox { Header = Tr.T("Address"), Text = c.Addr, PlaceholderText = "192.168.1.20:7446", IsSpellCheckEnabled = false };
        var dialog = Editors.Dialog(Root, Tr.T("Edit computer"), Ui.Stack(12, name, address,
            Ui.Note(Tr.T("The name is only for this computer. Change the address when the other one got another address on the network. Its name there, such as studio.local, keeps working."))));
        void Check() => dialog.IsPrimaryButtonEnabled = name.Text.Trim().Length > 0 && address.Text.Trim().Length > 0;
        name.TextChanged += (_, _) => Check();
        address.TextChanged += (_, _) => Check();
        if (await Ui.InTurn(dialog) == ContentDialogResult.Primary) await Change(Model.ChangeComputer(c, name.Text.Trim(), address.Text.Trim()));
    }
}

/// One computer: its state, and its pages, which are the ones of this
/// computer. Its model is the computer's.
public sealed class ComputerPage : LivePage
{
    private readonly Action<string> open;

    /// open shows one of its pages, by the page's name.
    public ComputerPage(AppModel model, Action<string> open) : base(model) => this.open = open;

    public override bool NeedsSettings => false;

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

    protected override string Key()
    {
        // Only what is drawn: the counters change at every look.
        var s = Model.Status;
        return Json.Write(new
        {
            Model.Problem, Model.Computer?.Name, Model.PolicySwitches, Known = s is not null,
            Paused = s?.Paused?.Text(DateTimeOffset.Now), s?.Trouble, s?.ModeText, s?.Version, s?.Router, s?.Stopped,
            Tunnels = s?.Tunnels.Select(t => new { t.Id, t.Label, t.ShortState, t.Running, t.Healthy, t.IsRestarting, Health = Model.HealthText(t) }),
        });
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title(Model.Computer?.Name ?? ""));
        if (HelperProblem(page)) return;
        if (Model.Status is not { } s)
        {
            page.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.F($"Connecting to {Model.Here}…"))));
            return;
        }
        page.Children.Add(s.Paused is { } pause
            ? Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Pause, 28), Ui.Stack(2, Ui.Big(pause.Text(DateTimeOffset.Now)),
                    Ui.Note(Tr.T("Everything there goes out directly, as if Snake were off: no policies, no kill switches.")))),
                Ui.Button(Tr.T("Resume"), Ui.Glyph.Play, () => _ = Tell(Tr.T("could not resume"), Model.SetPause(null)), accent: true)))
            : Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(s.Trouble || s.Router && s.Stopped == true ? Ui.Glyph.Warning : Ui.Glyph.Completed, 28), Ui.Stack(2, Ui.Big(s.Router && s.Stopped == true ? Tr.F($"Snake is off on {Model.Here}.") : s.Trouble ? Tr.T("A tunnel is not working") : Tr.T("Routing")), Ui.Note(s.Router ? Tr.F($"Snake {s.Version}") : Tr.F($"{s.ModeText}. Helper {s.Version}.")))),
                s.Router ? null : OverviewPage.PauseMenu(m => _ = Tell(Tr.T("could not pause"), Model.SetPause(m))))));
        foreach (var p in pages.Where(p => Model.FullAccess || (p.Page == "server" && !s.Router)))
        {
            var button = Ui.Button(Tr.T("Open"), null, () => open(p.Page));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, Tr.F($"Open the page {p.Title}"));
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(p.Glyph, 20), Ui.Label(p.Title, p.About)), button)));
        }

        // All an older Snake lets another computer do with its policies.
        if (!Model.FullAccess)
        {
            page.Children.Add(Ui.Note(s.Router ? Tr.T("This is a router. Everything else is set on its own page.") : Tr.T("Update Snake there to change its policies and tunnels and see its activity from this computer.")));
            page.Children.Add(Ui.Heading(Tr.T("Policies")));
            if (Model.PolicySwitches is not { } list) page.Children.Add(Ui.Note(Tr.T("Asking…")));
            else if (list.Count == 0) page.Children.Add(Ui.Card(Ui.Text(Tr.T("No policies."))));
            else
                foreach (var x in list) page.Children.Add(Ui.Card(Ui.Row(Ui.Label(x.Name, x.Detail), Switch(x))));
        }

        if (s.Tunnels.Count > 0) page.Children.Add(Ui.Heading(Tr.T("Tunnels")));
        foreach (var t in s.Tunnels)
        {
            var restart = Ui.Button(Tr.T("Restart"), Ui.Glyph.Refresh, () => _ = Tell(Tr.F($"could not restart \u201c{t.Label}\u201d"), Model.RestartTunnel(t.Id)));
            restart.IsEnabled = t.Running && !t.IsRestarting;
            var check = Ui.Button(Tr.T("Check now"), Ui.Glyph.Check, () => _ = Tell(Tr.F($"could not check \u201c{t.Label}\u201d"), Model.CheckTunnel(t.Id)));
            check.IsEnabled = t.Running && !Model.Checking.Contains(t.Id);
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(t.Healthy ? Ui.Glyph.Completed : t.Running ? Ui.Glyph.Warning : Ui.Glyph.Blocked, 20), Ui.Label(t.Label, t.ShortState, more: Model.HealthText(t), bad: t.Health?.Down == true)), s.Router ? null : Ui.Across(8, check, PathDialog.Button(t.Label, () => _ = PathDialog.Show(Model, Root, NetworkPath.OfTunnel(t.Id), t.Label), t.Running), restart))));
        }
    }

    private ToggleSwitch Switch(PolicySwitch p)
    {
        var toggle = new ToggleSwitch { IsOn = p.On, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, p.Name);
        toggle.Toggled += (_, _) =>
        {
            if (Model.PolicySwitches?.Find(x => x.Id == p.Id) is { } now && now.On != toggle.IsOn)
                _ = Tell(Tr.F($"could not switch \u201c{p.Name}\u201d {(toggle.IsOn ? Tr.T("on") : Tr.T("off"))}"), Model.SwitchPolicy(p, toggle.IsOn));
        };
        return toggle;
    }

    private async Task Tell(string what, Task<string?> doing)
    {
        if (await doing is not { } problem) return;
        Rebuild();
        await Ui.Tell(Root, $"{Model.Here} {what}", problem);
    }
}
