using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Every other device in one list, as on the Mac: the routers and computers
/// this computer uses, each once with all that it is to this computer, and
/// the devices that come to this computer.
public sealed class DevicesPage : LivePage
{
    /// Shows a device's page, by its card's ids.
    private readonly Action<List<string>> open;
    /// Shows a page of a computer, by the page's name.
    private readonly Action<AppModel, string> openPage;
    private readonly RouterParts parts;
    /// Counts the times it came on screen: the loop of an earlier one ends.
    private int round;

    public DevicesPage(AppModel model, Action<List<string>> open, Action<AppModel, string> openPage) : base(model)
    {
        (this.open, this.openPage) = (open, openPage);
        parts = new(model, Rebuild);
        Loaded += async (_, _) =>
        {
            var mine = ++round;
            var asked = "";
            while (mine == round)
            {
                // Closed to the tray, nobody looks at it.
                if (Model.Status is not null && MainWindow.Main.AppWindow.IsVisible)
                {
                    await Model.RefreshComputers();
                    await Model.RefreshServer();
                    // A computer says who it is only when it is asked: once while the page is open.
                    var ids = string.Join("\n", Model.Computers?.Select(c => c.Id) ?? []);
                    if (ids != asked) _ = Ask(Model.Computers ?? [], mine);
                    asked = ids;
                }
                await Task.Delay(2000);
            }
        };
        Unloaded += (_, _) => round++;
    }

    private async Task Ask(List<Computer> list, int mine)
    {
        foreach (var c in list.Where(c => c.System is null))
        {
            if (mine != round) return;
            // One that does not answer stays "Computer".
            try { await Model.Helper.Remote(c.Id).StatusAsync(); }
            catch (Exception) { }
        }
    }

    public override bool NeedsSettings => false;

    private List<DeviceCard> Cards => DeviceCard.All(Model.Config, Model.Computers ?? []);

    protected override string Key() => Json.Write(new
    {
        Model.Problem, Known = Model.Status is not null, Model.Computers, Model.ComputersProblem, Model.Control, Model.ControlProblem, Model.Config.Routers, Model.Config.Exits,
        Tunnels = Model.Config.Tunnels.Select(t => new { t.Id, t.Label, Pin = t.SnakeyServerPin() }), Router = parts.Key,
        Comes = Visitors.Select(v => new { v.Name, Line = v.Line(Model.Server) }), Connects, Manages,
    });

