using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Other computers with Snake that this one manages, and the devices that
/// may manage this one. All on the same network.
public sealed class ComputersPage : LivePage
{
    private readonly Window window;
    /// Shows a computer's page, or its Server page (true).
    private readonly Action<AppModel, bool> open;
    private bool shown;

    public ComputersPage(AppModel model, Window window, Action<AppModel, bool> open) : base(model)
    {
        (this.window, this.open) = (window, open);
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

    /// The window's: a message can come after the person went to another page.
    private XamlRoot Root => window.Content.XamlRoot;

    public static Button Back(Action back) => Ui.Button("Back", "\uE72B", back);

    protected override string Key() => Json.Write(new
    {
        Model.Problem, Known = Model.Status is not null, Model.Status?.Stopped, Model.Computers, Model.ComputersProblem, Model.Control, Model.ControlProblem,
    });

    /// computers-computer, computers-server, computers-add, computers-pair (for pictures).
    protected override async void Open(string[] what)
    {
        await Model.RefreshComputers();
        if (Model.Computers is not [var first, ..]) return;
        switch (what[0])
        {
            case "computers-computer": open(Model.Remote(first), false); break;
            case "computers-server": open(Model.Remote(first), true); break;
            case "computers-add": await PairingDialog.Show(Model, Root, toManage: true); break;
            case "computers-pair": await ServerDialogs.Pair(Model, Root, toManage: true); break;
        }
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title("Computers"));
        if (HelperProblem(page)) return;
        Others(page);
        ThisOne(page);
    }

    private void Others(StackPanel page)
    {
        var add = Ui.Button("Add a computer…", Ui.Glyph.Add, () => _ = PairingDialog.Show(Model, Root, toManage: true), accent: true);
        add.IsEnabled = Model.Computers is not null;
        page.Children.Add(Ui.Row(Ui.Heading("Computers you manage"), add));
        page.Children.Add(Ui.Note("Manage Snake on another PC, a Mac or a Linux computer on the same network, as you manage a router."));
        if (Model.Computers is not { } list)
        {
            page.Children.Add(Model.ComputersProblem is { } why ? Ui.Info(InfoBarSeverity.Warning, "Computers are not available", why) : Ui.Note("Asking the helper…"));
            return;
        }
        if (list.Count == 0) page.Children.Add(Ui.Card(Ui.Text("No computer yet.")));
        foreach (var c in list)
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Computer, 20), Ui.Label(c.Name, c.Addr)), Ui.Across(8,
                Ui.Button("Open", null, () => open(Model.Remote(c), false)),
                Ui.Button("Edit…", null, () => _ = Edit(c)),
                Editors.Remove(() => _ = Remove(c.Name, "This computer can no longer manage it, until you pair again. This computer also stays on its list of devices: remove it there too.",
                    () => Model.RemoveComputer(c)))))));
    }

    private void ThisOne(StackPanel page)
    {
        page.Children.Add(Ui.Heading("This computer"));
        if (Model.Status?.Stopped == true)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, "Routing is stopped", "No device can manage this computer until routing starts on the Overview page."));
            return;
        }
        if (Model.Control is not { } v)
        {
            page.Children.Add(Model.ControlProblem is { } why ? Ui.Info(InfoBarSeverity.Warning, "Not available", why) : Ui.Note("Asking the helper…"));
            return;
        }
        if (v.FileError is { } damaged)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Error, "The list of devices cannot be read, so nothing can be changed here", damaged));
            return;
        }
        var toggle = new ToggleSwitch { IsOn = v.On, OnContent = "On", OffContent = "Off" };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, "Let other devices manage this computer");
        toggle.Toggled += (_, _) =>
        {
            if (toggle.IsOn != Model.Control?.On) _ = Change(Model.SetControl(toggle.IsOn));
        };
        var card = Ui.Card(Ui.Row(Ui.Label("Let other devices manage this computer",
            "Only devices you pair here, and only on the same network. They can change the Server page, pause Snake, restart tunnels and switch policies on and off. They cannot see your tunnels' keys or your activity."), toggle));
        var rows = (StackPanel)card.Child;
        page.Children.Add(card);
        if (v.On && v.Status is { On: true, Error: { Length: > 0 } error })
            rows.Children.Add(Ui.Info(InfoBarSeverity.Error, "Not running", Format.Sentence(error)));
        foreach (var c in v.Controllers)
            rows.Children.Add(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Devices, 20), Ui.Label(c.Name)),
                Editors.Remove(() => _ = Remove(c.Name, "It can no longer manage this computer, until you pair it again.", () => Model.RemoveController(c)))));
        if (!v.On) return;
        // The helper pairs only once it listens.
        var pair = Ui.Button("Pair a device…", Ui.Glyph.Link, () => _ = ServerDialogs.Pair(Model, Root, toManage: true));
        pair.IsEnabled = v.Status.Running;
        rows.Children.Add(pair);
    }

    private async Task Remove(string name, string message, Func<Task<string?>> remove)
    {
        if (await Ui.Confirm(Root, $"Remove \u201c{name}\u201d?", message, "Remove")) await Change(remove());
    }

    private async Task Change(Task<string?> change)
    {
        if (await change is not { } problem) return;
        // The helper may have what was shown before: the page is then not redrawn by itself.
        Rebuild();
        await Ui.Tell(Root, "Could not save", problem);
    }

    /// A computer's name on this one, and its address.
    private async Task Edit(Computer c)
    {
        var name = new TextBox { Header = "Name", Text = c.Name };
        var address = new TextBox { Header = "Address", Text = c.Addr, PlaceholderText = "192.168.1.20:7446", IsSpellCheckEnabled = false };
        var dialog = Editors.Dialog(Root, "Edit computer", Ui.Stack(12, name, address,
            Ui.Note("The name is only for this computer. Change the address when the other one got another address on the network. Its name there, such as studio.local, keeps working.")));
        void Check() => dialog.IsPrimaryButtonEnabled = name.Text.Trim().Length > 0 && address.Text.Trim().Length > 0;
        name.TextChanged += (_, _) => Check();
        address.TextChanged += (_, _) => Check();
        if (await Ui.InTurn(dialog) == ContentDialogResult.Primary) await Change(Model.ChangeComputer(c, name.Text.Trim(), address.Text.Trim()));
    }
}

