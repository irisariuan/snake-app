using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// One router or computer: what it does for this computer, and its own
/// pages when this computer manages it.
public sealed class DevicePage : LivePage
{
    /// What it was found by the last time: a part of it can go. The caller's
    /// list, so it is still known after another page.
    private readonly List<string> ids;
    private readonly Action<AppModel, string> open;
    private readonly RouterParts parts;
    /// Counts the times it came on screen: the loop of an earlier one ends.
    private int round;
    /// The model of the computer, while the page listens to it.
    private AppModel? there;

    public DevicePage(AppModel model, List<string> ids, Action<AppModel, string> open) : base(model)
    {
        (this.ids, this.open) = (ids, open);
        parts = new(model, Rebuild);
        Loaded += async (_, _) =>
        {
            var mine = ++round;
            Follow();
            while (mine == round)
            {
                // Closed to the tray, nobody looks at it.
                if (MainWindow.Main.AppWindow.IsVisible)
                {
                    await Model.RefreshComputers();
                    if (mine == round) Follow();
                    if (mine == round && there is not null) await there.Refresh();
                }
                await Task.Delay(2000);
            }
        };
        Unloaded += (_, _) =>
        {
            round++;
            if (there is not null) there.Changed -= Redraw;
            there = null;
        };
    }

    public override bool NeedsSettings => false;

    private DeviceCard? Card => DeviceCard.All(Model.Config, Model.Computers ?? []).Find(ids);

    /// Listens to the model of the computer that the device is now.
    private void Follow()
    {
        var now = Card?.Computer is { } c ? Model.Remote(c) : null;
        if (now == there) return;
        if (there is not null) there.Changed -= Redraw;
        there = now;
        if (there is not null) there.Changed += Redraw;
        Redraw();
    }

    private ComputerSections? Sections => there is { } t && Card?.Computer?.Id == t.Computer?.Id ? new(t, page => open(t, page), Rebuild) : null;

    protected override string Key()
    {
        var card = Card;
        return Json.Write(new
        {
            Model.Problem, card?.Ids, card?.Name, card?.Kind, card?.Labels, card?.Computer, Saved = card?.Router, List = Model.Computers is null, Model.ComputersProblem,
            Exits = card?.Router is { } r ? Model.Config.ExitsByRouter(r.Key).Select(e => new { e, n = Model.Config.PoliciesWithExit(e.Id).Count }) : null,
            Tunnels = card?.Tunnels.Select(t => new { t.Id, t.Label, State = State(t) }), All = Model.Config.Tunnels.Select(t => new { t.Id, t.Label }),
            Joining = card?.Computer is { } c && Model.Joining.Contains(c.Id), Router = parts.Key, There = Sections?.Key,
        });
    }

    private string State(Tunnel t) => Model.Status?.Tunnels.Find(s => s.Id == t.Id)?.ShortState ?? Tr.T("Off");

