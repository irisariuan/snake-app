using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media.Imaging;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;

namespace Snake;

/// The dialogs of the Server page.
public static class ServerDialogs
{
    private static string Trimmed(TextBox box) => box.Text.Trim();

    private static TextBox Box(string header, string text, string hint, Action<string>? typed = null)
    {
        var box = new TextBox { Header = header, Text = text, PlaceholderText = hint, IsSpellCheckEnabled = false };
        if (typed is not null) box.TextChanged += (_, _) => typed(box.Text);
        return box;
    }

    private static CheckBox Tick(string text, bool on, Action<bool> set)
    {
        var box = new CheckBox { Content = text, IsChecked = on };
        box.Click += (_, _) => set(box.IsChecked == true);
        return box;
    }

    private static UIElement Busy(string text) =>
        Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(text));

    private static void Say(InfoBar bar, string title, string? why)
    {
        bar.Title = title;
        bar.Message = why ?? "";
        bar.IsOpen = why is not null;
    }

    /// Saves with the dialog's main button. The dialog stays open with
    /// the reason when the change is refused, and can be closed meanwhile:
    /// a refusal then becomes a message of its own.
    private static void SaveWith(ContentDialog dialog, InfoBar problem, XamlRoot root, AppModel model, Func<Task<string?>> save)
    {
        var closed = false;
        var saving = false;
        dialog.Closing += (_, _) => closed = true;
        dialog.PrimaryButtonClick += async (sender, args) =>
        {
            // No deferral: it would keep the other buttons from working too.
            args.Cancel = true;
            if (saving) return;
            saving = true;
            dialog.IsPrimaryButtonEnabled = false;
            var why = await save();
            saving = false;
            if (closed)
            {
                if (why is not null) await Ui.Tell(root, model.NotSaved, why);
                return;
            }
            if (why is null)
            {
                dialog.Hide();
                return;
            }
            Say(problem, Tr.T("Could not save"), why);
            dialog.IsPrimaryButtonEnabled = true;
        };
    }

    /// The server's address, protocols, ports and networks.
    public static async Task Settings(AppModel model, XamlRoot root)
    {
        var s = new ServerSettings(model.ServerSetup);
        var problem = Editors.Problem();
        var mambaPort = Box(Tr.T("Mamba port (UDP)"), s.MambaPort, "", v => s.MambaPort = v);
        var sharedPort = Box("", s.Port, "", v => s.Port = v);
        var cobraPort = Box(Tr.T("Cobra port (TCP)"), s.CobraPort, "", v => s.CobraPort = v);
        var kraitMeet = Box(Tr.T("Meeting point"), s.KraitMeet, "https://meet.example.org", v => s.KraitMeet = v);
        var kraitStun = Box(Tr.T("STUN servers"), s.KraitStun, Tr.T("Default"), v => s.KraitStun = v);
        var kraitNote = Ui.Note(Tr.F($"Krait needs no port open on your router. The meeting point is a small server on the internet that introduces devices to {model.Here}; it carries no traffic and cannot read any. Some mobile networks allow no direct path: a device there uses the other protocols."));
        var krait = Protocol(SnakeyProtocol.Krait, s.Krait, v => s.Krait = v);
        // A helper from before Krait would not take it.
        krait.Visibility = model.Server?.Status.Krait is null ? Visibility.Collapsed : Visibility.Visible;
        UIElement Protocol(SnakeyProtocol p, bool on, Action<bool> set)
        {
            var box = Tick("", on, set);
            box.Content = Ui.WithProtocol(p, Ui.Label(p.Shown(), p.Summary()));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(box, p.Shown());
            return box;
        }

        var over = new ComboBox { Header = Tr.T("Connects over"), HorizontalAlignment = HorizontalAlignment.Stretch };
        over.Items.Add("UDP");
        over.Items.Add("TCP");
        over.SelectedIndex = s.OpenVpnTcp ? 1 : 0;
        over.SelectionChanged += (_, _) => s.OpenVpnTcp = over.SelectedIndex == 1;

        var form = Ui.Stack(12,
            Box(Tr.T("Address for devices away from home"), s.Host, Tr.T("home.example.org or 203.0.113.7"), v => s.Host = v),
            Ui.Note(Tr.F($"The name or public address devices reach {model.Here} at, without a port. Leave it empty when they only connect on your own network, or from outside only over Krait: a device you pair then uses the address of {model.Here} there.")),
            Ui.Heading(Tr.T("Snakey protocols")),
            Protocol(SnakeyProtocol.Mamba, s.Mamba, v => s.Mamba = v), mambaPort,
            krait, kraitMeet, kraitStun, kraitNote,
            Protocol(SnakeyProtocol.Viper, s.Viper, v => s.Viper = v),
            Protocol(SnakeyProtocol.Boa, s.Boa, v => s.Boa = v), sharedPort,
            Protocol(SnakeyProtocol.Cobra, s.Cobra, v => s.Cobra = v), cobraPort,
            Ui.Heading(Tr.T("Snakey traffic")),
            Box(Tr.F($"Networks devices reach through {model.Here}"), s.Routes, Tr.T("Everything"), v => s.Routes = v),
            Ui.Note(Tr.T("Empty: everything. Or some networks, separated by commas, such as 192.168.1.0/24.")),
            Box(Tr.T("Tunnel network"), s.Address, ServerConfig.DefaultAddress, v => s.Address = v),
            Box(Tr.T("Packet size (MTU)"), s.Mtu, Tr.T("Default"), v => s.Mtu = v),
            Tick(Tr.T("Pace Viper with BBR"), s.Bbr, v => s.Bbr = v),
            Tick(Tr.T("Passthrough"), s.Passthrough, v => s.Passthrough = v),
            Ui.Note(Snakey.PassthroughNote),
            Ui.Heading(Tr.T("Gateway")),
            Box(Tr.T("Network interface"), s.GatewayInterface, Tr.T("Automatic"), v => s.GatewayInterface = v),
            Ui.Heading(Tr.T("OpenVPN server")),
            over,
            Box(Tr.T("Port"), s.OpenVpnPort, "", v => s.OpenVpnPort = v),
            Box(Tr.T("Devices' network"), s.OpenVpnNetwork, ServerOpenVpn.DefaultNetwork, v => s.OpenVpnNetwork = v));
        if (model.ServerSetup.OpenVpn.Clients.Count > 0)
            form.Children.Add(Ui.Note(Tr.T("The port and UDP or TCP are written into each device's profile. After a change here, the profiles handed out before stop working: remove those devices and add them again. The network can change only while there are no devices.")));
        if (model.Server?.WireGuard is not null)
        {
            form.Children.Add(Ui.Heading(Tr.T("WireGuard server")));
            form.Children.Add(Box(Tr.T("Port (UDP)"), s.WireGuardPort, "", v => s.WireGuardPort = v));
            form.Children.Add(Box(Tr.T("Devices' network"), s.WireGuardNetwork, ServerWireGuard.DefaultNetwork, v => s.WireGuardNetwork = v));
            if (model.ServerSetup.WireGuard.Clients.Count > 0)
                form.Children.Add(Ui.Note(Tr.T("The port is written into each device's profile. After a change here, the profiles handed out before stop working: remove those devices and add them again. The network can change only while there are no devices.")));
        }

        var dialog = Editors.Dialog(root, model.Computer is null ? Tr.T("Server settings") : Tr.F($"Server settings of {model.Here}"), form);
        // What is wrong stays in sight above the long form.
        var scroll = (UIElement)dialog.Content;
        dialog.Content = null;
        var parts = new Grid { RowSpacing = 12 };
        parts.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        parts.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        parts.Children.Add(problem);
        Grid.SetRow((FrameworkElement)scroll, 1);
        parts.Children.Add(scroll);
        dialog.Content = parts;

        void Check()
        {
            mambaPort.Visibility = s.Mamba ? Visibility.Visible : Visibility.Collapsed;
            kraitMeet.Visibility = kraitStun.Visibility = kraitNote.Visibility = s.Krait && krait.Visibility == Visibility.Visible ? Visibility.Visible : Visibility.Collapsed;
            cobraPort.Visibility = s.Cobra ? Visibility.Visible : Visibility.Collapsed;
            sharedPort.Visibility = s.Viper || s.Boa ? Visibility.Visible : Visibility.Collapsed;
            sharedPort.Header = s.Boa ? s.Viper ? Tr.T("Viper (UDP) and Boa (TCP) port") : Tr.T("Boa port (TCP)") : Tr.T("Viper port (UDP)");
            Say(problem, Tr.T("Check the settings"), s.Problem);
            dialog.IsPrimaryButtonEnabled = s.Problem is null;
        }

        foreach (var x in form.Children)
        {
            if (x is TextBox box) box.TextChanged += (_, _) => Check();
            if (x is CheckBox tick) tick.Click += (_, _) => Check();
        }
        over.SelectionChanged += (_, _) => Check();
        Check();
        SaveWith(dialog, problem, root, model, () => model.ChangeServer(s.Copy().Apply));
        await Ui.InTurn(dialog);
    }

    /// Shows five icons in colours and waits for the device they are entered on.
    /// toManage: the device may manage this computer afterwards, rather
    /// than connect through it.
    public static async Task Pair(AppModel model, XamlRoot root, bool toManage = false)
    {
        ServerPairing? pairing = null;
        string? complaint = null;
        // The person compares the icons of an older device instead.
        var comparing = false;
        // The person's answer to those, until the helper's state has it too.
        var matched = false;
        var closed = false;
        var otherWay = false;
        // Which wait is the current one (Try again starts another).
        var round = 0;
        string? drawn = null;

        var body = new StackPanel { Spacing = 12 };
        var dialog = Editors.Dialog(root, Tr.T("Pair a device"), body);

        // The icons to compare now, if any.
        List<PairJoin.Icon>? Compared() => pairing switch
        {
            { State: ServerPairing.IconsShown or ServerPairing.Other } p => p.Icons,
            { State: ServerPairing.Waiting, Older: { } older } when comparing => older.Icons,
            _ => null,
        };

        void Show()
        {
            // The helper is asked every second: only a change is drawn.
            var now = Json.Write(new { pairing, complaint, comparing, matched });
            if (now == drawn) return;
            drawn = now;
            body.Children.Clear();
            dialog.PrimaryButtonText = "";
            dialog.SecondaryButtonText = toManage ? "" : Tr.T("Other ways…");
            dialog.CloseButtonText = Tr.T("Cancel");
            if (complaint is not null)
            {
                body.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("Not paired"), complaint));
                dialog.PrimaryButtonText = Tr.T("Try again");
                return;
            }
            switch (pairing?.State)
            {
                case ServerPairing.Waiting when Compared() is null:
                    if (pairing.Enter.Count > 0)
                    {
                        body.Children.Add(Ui.Heading(Tr.T("Enter these icons on the device")));
                        body.Children.Add(PairingDialog.IconRow(pairing.Enter, finding: true));
                        body.Children.Add(Ui.Note(Tr.T("With their colors, in this order. Only a device with the right icons is added; wrong ones end the wait, and new icons are needed.")));
                    }
                    if (pairing.Older is { } older)
                    {
                        body.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("Older version"), Tr.F($"A device connected from {older.From} that cannot take these icons, most likely an older version. You can compare its own icons instead.")));
                        body.Children.Add(Ui.Button(Tr.T("Compare icons instead"), null, () =>
                        {
                            comparing = true;
                            Show();
                        }));
                    }
                    else if (comparing)
                    {
                        body.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("Not compared"), Tr.T("The older device left or said the icons differ. Nothing was shared with it. To compare with it again, start again.")));
                        body.Children.Add(Ui.Button(Tr.T("Start again"), null, Start));
                    }
                    else if (pairing.OlderAgain)
                        body.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("Older version"), Tr.T("A device with an older version connected, which asks for 7 icons. Update it, or stop there and connect again: then you can compare icons with it.")));
                    else if (pairing.OlderRefused)
                    {
                        body.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("Older version"), Tr.T("A device with an older version tried to connect. To compare icons with it, start again.")));
                        body.Children.Add(Ui.Button(Tr.T("Start again"), null, Start));
                    }
                    var says = Ui.Stack(10, Busy(Tr.T("Waiting for a device…")), Ui.Text(toManage ? Tr.T("On the other device, open Snake, go to Devices (Computers in an older one) and pair a device there.") : Tr.T("On the other device, open Snake, add a Snakey tunnel and choose to pair.")));
                    if (pairing.Nearby) says.Children.Add(Ui.Note(Tr.F($"On this network it finds {model.Here} by itself. A phone can scan the code too.")));
                    body.Children.Add(string.IsNullOrEmpty(pairing.Qr) ? says : Ui.Lead(QrCode(pairing.Qr, Tr.F($"QR code with the address of {model.Here}")), says));
                    if (pairing.Addresses.Count > 0)
                    {
                        body.Children.Add(Ui.Heading(Tr.T("Or enter this address there")));
                        foreach (var a in pairing.Addresses) body.Children.Add(new TextBlock { Text = a, IsTextSelectionEnabled = true });
                    }
                    break;
                case ServerPairing.Waiting or ServerPairing.IconsShown or ServerPairing.Other:
                    body.Children.Add(Ui.Heading(Tr.T("Do these match the device's icons?")));
                    body.Children.Add(PairingDialog.IconRow(Compared()!));
                    if (matched || pairing.State == ServerPairing.Other)
                    {
                        dialog.SecondaryButtonText = "";
                        body.Children.Add(Busy(Tr.T("They match here. Waiting for the device's side…")));
                    }
                    else
                    {
                        dialog.PrimaryButtonText = Tr.T("They match");
                        dialog.SecondaryButtonText = Tr.T("They differ");
                        dialog.DefaultButton = ContentDialogButton.Primary;
                    }
                    body.Children.Add(Ui.Note(Tr.T("Compare all seven, in this order, with the device's screen. If any differ, someone may be in between: press They differ and nothing is shared.")));
                    break;
                case ServerPairing.Done:
                    dialog.SecondaryButtonText = "";
                    dialog.CloseButtonText = Tr.T("Done");
                    body.Children.Add(Ui.Info(InfoBarSeverity.Success, Tr.T("Paired"), Tr.F($"\u201c{pairing.Device ?? Tr.T("The device")}\u201d can now {(toManage ? Tr.T("manage") : Tr.T("connect to"))} {model.Here}.")));
                    break;
                default:
                    body.Children.Add(Busy(Tr.T("Getting ready…")));
                    break;
            }
        }

        void Stop(string why)
        {
            complaint ??= Format.Sentence(why);
            Show();
        }

        // Starts waiting and follows it until it is over or the dialog
        // closes; then the helper stops waiting too, so the computer is
        // not left open to pairing.
        async Task Wait(int mine)
        {
            bool Going() => !closed && mine == round && complaint is null;
            ServerPairing first;
            try { first = await model.StartPairing(toManage); }
            catch (Exception e)
            {
                if (Going()) Stop(model.Said(e));
                return;
            }
            var over = false;
            // Looks in a row that did not reach another computer.
            var misses = 0;
            if (Going())
            {
                pairing = first;
                Show();
            }
            while (Going() && !over)
            {
                await Task.Delay(1000);
                if (!Going()) break;
                try
                {
                    var p = await (toManage ? model.Helper.ControlPairStatusAsync() : model.Helper.ServerPairStatusAsync());
                    misses = 0;
                    if (!Going()) break;
                    over = p.IsOver || p.Id != first.Id;
                    if (p.Id != first.Id) Stop(Tr.T("pairing was started somewhere else"));
                    else if (over && p.State != ServerPairing.Done) Stop(p.Error ?? Tr.T("pairing was stopped"));
                    else
                    {
                        pairing = p;
                        Show();
                        if (over) _ = toManage ? model.RefreshControl() : model.RefreshServer();
                    }
                }
                catch (Exception e)
                {
                    if (model.Computer is not null && ++misses <= 3) continue;
                    if (Going()) Stop(model.Said(e));
                }
            }
            if (over && mine == round) model.PairingOver();
            // Closed: that has ended it already.
            if (over || closed) return;
            try { await (toManage ? model.Helper.ControlPairCancelAsync(first.Id) : model.Helper.ServerPairCancelAsync(first.Id)); }
            catch (Exception) { }
        }

        void Start()
        {
            (pairing, complaint, comparing, matched) = (null, null, false, false);
            Show();
            _ = Wait(++round);
        }

        async Task Answer(string id, bool match, int mine)
        {
            try { await (toManage ? model.Helper.ControlPairAnswerAsync(id, match) : model.Helper.ServerPairAnswerAsync(id, match)); }
            catch (Exception)
            {
                if (!match || closed || mine != round || pairing?.State == ServerPairing.Done) return;
                // The older device left, and the icons can still be entered;
                // or the answer arrived all the same. The next look says so.
                matched = false;
                Show();
            }
        }

        dialog.PrimaryButtonClick += (sender, args) =>
        {
            // The dialog stays open: it shows the next step.
            args.Cancel = true;
            if (complaint is not null) Start();
            else if (pairing is { State: not ServerPairing.Other } p && Compared() is not null && !matched)
            {
                // At once; the helper's state follows.
                matched = true;
                Show();
                _ = Answer(p.Id, true, round);
            }
        };
        dialog.SecondaryButtonClick += (sender, args) =>
        {
            if (complaint is null && pairing is { State: not ServerPairing.Other } p && Compared() is not null)
            {
                args.Cancel = true;
                if (matched) return;
                _ = Answer(p.Id, false, round);
                Stop(Tr.T("The icons differed, so nothing was shared."));
                return;
            }
            otherWay = true;
        };
        dialog.Closed += (_, _) =>
        {
            closed = true;
            _ = model.StopPairing();
        };

        Start();
        await Ui.InTurn(dialog);
        if (otherWay) await Invite(model, root);
    }

    /// A QR code: dark on light with its quiet zone, also in dark mode.
    private static Image QrCode(string text, string label, double size = 200)
    {
        using var maker = new QRCoder.QRCodeGenerator();
        using var data = maker.CreateQrCode(text, QRCoder.QRCodeGenerator.ECCLevel.M);
        using var png = new MemoryStream(new QRCoder.PngByteQRCode(data).GetGraphic(5));
        var picture = new BitmapImage();
        picture.SetSource(png.AsRandomAccessStream());
        var image = new Image { Source = picture, Width = size, Height = size };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(image, label);
        return image;
    }

    /// Without icons: this computer's invite goes to the device, and the
    /// device's code comes back.
    public static async Task Invite(AppModel model, XamlRoot root)
    {
        var problem = Editors.Problem();
        var invite = new StackPanel { Spacing = 8 };
        string? shownInvite = null;
        void ShowInvite()
        {
            var view = model.Server;
            var line = view?.Status.Invite;
            var says = !string.IsNullOrEmpty(line) ? line
                : model.ServerSetup.Host.Length == 0 && !model.ServerSetup.Krait ? Tr.F($"An invite holds the address of {model.Here}. Enter it in Server settings first.")
                : Format.Sentence(view?.Status.InviteError ?? Tr.T("The server is not running yet."));
            if (says == shownInvite) return;
            shownInvite = says;
            invite.Children.Clear();
            if (string.IsNullOrEmpty(line))
            {
                invite.Children.Add(Ui.Note(says));
                return;
            }
            invite.Children.Add(new TextBlock
            {
                Text = line, TextWrapping = TextWrapping.Wrap, MaxLines = 3, TextTrimming = TextTrimming.CharacterEllipsis,
                FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas"),
            });
            invite.Children.Add(Ui.Button(Tr.T("Copy invite"), null, () => Ui.CopyPrivately(line)));
        }

        var code = Box(Tr.T("Device code"), "", Tr.T("snakey-device:…"));
        code.TextWrapping = TextWrapping.Wrap;
        code.MaxHeight = 120;
        var name = Box(Tr.T("Name"), "", Tr.T("Phone"));
        var dialog = Editors.Dialog(root, Tr.T("Add a device by code"), Ui.Stack(12, problem,
            Ui.Heading(Tr.T("1. Give the device this invite")), invite,
            Ui.Note(Tr.T("Send it privately: whoever has it can see that a server answers here, but only a device you add below can connect.")),
            Ui.Heading(Tr.T("2. Add the device")), code, name,
            Ui.Note(Tr.T("The device shows its code, or its pin (sha256:…), after it took the invite. With a pin alone it cannot use Mamba, Krait or Cobra."))));
        dialog.PrimaryButtonText = Tr.T("Add");
        dialog.CloseButtonText = Tr.T("Close");

        ServerDevice? Device()
        {
            if (Snakey.DeviceIn(code.Text) is not { } d) return null;
            d.Name = Trimmed(name).Length > 0 ? Trimmed(name) : d.Name.Trim();
            return d;
        }
        void Check()
        {
            var d = Device();
            var setup = model.ServerSetup;
            var why = d is null ? null
                : setup.Devices.Any(x => x.Pin == d.Pin) ? Tr.T("This device is on the list already.")
                : setup.NameTaken(d.Name) ? Tr.T("Another device has this name. Choose another one.")
                : null;
            Say(problem, Tr.T("Not added"), why);
            dialog.IsPrimaryButtonEnabled = why is null && d is { Name.Length: > 0 };
        }

        ShowInvite();
        Check();
        foreach (var box in new[] { code, name }) box.TextChanged += (_, _) => Check();
        SaveWith(dialog, problem, root, model, () =>
        {
            var d = Device()!;
            return model.ChangeServer(c =>
            {
                if (c.Devices.All(x => x.Pin != d.Pin)) c.Devices.Add(d);
            });
        });
        model.Changed += ShowInvite;
        try { await Ui.InTurn(dialog); }
        finally { model.Changed -= ShowInvite; }
    }

    /// Gives a device of gateway mode a name, by its address.
    public static async Task NameDevice(AppModel model, XamlRoot root)
    {
        var problem = Editors.Problem();
        var name = Box(Tr.T("Name"), "", Tr.T("Living Room TV"));
        var address = Box(Tr.T("Address"), "", "192.168.1.31");
        var dialog = Editors.Dialog(root, Tr.T("Name a device"), Ui.Stack(12, problem, name, address,
            Ui.Note(Tr.T("The address the device has on this network; its network settings show it. Rules and the Activity page then use the name."))));
        dialog.PrimaryButtonText = Tr.T("Add");
        void Check()
        {
            var taken = model.ServerSetup.NameTaken(name.Text);
            Say(problem, Tr.T("Not added"), taken ? Tr.T("Another device has this name. Choose another one.") : null);
            dialog.IsPrimaryButtonEnabled = !taken && Trimmed(name).Length > 0 && Trimmed(address).Length > 0;
        }
        Check();
        foreach (var box in new[] { name, address }) box.TextChanged += (_, _) => Check();
        SaveWith(dialog, problem, root, model, () =>
        {
            var (called, at) = (Trimmed(name), Trimmed(address));
            return model.ChangeServer(c =>
            {
                c.Gateway.Devices.RemoveAll(x => x.Address == at);
                c.Gateway.Devices.Add(new GatewayDevice { Name = called, Address = at });
            });
        });
        await Ui.InTurn(dialog);
    }

    /// Adds a client of the OpenVPN or the WireGuard server and hands out
    /// its profile, which exists only here: the helper does not keep the
    /// client's key. sample: for a picture, one is added at once.
    public static async Task AddClient(AppModel model, Window window, ServerVpn vpn, bool sample = false)
    {
        VpnProfile? made = null;
        var working = false;
        var saved = false;
        // The person goes without the profile.
        var leaving = false;
        Button? discard = null;
        var picking = false;

        var problem = Editors.Problem();
        var body = new StackPanel { Spacing = 12 };
        var name = Box(Tr.T("Name"), sample ? Tr.T("Tablet") : "", Tr.T("Tablet"));
        var host = Box(model.Computer is null ? Tr.T("This computer's address") : Tr.F($"Address of {model.Here}"), model.ServerSetup.Host, Tr.T("home.example.org or 203.0.113.7"));
        body.Children.Add(name);
        body.Children.Add(host);
        body.Children.Add(Ui.Note(Tr.F($"The name or address the device reaches {model.Here} at. It is written into the profile.")));
        var dialog = Editors.Dialog(window.Content.XamlRoot, vpn == ServerVpn.OpenVpn ? Tr.T("Add an OpenVPN device") : Tr.T("Add a WireGuard device"), Ui.Stack(12, problem, body));
        dialog.PrimaryButtonText = Tr.T("Add");

        void Check()
        {
            if (working || made is not null) return;
            var why = model.ServerSetup.NameTaken(name.Text) ? Tr.T("Another device has this name. Choose another one.") : ServerSettings.HostProblem(host.Text);
            Say(problem, Tr.T("Not added"), why);
            dialog.IsPrimaryButtonEnabled = why is null && Trimmed(name).Length > 0 && Trimmed(host).Length > 0;
        }

        // The profile would be lost: says so, and offers to go without it.
        // A button in the text does that: a double click on Close, or a
        // held Esc, does not.
        void Warn()
        {
            if (working)
            {
                Say(problem, Tr.T("Wait a moment"), Tr.T("The device is being added. Its profile is given out only once."));
                return;
            }
            Say(problem, Tr.T("The profile is not saved"), Tr.T("It cannot be shown again. Without it you would have to remove the device and add it again."));
            if (discard is not null) return;
            discard = Ui.Button(Tr.T("Close without saving"), null, () =>
            {
                leaving = true;
                dialog.Hide();
            });
            body.Children.Add(discard);
        }

        async Task Add()
        {
            working = model.ProfileUnsaved = true;
            Say(problem, "", null);
            dialog.IsPrimaryButtonEnabled = name.IsEnabled = host.IsEnabled = false;
            try
            {
                made = await model.Helper.AddVpnClientAsync(vpn, Trimmed(name), Trimmed(host));
            }
            catch (Exception e)
            {
                // The helper may have added it and answered too late.
                ServerView? now = null;
                try { now = await model.Helper.ServerAsync(); }
                catch (Exception) { }
                await model.RefreshServer();
                var there = now?.Config?.ClientsOf(vpn).Any(c => c.Name == Trimmed(name));
                model.ProfileUnsaved = false;
                if (there == true) Say(problem, Tr.T("The profile was lost"), Tr.T("The device was added, but its profile did not arrive. Remove the device and add it again."));
                else if (now is null) Say(problem, Tr.T("The profile did not arrive"), model.Said(e) + Tr.T("\n\nThe device may have been added all the same. If it is on the list, remove it and add it again."));
                else Say(problem, Tr.T("Not added"), model.Said(e));
                name.IsEnabled = host.IsEnabled = dialog.IsPrimaryButtonEnabled = true;
                return;
            }
            finally
            {
                working = false;
            }
            Say(problem, "", null);
            body.Children.Clear();
            body.Children.Add(Ui.Info(InfoBarSeverity.Success, Tr.T("Added"), Tr.F($"\u201c{made.Name}\u201d can connect with its profile.")));
            body.Children.Add(Ui.Text(Tr.F($"Open the file in the device's {vpn.Shown()} app. It holds the device's key, so move it privately and delete it afterwards. Snake does not keep a copy: save it now.")));
            if (vpn == ServerVpn.WireGuard) body.Children.Add(Code(made));
            dialog.PrimaryButtonText = Tr.T("Save profile…");
            dialog.IsPrimaryButtonEnabled = true;
            dialog.CloseButtonText = Tr.T("Close");
            _ = model.RefreshServer();
        }

        // The WireGuard phone apps scan a .conf as it is. The code holds
        // the device's key: shown only when asked for.
        StackPanel Code(VpnProfile p)
        {
            var code = new StackPanel { Spacing = 8 };
            void Reveal()
            {
                code.Children.RemoveAt(0);
                code.Children.Insert(0, QrCode(p.Profile, Tr.F($"QR code with the profile of \u201c{p.Name}\u201d"), 260));
            }
            code.Children.Add(Ui.Button(Tr.T("Show QR code"), null, Reveal));
            code.Children.Add(Ui.Note(Tr.T("Or scan this in a phone's WireGuard app. Whoever sees the code can connect as this device.")));
            if (sample) Reveal();
            return code;
        }

        async Task Save(VpnProfile p)
        {
            if (picking) return;
            picking = true;
            try
            {
                var picker = new FileSavePicker(window.AppWindow.Id) { SuggestedFileName = p.FileName, DefaultFileExtension = vpn.Extension() };
                picker.FileTypeChoices.Add(vpn.Shown() + Tr.T(" profile"), new List<string> { vpn.Extension() });
                if (await picker.PickSaveFileAsync() is not { } picked) return;
                p.WriteTo(picked.Path);
                saved = true;
                model.ProfileUnsaved = false;
                Say(problem, "", null);
                dialog.PrimaryButtonText = Tr.T("Save again…");
                dialog.CloseButtonText = Tr.T("Done");
                if (discard is not null) body.Children.Remove(discard);
            }
            catch (Exception e)
            {
                Say(problem, Tr.T("Could not save the profile"), e.Message);
            }
            finally
            {
                picking = false;
            }
        }

        dialog.PrimaryButtonClick += (sender, args) =>
        {
            args.Cancel = true;
            if (working) return;
            _ = made is null ? Add() : Save(made);
        };
        dialog.Closing += (_, args) =>
        {
            if (!working && (made is null || saved || leaving)) return;
            args.Cancel = true;
            Warn();
        };
        model.ProfileWanted += Warn;
        Check();
        foreach (var box in new[] { name, host }) box.TextChanged += (_, _) => Check();
        if (sample) dialog.Opened += (_, _) => _ = Add();
        try { await Ui.InTurn(dialog); }
        finally
        {
            model.ProfileWanted -= Warn;
            model.ProfileUnsaved = false;
        }
    }
}