/// One computer: its state, its policies' switches and the way to its
/// Server page. Its model is the computer's.
public sealed class ComputerPage : LivePage
{
    private readonly Window window;
    private readonly Action<AppModel?, bool> open;
    private bool shown;

    public ComputerPage(AppModel model, Window window, Action<AppModel?, bool> open) : base(model)
    {
        (this.window, this.open) = (window, open);
        Loaded += async (_, _) =>
        {
            if (shown) return;
            shown = true;
            while (shown)
            {
                // Closed to the tray, nobody looks at the other computer.
                if (window.AppWindow.IsVisible) await Model.Refresh();
                await Task.Delay(2000);
            }
        };
        Unloaded += (_, _) => shown = false;
    }

    private XamlRoot Root => window.Content.XamlRoot;

    protected override string Key()
    {
        // Only what is drawn: the counters change at every look.
        var s = Model.Status;
        return Json.Write(new
        {
            Model.Problem, Model.Computer?.Name, Model.PolicySwitches, Known = s is not null,
            Paused = s?.Paused?.Text(DateTimeOffset.Now), s?.Trouble, s?.ModeText, s?.Version,
            Tunnels = s?.Tunnels.Select(t => new { t.Id, t.Label, t.ShortState, t.Running, t.Healthy, t.IsRestarting }),
        });
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(ComputersPage.Back(() => open(null, false)));
        page.Children.Add(Ui.Title(Model.Computer?.Name ?? ""));
        if (HelperProblem(page)) return;
        if (Model.Status is not { } s)
        {
            page.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text($"Connecting to {Model.Here}…")));
            return;
        }
        page.Children.Add(s.Paused is { } p
            ? Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Pause, 28), Ui.Stack(2, Ui.Big(p.Text(DateTimeOffset.Now)),
                    Ui.Note("Everything there goes out directly, as if Snake were off: no policies, no kill switches."))),
                Ui.Button("Resume", Ui.Glyph.Play, () => _ = Tell("could not resume", Model.SetPause(null)), accent: true)))
            : Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(s.Trouble ? Ui.Glyph.Warning : Ui.Glyph.Completed, 28), Ui.Stack(2, Ui.Big(s.Trouble ? "A tunnel is not working" : "Routing"), Ui.Note($"{s.ModeText}. Helper {s.Version}."))),
                OverviewPage.PauseMenu(m => _ = Tell("could not pause", Model.SetPause(m))))));
        page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Server, 20), Ui.Label("Server", "Devices that connect through it")),
            Ui.Button("Open", null, () => open(Model, true)))));

        page.Children.Add(Ui.Heading("Policies"));
        if (Model.PolicySwitches is not { } list) page.Children.Add(Ui.Note("Asking…"));
        else if (list.Count == 0) page.Children.Add(Ui.Card(Ui.Text("No policies.")));
        else
            foreach (var x in list) page.Children.Add(Ui.Card(Ui.Row(Ui.Label(x.Name, x.Detail), Switch(x))));

        if (s.Tunnels.Count > 0) page.Children.Add(Ui.Heading("Tunnels"));
        foreach (var t in s.Tunnels)
        {
            var restart = Ui.Button("Restart", Ui.Glyph.Refresh, () => _ = Tell($"could not restart \u201c{t.Label}\u201d", Model.RestartTunnel(t.Id)));
            restart.IsEnabled = t.Running && !t.IsRestarting;
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(t.Healthy ? Ui.Glyph.Completed : t.Running ? Ui.Glyph.Warning : Ui.Glyph.Blocked, 20), Ui.Label(t.Label, t.ShortState)), restart)));
        }
    }

    private ToggleSwitch Switch(PolicySwitch p)
    {
        var toggle = new ToggleSwitch { IsOn = p.On, OnContent = "On", OffContent = "Off" };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, p.Name);
        toggle.Toggled += (_, _) =>
        {
            if (Model.PolicySwitches?.Find(x => x.Id == p.Id) is { } now && now.On != toggle.IsOn)
                _ = Tell($"could not switch \u201c{p.Name}\u201d {(toggle.IsOn ? "on" : "off")}", Model.SwitchPolicy(p, toggle.IsOn));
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
