using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// This computer as a server for other devices, as a router is: a snakey
/// server, gateway mode for devices without an app, and an OpenVPN and a
/// WireGuard server. What the devices do goes through this computer's
/// policies.
public sealed class ServerPage : LivePage
{
    private readonly Window window;
    private bool shown;

    public override bool NeedsSettings => false;

    public ServerPage(AppModel model, Window window) : base(model)
    {
        this.window = window;
        Loaded += async (_, _) =>
        {
            if (shown) return;
            shown = true;
            while (shown)
            {
                var look = Model.Computer is null || window.AppWindow.IsVisible;
                if (look && Model.Status is { Stopped: not true }) await Model.RefreshServer();
                await Task.Delay(2000);
            }
        };
        Unloaded += (_, _) => shown = false;
    }

    protected override string Key() => Json.Write(new { Model.Problem, Known = Model.Status is not null, Model.Status?.Stopped, Model.Server, Model.ServerProblem });

    /// server-settings, server-pair, server-icons, server-invite, server-client,
    /// server-wireguard (adds one at once, and shows its code).
    protected override async void Open(string[] what)
    {
        await Model.RefreshServer();
        await (what[0] switch
        {
            "server-settings" => ServerDialogs.Settings(Model, Root),
            "server-pair" or "server-icons" => ServerDialogs.Pair(Model, Root),
            "server-invite" => ServerDialogs.Invite(Model, Root),
            "server-client" => ServerDialogs.AddClient(Model, window, ServerVpn.OpenVpn),
            "server-wireguard" => ServerDialogs.AddClient(Model, window, ServerVpn.WireGuard, sample: true),
            _ => Task.CompletedTask,
        });
    }