    protected override void Build(StackPanel page)
    {
        if (HelperProblem(page)) return;
        if (Card is not { } card)
        {
            if (Model.ComputersProblem is { } why && Model.Computers is null) page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("Computers are not available"), why));
            else page.Children.Add(Ui.Note(Model.Computers is null ? Tr.T("Asking the helper…") : Tr.T("This device was removed.")));
            return;
        }
        ids.Clear();
        ids.AddRange(card.Ids);
        page.Children.Add(Ui.Title(card.Name));
        page.Children.Add(Ui.Note(string.Join(" · ", new[] { card.Kind, card.Computer?.Addr, card.Labels }.Where(x => !string.IsNullOrEmpty(x)))));
        Uses(page, card);
        Sections?.Build(page);
        if (card.IsHere(Model.Status))
        {
            page.Children.Add(Ui.Heading(Tr.T("The router of this network")));
            parts.Here(page);
            parts.Offers(page);
        }
        Ends(page, card);
    }

    /// What it does for this computer: each use is there or can be added.
    private void Uses(StackPanel page, DeviceCard card)
    {
        var c = Model.Config;
        page.Children.Add(Ui.Heading(Tr.T("For this computer")));
        if (card.Router is { } r)
        {
            var exits = c.ExitsByRouter(r.Key).ToList();
            if (exits.Count == 0) page.Children.Add(Ui.Note(Tr.T("No exit goes through it yet. Choose this router in a policy, or add an exit for it.")));
            foreach (var e in exits)
                page.Children.Add(Ui.Card(Ui.Row(ExitEditor.Label(Model, e), Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => _ = EditExit(e.Id)))));
            var (followed, knows) = (Model.Status?.FollowOf(r.Key), Model.Status?.Knows("follow_router") != false);
            page.Children.Add(Use(Tr.T("Follow its policies"), !knows ? FollowDialog.Older : followed?.Text ?? Tr.T("They become a profile here and change when they change there"),
                followed is null ? Tr.T("Follow…") : Tr.T("Show…"), () => _ = FollowDialog.Show(Model, Root, r.Key), knows));
        }
        else if (card.Computer is { Router: true, RouterKey.Length: > 0 } router)
        {
            // Its key came from the router itself, which was paired by
            // icons: there is no fingerprint to compare.
            if (c.UseExits != true) page.Children.Add(Ui.Card(ExitEditor.Note(Model, parts.Report)));
            else page.Children.Add(Use(Tr.T("Use it in exits"), Tr.T("Policies can then go through its tunnels"), Tr.T("Use"), async () => await parts.Report(await Model.Save(x => x.UseRouterOf(router)))));
        }
        foreach (var t in card.Tunnels) page.Children.Add(Ui.Card(Ui.Lead(Ui.Icon(Ui.Glyph.Vpn, 20), Ui.Label(t.Label, State(t)))));
        // An older Snake does not say which tunnel ends at it.
        if (card is { Tunnels.Count: 0, IsRouter: false, Computer: { System.Length: > 0 } computer } && there is { FullAccess: true, Status: not null })
        {
            var busy = Model.Joining.Contains(computer.Id);
            page.Children.Add(Use(Tr.T("Use it as a tunnel"), busy ? Tr.T("Adding…") : Tr.T("Connections go out from there, through its Snake Server"), Tr.T("Use"), () => _ = UseAsTunnel(computer), !busy));
        }
        // Exits away from its network use only the tunnel chosen for it.
        if (card.Router is { } saved && c.Tunnels.All(t => t.Id != saved.Tunnel))
            page.Children.Add(Use(Tr.T("Choose a tunnel"), Tr.T("Without one, exits go through it only on its own network"), Tr.T("Choose…"), () => _ = parts.Edit(saved.Key, isNew: false)));
        if (card.Computer is null)
        {
            page.Children.Add(Use(Tr.T("Pair to manage"), Tr.T("Its policies and state are then here too"), Tr.T("Pair…"), () => _ = PairingDialog.Show(Model, Root, toManage: true)));
            page.Children.Add(Ui.Note(Tr.T("To manage a router, first turn on the experiment \u201cManage the router from the Snake Apps\u201d on its Snake page.")));
        }
    }

    private static Border Use(string title, string about, string action, Action click, bool can = true)
    {
        var button = Ui.Button(action, null, click);
        button.IsEnabled = can;
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(button, title);
        return Ui.Card(Ui.Row(Ui.Label(title, about), button));
    }

    private async Task EditExit(string id)
    {
        await ExitEditor.Edit(Model, Root, id);
        Rebuild();
    }

    private async Task UseAsTunnel(Computer c)
    {
        if (await Model.UseAsTunnel(c) is not { } why) return;
        // Undone with a refused change before it: that one's message already said so.
        if (why != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Tr.F($"There is no tunnel to \u201c{c.Name}\u201d yet"), Format.Sentence(why));
    }

    /// Its names, and the way to end what it is to this computer.
    private void Ends(StackPanel page, DeviceCard card)
    {
        var (edits, ends) = (Ui.Across(8), Ui.Across(8));
        if (card.Router is { } r)
        {
            edits.Children.Add(Ui.Button(Tr.T("Name, group and tunnel…"), Ui.Glyph.Edit, () => _ = parts.Edit(r.Key, isNew: false)));
            ends.Children.Add(Ui.Button(Tr.T("Forget this router…"), Ui.Glyph.Delete, () => _ = parts.Forget(r.Key)));
        }
        // Also while it cannot be reached: its address may have changed.
        if (card.Computer is { } c)
        {
            edits.Children.Add(Ui.Button(Tr.T("Name and address…"), Ui.Glyph.Edit, () => _ = Edit(c)));
            ends.Children.Add(Ui.Button(Tr.T("Stop managing it…"), Ui.Glyph.Delete, () => _ = Stop(c)));
        }
        page.Children.Add(edits);
        page.Children.Add(ends);
    }

    private async Task Stop(Computer c)
    {
        if (await Ui.Confirm(Root, Tr.F($"Stop managing \u201c{c.Name}\u201d?"), Tr.T("This computer can no longer manage it, until you pair again. This computer also stays on its list of devices: remove it there too."), Tr.T("Stop managing")))
            await Change(Model.RemoveComputer(c));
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