    /// router (the first saved router's sheet), follow (follow-on,
    /// follow-waiting: DemoFollow.cs), copy, computers-add, computers-pair,
    /// computers-computer, computers-card, or a page of a computer, such as
    /// computers-policies (for pictures).
    protected override async void Open(string[] what)
    {
        var router = Model.Config.Routers.FirstOrDefault()?.Key;
        if (what[0] == "router" && router is not null) _ = parts.Edit(router, isNew: false);
        if (what[0].StartsWith("follow") && router is not null) _ = FollowDialog.Show(Model, Root, router);
        if (what[0] == "copy") _ = parts.Copy();
        if (what[0] == "computers-card" && router is not null) open([DeviceCard.OfRouter(router)]);
        if (!what[0].StartsWith("computers-") || what[0] == "computers-card") return;
        await Model.RefreshComputers();
        if (Model.Computers is not [var first, ..]) return;
        switch (what[0])
        {
            case "computers-computer": open([DeviceCard.OfComputer(first.Id)]); break;
            case "computers-add": await PairingDialog.Show(Model, Root, toManage: true); break;
            case "computers-pair": await ServerDialogs.Pair(Model, Root, toManage: true); break;
            default: openPage(Model.Remote(first), what[0]["computers-".Length..]); break;
        }
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title(Tr.T("Devices")));
        if (HelperProblem(page)) return;
        Others(page);
        ThisOne(page);
        Coming(page);
    }

    // Kept across builds, each of which makes new controls.
    private TextBox search = new();
    private readonly List<(UIElement Shown, DeviceCard Card)> cards = [];
    private TextBlock noResults = new();

    /// The search only hides cards: the page is not built again while typing.
    private void Filter()
    {
        foreach (var (card, d) in cards) card.Visibility = Ui.Shown(cards.Count < 2 || d.Matches(search.Text));
        noResults.Text = Tr.F($"Nothing matches \u201c{search.Text.Trim()}\u201d.");
        noResults.Visibility = Ui.Shown(cards.Count > 1 && cards.All(c => c.Shown.Visibility == Visibility.Collapsed));
    }

    private void Others(StackPanel page)
    {
        var typing = search.FocusState != FocusState.Unfocused;
        search = new TextBox { PlaceholderText = Tr.T("Search"), Width = 220, IsSpellCheckEnabled = false, Text = search.Text };
        search.TextChanged += (_, _) => Filter();
        if (typing)
        {
            var box = search;
            // Once: the page is kept, and comes on screen again later.
            void Once(object sender, RoutedEventArgs e)
            {
                box.Loaded -= Once;
                box.Focus(FocusState.Programmatic);
                box.SelectionStart = box.Text.Length;
            }
            box.Loaded += Once;
        }
        noResults = Ui.Note("");
        cards.Clear();
        var all = Cards;
        var add = Ui.Button(Tr.T("Pair a device…"), Ui.Glyph.Add, () => _ = PairingDialog.Show(Model, Root, toManage: true), accent: true);
        add.IsEnabled = Model.Computers is not null;
        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Routers and computers")), all.Count < 2 ? add : Ui.Across(8, search, add)));
        page.Children.Add(Ui.Note(Tr.T("Each device is here once. Open it to choose what it does for this computer: exits through it, a tunnel to it, managing it.")));
        if (all.Count == 0 && Model.Computers is not null) page.Children.Add(Ui.Card(Ui.Text(Tr.T("No router or computer yet."))));
        foreach (var d in all)
        {
            var button = Ui.Button(Tr.T("Open"), null, () => open(d.Ids));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, Tr.F($"Open \u201c{d.Name}\u201d"));
            var card = Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Glyph(d), 20), Ui.Label(d.Name, d.Line(Model.Status, Model.Config), more: d.Labels.Length > 0 ? d.Labels : null)), button));
            cards.Add((card, d));
            page.Children.Add(card);
        }
        page.Children.Add(noResults);
        Filter();
        if (Model.ComputersProblem is { } why) page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("Computers are not available"), why));
        else if (Model.Computers is null) page.Children.Add(Ui.Note(Tr.T("Asking the helper…")));
        // The router of this network has its card once it is saved.
        if (!parts.LookFor(page) && !Stopped && Model.Status?.Home?.State != HomeStatus.Home) parts.Here(page);
    }

    public static string Glyph(DeviceCard d) => d.IsRouter ? Ui.Glyph.Network : Ui.Glyph.Computer;

    private void ThisOne(StackPanel page)
    {
        page.Children.Add(Ui.Heading(Tr.T("This computer")));
        if (Stopped)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("Routing is stopped"), Tr.T("Until it starts on the Overview page, no router is looked for and no device can manage this computer.")));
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
        if (v.On && v.Status is { On: true, Error: { Length: > 0 } error })
            ((StackPanel)card.Child).Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("Not running"), Format.Sentence(error)));
        page.Children.Add(card);
    }

    private List<DeviceVisitor> Visitors => DeviceVisitor.All(Model.Server?.Config, Stopped ? null : Model.Control);
    /// Nothing can be asked or changed then; what was read before is old.
    private bool Stopped => Model.Status?.Stopped == true;
    /// The helper pairs only once it listens.
    private bool Connects => !Stopped && Model.Server is { Config.On: true, Status.On: true };
    private bool Manages => !Stopped && Model.Control is { On: true, Status.Running: true };

    /// The devices that come to this computer, each once.
    private void Coming(StackPanel page)
    {
        var all = Visitors;
        if (!Connects && !Manages && all.Count == 0) return;
        var pair = new MenuFlyout();
        pair.Items.Add(Item(Tr.T("To connect here…"), Connects, () => _ = ServerDialogs.Pair(Model, Root)));
        pair.Items.Add(Item(Tr.T("To manage this computer…"), Manages, () => _ = ServerDialogs.Pair(Model, Root, toManage: true)));
        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Devices that come to this computer")),
            new DropDownButton { Content = Tr.T("Pair a device"), Flyout = pair, IsEnabled = Connects || Manages }));
        if (all.Count == 0) page.Children.Add(Ui.Card(Ui.Text(Tr.T("No device yet."))));
        foreach (var d in all)
        {
            var menu = new MenuFlyout();
            if (d.Server is { } s)
                menu.Items.Add(Item(Tr.T("No longer let it connect…"), true, () => _ = Remove(d.Name, Tr.F($"It is disconnected and can no longer connect to {Model.Here}, until you pair it again."),
                    () => Model.ChangeServer(x => x.Devices.RemoveAll(y => y.Pin == s.Pin)))));
            foreach (var c in d.Clients)
                menu.Items.Add(Item(Tr.F($"Remove its {c.Vpn.Shown()} profile…"), true, () => _ = Remove(d.Name, Tr.T("Its profile stops working for good. To let it in again, add it again and give it the new profile."),
                    () => Model.RemoveVpnClient(c))));
            if (d.Controller is { } who)
                menu.Items.Add(Item(Tr.T("No longer let it manage this computer…"), true, () => _ = Remove(d.Name, Tr.T("It can no longer manage this computer, until you pair it again."),
                    () => Model.RemoveController(who))));
            var change = new DropDownButton { Content = Tr.T("Change"), Flyout = menu };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(change, Tr.F($"Change what \u201c{d.Name}\u201d may do"));
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Devices, 20), Ui.Label(d.Name, d.Line(Model.Server))), change)));
        }
    }

    private static MenuFlyoutItem Item(string text, bool can, Action click)
    {
        var item = new MenuFlyoutItem { Text = text, IsEnabled = can };
        item.Click += (_, _) => click();
        return item;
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
}