    protected override void Build(StackPanel page)
    {
        var settings = Ui.Button(Tr.T("Server settings…"), Ui.Glyph.Edit, () => _ = ServerDialogs.Settings(Model, Root));
        page.Children.Add(Ui.Row(Ui.Title(Titled(Tr.T("Snake Server"))), settings));
        settings.IsEnabled = false;
        if (HelperProblem(page)) return;
        if (Model.Status?.Stopped == true)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("Routing is stopped"), Tr.F($"{Model.HereFirst} serves other devices only while Snake routes."),
                Model.Computer is null ? Ui.Button(Tr.T("Start routing"), null, () => _ = Start()) : null));
            return;
        }
        if (Model.Server is not { } view)
        {
            page.Children.Add(Model.ServerProblem is { } why
                ? Ui.Info(InfoBarSeverity.Warning, Tr.T("The Snake Server is not available"), why)
                : Ui.Note(Tr.T("Asking the helper…")));
            return;
        }
        if (view.FileError is { } damaged)
        {
            // The helper refuses every change then.
            page.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("The server's settings file cannot be read, so nothing can be changed here"), Tr.Said(damaged)));
            return;
        }
        settings.IsEnabled = true;
        var c = Model.ServerSetup;
        SnakeyPart(page, view, c);
        GatewayPart(page, view, c.Gateway);
        VpnPart(page, ServerVpn.OpenVpn, c, c.OpenVpn.On, c.OpenVpn.PortText, view.OpenVpn, x => x.OpenVpn.On, (x, on) => x.OpenVpn.On = on);
        if (view.WireGuard is { } wireGuard)
            VpnPart(page, ServerVpn.WireGuard, c, c.WireGuard.On, c.WireGuard.PortText, wireGuard, x => x.WireGuard.On, (x, on) => x.WireGuard.On = on);
        ServingPart(page, view, c);
    }

    // The snakey server and its devices.
    private void SnakeyPart(StackPanel page, ServerView view, ServerConfig c)
    {
        page.Children.Add(Ui.Heading(Tr.T("Snakey server")));
        var card = Part(Tr.F($"Let devices connect to {Model.Here}"),
            Tr.F($"Devices with Snake connect to {Model.Here} from anywhere, and their connections go through its policies."),
            c.On, view.Status, x => x.On, (x, on) => x.On = on);
        page.Children.Add(card.border);
        if (c.On)
        {
            card.rows.Children.Add(c.Host.Length == 0
                ? Ui.Row(Ui.Text(Tr.T("Address for devices")), Ui.Button(Tr.T("Set…"), null, () => _ = ServerDialogs.Settings(Model, Root)))
                : Value(Tr.T("Address for devices"), c.Host));
            foreach (var p in c.Protocols)
                card.rows.Children.Add(Ui.Row(Ui.WithProtocol(p.Kind, Ui.Text(p.Kind.Shown())), Ui.Text(p.PortText ?? (view.Status.Running ? view.Status.KraitText : ""))));
            if (c.Krait && view.Status.KraitRoom is { Length: > 0 } room)
                card.rows.Children.Add(Ui.Row(Ui.Text(Tr.T("Room at the meeting point")), Ui.Button(Tr.T("Copy"), null, () => Ui.CopyPrivately(room))));
            card.rows.Children.Add(Ui.Note(c.PortsNote(Model.Here) + " " +
                Tr.T("The Snake Server runs while Snake routes, also when its window is closed.")));
        }
        if (!c.On && c.Devices.Count == 0) return;

        // The helper pairs only while its server is on.
        var ready = c.On && view.Status.On;
        var pair = Ui.Button(Tr.T("Pair a device…"), Ui.Glyph.Link, () => _ = ServerDialogs.Pair(Model, Root), accent: true);
        var other = Ui.Button(Tr.T("Other ways…"), null, () => _ = ServerDialogs.Invite(Model, Root));
        pair.IsEnabled = other.IsEnabled = ready;
        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Devices")), Ui.Across(8, pair, other)));
        if (c.Devices.Count == 0) page.Children.Add(Ui.Card(Ui.Text(Tr.T("No device yet."))));
        foreach (var d in c.Devices)
        {
            var session = view.Session(d);
            page.Children.Add(Ui.Card(Ui.Row(
                Ui.Lead(Ui.Icon(session is null ? Ui.Glyph.Devices : Ui.Glyph.Completed, 20),
                    Ui.Label(d.Name, (session?.Text ?? Tr.T("Not connected")) + (d.Address.Length > 0 ? $". {d.Address}" : ""), session is null ? null : Snakey.Parse(session.Transport))),
                Editors.Remove(() => _ = Remove(d.Name, Tr.F($"It is disconnected and can no longer connect to {Model.Here}, until you pair it again."),
                    () => Model.ChangeServer(x => x.Devices.RemoveAll(y => y.Pin == d.Pin)))))));
        }
        page.Children.Add(Ui.Note(Tr.F($"To choose what one device does, add its name to a policy's apps, such as \u201cdevice:{c.Devices.FirstOrDefault()?.Name ?? Tr.T("Phone")}\u201d.")));
    }

    private void GatewayPart(StackPanel page, ServerView view, ServerGateway g)
    {
        page.Children.Add(Ui.Heading(Tr.T("Gateway")));
        var card = Part(Tr.T("Be the router for devices without an app"),
            Tr.F($"For a TV or a games console: it uses {Model.Here} as its router, and its connections go through the policies there."),
            g.On, view.Gateway, x => x.Gateway.On, (x, on) => x.Gateway.On = on);
        page.Children.Add(card.border);
        if (!g.On) return;
        if (view.Gateway is { On: true, Address: { Length: > 0 } address }) card.rows.Children.Add(Value(Tr.T("Router (gateway)"), address));
        if (view.Gateway is { On: true, Dns: { Length: > 0 } dns }) card.rows.Children.Add(Value(Tr.T("DNS server"), dns));
        card.rows.Children.Add(Ui.Note(Tr.T("Enter these two by hand in the device's network settings. Any device on this network may use them. ") + (g.Interface.Length == 0
            ? Tr.T("On another network this pauses by itself.")
            : Tr.F($"On another network this pauses only while \u201c{g.Interface}\u201d is the interface {Model.Here} is online with."))));
        foreach (var d in g.Devices)
            card.rows.Children.Add(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Television, 20), Ui.Label(d.Name, d.Address)),
                Editors.Remove(() => _ = Change(x => x.Gateway.Devices.RemoveAll(y => y.Address == d.Address)))));
        card.rows.Children.Add(Ui.Button(Tr.T("Name a device…"), Ui.Glyph.Add, () => _ = ServerDialogs.NameDevice(Model, Root)));
    }

    // The OpenVPN or the WireGuard server, and its clients.
    private void VpnPart(StackPanel page, ServerVpn vpn, ServerConfig c, bool on, string port, VpnServerStatus status, Func<ServerConfig, bool> read, Action<ServerConfig, bool> set)
    {
        page.Children.Add(Ui.Heading(Tr.F($"{vpn.Shown()} server")));
        var card = Part(Tr.F($"Let {vpn.Shown()} apps connect"), vpn == ServerVpn.OpenVpn ? Tr.T("For devices that have an OpenVPN app but not Snake.") : Tr.T("For devices that have a WireGuard app but not Snake."), on, status, read, set);
        page.Children.Add(card.border);
        if (on)
            card.rows.Children.Add(Ui.Note(Tr.F($"Each device gets a profile of its own for its {vpn.Shown()} app. From outside your home, forward {port} to {Model.Here} on your router.")));
        foreach (var client in c.ClientsOf(vpn))
        {
            var connected = status.Connected.Any(x => x.Name == client.Name);
            card.rows.Children.Add(Ui.Row(
                Ui.Lead(Ui.Icon(connected ? Ui.Glyph.Completed : Ui.Glyph.Vpn, 20), Ui.Label(client.Name, (connected ? Tr.T("Connected. ") : Tr.T("Not connected. ")) + client.Address)),
                Editors.Remove(() => _ = Remove(client.Name, Tr.T("Its profile stops working for good. To let it in again, add it again and give it the new profile."),
                    () => Model.RemoveVpnClient(client)))));
        }
        if (on) card.rows.Children.Add(Ui.Button(Tr.T("Add a device…"), Ui.Glyph.Add, () => _ = ServerDialogs.AddClient(Model, window, vpn)));
    }

    private void ServingPart(StackPanel page, ServerView view, ServerConfig c)
    {
        page.Children.Add(Ui.Heading(Tr.T("While serving")));
        page.Children.Add(Ui.Card(Ui.Row(Ui.Label(Tr.F($"Keep {Model.Here} awake"),
            Tr.T("Devices cannot reach a computer that sleeps. The display still turns off, and closing the lid can still put the computer to sleep.")),
            Switch(Tr.F($"Keep {Model.Here} awake"), !c.AllowSleep, x => !x.AllowSleep, (x, on) => x.AllowSleep = !on))));
        if (c.ServesAny && !c.AllowSleep && !string.IsNullOrEmpty(view.Serving.AwakeError))
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.F($"{Model.HereFirst} may fall asleep"), Format.Sentence(view.Serving.AwakeError)));
        if (!string.IsNullOrEmpty(view.Serving.FirewallError))
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("Firewall"), Format.Sentence(view.Serving.FirewallError)));
    }

    /// A part's card: its switch, and how it goes.
    private (Border border, StackPanel rows) Part(string title, string detail, bool on, PartStatus status, Func<ServerConfig, bool> read, Action<ServerConfig, bool> set)
    {
        var state = ServerView.State(on, status);
        var trouble = on && status.On && !string.IsNullOrEmpty(status.Error);
        var card = Ui.Card(Ui.Row(Ui.Label(title, on && !trouble ? state : detail), Switch(title, on, read, set)));
        var rows = (StackPanel)card.Child;
        if (trouble) rows.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("Not running"), state));
        return (card, rows);
    }

    private ToggleSwitch Switch(string name, bool on, Func<ServerConfig, bool> read, Action<ServerConfig, bool> set)
    {
        var toggle = new ToggleSwitch { IsOn = on, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, name);
        toggle.Toggled += (_, _) =>
        {
            var want = toggle.IsOn;
            if (read(Model.ServerSetup) != want) _ = Change(c => set(c, want));
        };
        return toggle;
    }

    private static Grid Value(string label, string value) =>
        Ui.Row(Ui.Text(label), new TextBlock { Text = value, IsTextSelectionEnabled = true });

    private async Task Start()
    {
        if (await Model.SetRouting(true) is { } problem) await Ui.Tell(Root, Tr.T("Routing could not start"), problem);
        await Model.RefreshServer();
    }

    private async Task Remove(string name, string message, Func<Task<string?>> remove)
    {
        if (await Ui.Confirm(Root, Tr.F($"Remove \u201c{name}\u201d?"), message, Tr.T("Remove"))) await Report(await remove());
    }

    private async Task Change(Action<ServerConfig> edit) => await Report(await Model.ChangeServer(edit));

    private async Task Report(string? problem)
    {
        if (problem is null) return;
        // The helper may have what was shown before: the page is then not redrawn by itself.
        Rebuild();
        await Ui.Tell(Root, Model.NotSaved, problem);
    }
}
