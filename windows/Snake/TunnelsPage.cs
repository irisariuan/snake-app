using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;

namespace Snake;

/// The ways out: the exits that policies share, and the device's own
/// tunnels that they go through (import a profile, name it, sign in, remove).
public sealed class TunnelsPage(AppModel model, Window window) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, Model.Config.Tunnels, Model.Config.Exits, Model.Config.UseExits, knows = Model.Status?.Knows("exits"), at = Model.Config.Exits.Select(e => Model.Config.PoliciesWithExit(e.Id).Count).ToList(), routers = Model.Config.Routers.Select(r => new { r.Key, r.Shown }).ToList(), s = Model.Status?.Tunnels.Select(t => new { t.Id, t.ShortState, t.Healthy, t.Running, t.IsRestarting, t.SaysProtocol, t.Protocol, health = Model.HealthText(t), down = t.Health?.Down }).ToList(), o = Model.Status?.OpenVPN, k = Model.Status?.Snakey, Model.Status?.Stopped, r = Model.Restarting.ToList(), c = Model.Checking.ToList(), u = Model.Config.Tunnels.Select(t => Model.Config.UsersOf(t.Id)).ToList() });

    /// exit:<id>, exit-new, exit-remove:<id>, tunnel:<id>, invite, pair, pair-icons, added.
    protected override void Open(string[] what)
    {
        if (what[0] == "exit") _ = ExitEditor.Edit(Model, Root, what[1]);
        if (what[0] == "exit-new") _ = ExitEditor.Edit(Model, Root, null);
        if (what[0] == "exit-remove") _ = RemoveExit(what[1]);
        // tunnel:<id>:protocols opens the protocol list instead of the profile.
        if (what[0] == "tunnel") _ = Edit(what[1], showProfile: what.Length < 3, openProtocols: what.Length > 2 && what[2] == "protocols");
        if (what[0] == "invite") _ = Invite();
        if (what[0] == "paste") _ = Paste();
        if (what[0] == "pair") _ = Pair();
        if (what[0] == "pair-icons") _ = Pair("192.168.50.1:7445");
        if (what[0] == "remove") _ = Remove(what[1]);
        if (what[0] == "added") _ = Added(new SnakeyImport { Pin = "sha256:q8mO1hYw3c9xT0bVf2nKp7rL4sD6uE1gH5jA9zXyW0I", MambaKey = "q8mO1hYw3c9xT0bVf2nKp7rL4sD6uE1gH5jA9zXyW0I=" }, "Laptop");
    }

    protected override void Build(StackPanel page)
    {
        var uses = Model.Config.UseExits == true;
        var add = Editing(Ui.Button(Tr.T("New exit"), Ui.Glyph.Add, () => _ = ExitEditor.Edit(Model, Root, null), accent: true));
        if (!uses) add.IsEnabled = false;
        page.Children.Add(Ui.Row(Ui.Title(Titled(Tr.T("Exits"))), add));
        if (HelperProblem(page)) return;
        if (!uses) page.Children.Add(Ui.Card(ExitEditor.Note(Model, Report)));
        else
        {
            page.Children.Add(Ui.Note(Model.Config.Exits.Count == 0
                ? Tr.T("An exit is a way out that policies share: tunnels or a router, with a kill switch and protection against leaks. Add a tunnel first, then choose it in a policy or add an exit for it.")
                : Tr.T("An exit is a way out that policies share: tunnels or a router, with a kill switch and protection against leaks.")));
            foreach (var e in Model.Config.Exits)
            {
                var id = e.Id;
                page.Children.Add(Ui.Card(Ui.Row(ExitEditor.Label(Model, e),
                    Ui.Across(8, PathDialog.Button(e.Name, () => _ = ShowExitPath(id)), Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => _ = ExitEditor.Edit(Model, Root, id)), Ui.Button(Tr.T("Remove"), Ui.Glyph.Delete, () => _ = RemoveExit(id))))));
            }
        }
        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Tunnels")), Ui.Across(8,
            Editing(Ui.Button(Tr.T("Pair with a Snakey server…"), Ui.Glyph.Link, () => _ = Pair())),
            Editing(Ui.Button(Tr.T("Paste a configuration…"), null, () => _ = Paste())),
            Editing(Ui.Button(Tr.T("Import profile…"), Ui.Glyph.OpenFile, () => _ = Import())))));
        page.Children.Add(Ui.Note(Tr.F($"A tunnel is a VPN connection {Model.Here} makes itself. Import a WireGuard (.conf) or OpenVPN (.ovpn) profile, or pair with a Snakey server by entering the icons it shows (its invite works too, under Other ways). An exit then goes through it.")));
        if (Model.Config.Tunnels.Any(t => t.Type == TunnelType.Snakey) && Model.Status is { Stopped: not true, Snakey: false })
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("Snakey tunnels do not work with this helper"), Tr.T("They stay off. WireGuard tunnels work.")));
        if (Model.Config.Tunnels.Any(t => t.IsOpenVPN) && Model.Status?.OpenVPN == false)
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("This helper was built without OpenVPN"), Tr.T("OpenVPN tunnels stay off. WireGuard tunnels work.")));
        if (Model.Config.Tunnels.Count == 0)
        {
            page.Children.Add(Ui.Card(Ui.Text(Tr.T("No tunnels yet.")), Ui.Note(Tr.T("Your VPN provider or your own server gives you the profile file."))));
            return;
        }
        foreach (var t in Model.Config.Tunnels)
        {
            var live = Model.Status?.Tunnels.FirstOrDefault(s => s.Id == t.Id);
            var pinned = t.Type == TunnelType.Snakey && t.PinnedSnakeyProtocol() is { } sp ? Tr.F($"{sp.Shown()} only. ") : "";
            var restarting = Model.Restarting.Contains(t.Id) || live?.IsRestarting == true;
            var state = Model.Status?.Stopped == true ? Tr.T("Routing is stopped") : !t.Enabled ? Tr.T("Off") : t.MissesSignIn ? Tr.T("Needs a user name and password") : restarting ? Tr.T("Restarting") : live?.ShortState ?? Tr.T("Starting");
            // The icon of the protocol the line names: the one in use ("Connected over Mamba"), else the pinned one.
            var shownProtocol = live is { SaysProtocol: true, Protocol: { } over } && state == live.ShortState ? Snakey.Parse(over) : pinned != "" ? t.PinnedSnakeyProtocol() : null;
            var ok = t.Enabled && live is { Healthy: true };
            var on = new ToggleSwitch { IsOn = t.Enabled, OnContent = "", OffContent = "", MinWidth = 0 };
            var id = t.Id;
            on.Toggled += async (_, _) =>
            {
                var want = on.IsOn;
                if (Model.Config.Tunnels.FirstOrDefault(x => x.Id == id)?.Enabled == want) return;
                await Report(await Model.Save(c =>
                {
                    if (c.Tunnels.Find(x => x.Id == id) is { } x) x.Enabled = want;
                }));
            };
            var used = Model.Config.UsersOf(t.Id);
            page.Children.Add(Ui.Card(Ui.Row(
                Ui.Lead(Ui.Icon(ok ? Ui.Glyph.Completed : t.Enabled ? Ui.Glyph.Warning : Ui.Glyph.Vpn, 20),
                    Ui.Label(t.Label, $"{pinned}{state}. " + (used.Count == 0 ? Tr.T("Not used") + "." : Tr.T("Used by ") + string.Join(", ", used) + "."), shownProtocol,
                        t.Enabled && live is not null ? Model.HealthText(live) : null, live?.Health?.Down == true)),
                Ui.Across(8, on, Check(id, t.Enabled && live is { Running: true } && Model.Status is { Stopped: not true } && !Model.Checking.Contains(id)),
                    PathDialog.Button(t.Label, () => _ = ShowPath(id), t.Enabled && live is { Running: true } && Model.Status is { Stopped: not true }),
                    RestartButton(id, t.Enabled && live is { Running: true } && Model.Status is { Stopped: not true } && !restarting),
                    Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => _ = Edit(id)), Ui.Button(Tr.T("Remove"), Ui.Glyph.Delete, () => _ = Remove(id))))));
        }
    }

    /// Asks through a tunnel whether it answers and where it comes out.
    private Button Check(string id, bool can)
    {
        var b = Ui.Button("", null, () => _ = DoCheck(id));
        b.Content = Ui.Icon(Ui.Glyph.Check, 14);
        b.IsEnabled = can;
        ToolTipService.SetToolTip(b, can ? Tr.T("Check this tunnel now") : Tr.T("Only a running tunnel can be checked (one a policy uses)"));
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, Tr.T("Check this tunnel now"));
        return b;
    }

    private Task ShowPath(string id) => PathDialog.Show(Model, Root, NetworkPath.OfTunnel(id), Model.Config.TunnelLabel(id));

    private async Task ShowExitPath(string id)
    {
        if (Model.Config.Exits.Find(e => e.Id == id) is { } e) await PathDialog.Show(Model, Root, NetworkPath.OfExit(id), e.Name);
    }

    private async Task DoCheck(string id)
    {
        var label = Model.Config.TunnelLabel(id);
        if (await Model.CheckTunnel(id) is { } problem) await Ui.Tell(Root, Tr.F($"Could not check \u201c{label}\u201d"), problem);
    }

    private async Task Import()
    {
        // The Windows App SDK's own picker: it works in an app that is not packaged and takes the window's id.
        var picker = new FileOpenPicker(window.AppWindow.Id);
        picker.FileTypeFilter.Add(".conf");
        picker.FileTypeFilter.Add(".ovpn");
        var picked = await picker.PickSingleFileAsync();
        if (picked is null) return;
        string text;
        try
        {
            var info = new FileInfo(picked.Path);
            if (info.Length > 1 << 20) throw new IOException(Tr.T("the file is larger than 1 MB, so it is not a profile"));
            text = await File.ReadAllTextAsync(picked.Path);
        }
        catch (Exception e)
        {
            await Ui.Tell(Root, Tr.T("The file could not be read"), e.Message);
            return;
        }
        string? id = null;
        var problem = await Model.Save(c => id = c.AddTunnel(picked.Path, text).Id);
        if (problem is not null)
        {
            await Ui.Tell(Root, Tr.T("The profile was not accepted"), problem);
            return;
        }
        Rebuild();
        if (id is not null && Model.Config.Tunnels.FirstOrDefault(t => t.Id == id) is { MissesSignIn: true }) await Edit(id);
    }

    /// Adds a tunnel from the text of its file.
    private async Task Paste()
    {
        var name = new TextBox { Header = Tr.T("Name"), PlaceholderText = Tr.T("Tokyo") };
        var text = new TextBox
        {
            Header = Tr.T("Configuration"), AcceptsReturn = true, IsSpellCheckEnabled = false, TextWrapping = TextWrapping.NoWrap,
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas"), MinHeight = 200, MaxHeight = 320,
        };
        ScrollViewer.SetVerticalScrollBarVisibility(text, ScrollBarVisibility.Auto);
        ScrollViewer.SetHorizontalScrollBarVisibility(text, ScrollBarVisibility.Auto);
        var problem = Editors.Problem();
        var form = Ui.Stack(12, problem, name, text,
            Ui.Note(Tr.F($"The text of a WireGuard .conf or an OpenVPN .ovpn file. It holds this tunnel\u2019s keys, which stay on {Model.Here}.")));
        var dialog = Editors.Dialog(Root, Tr.T("Paste a configuration"), form);
        dialog.PrimaryButtonText = Tr.T("Add");
        string? id = null;
        Editors.OnSave(dialog, problem, async () =>
        {
            if (name.Text.Trim().Length == 0) return Tr.T("Give the tunnel a name.");
            if (text.Text.Contains("snakey-invite:")) return Tr.T("This is a Snakey invite. Use \u201cPair with a Snakey server\u201d, Other ways.");
            if (!TunnelProfile.LooksRight(text.Text)) return Tr.T("This is not the text of a WireGuard or OpenVPN file: it has neither an [Interface] section nor a remote line.");
            string? added = null;
            var said = await Model.Save(c => added = c.AddPasted(name.Text, text.Text).Id);
            if (said is null) id = added;
            return said;
        });
        await Ui.InTurn(dialog);
        Rebuild();
        if (id is not null && Model.Config.Tunnels.FirstOrDefault(t => t.Id == id) is { MissesSignIn: true }) await Edit(id);
    }

    /// The tunnel's name, its sign-in (OpenVPN) and the profile text
    /// itself. The dialog stays open with the helper's words when the
    /// helper refuses the profile.
    private async Task Edit(string id, bool showProfile = false, bool openProtocols = false)
    {
        var t = Model.Config.Tunnels.FirstOrDefault(x => x.Id == id);
        if (t is null) return;
        var changed = Model.Watch(c => c.Tunnels.Find(x => x.Id == id));
        var name = new TextBox { Header = Tr.T("Name"), Text = t.Name };
        var user = new TextBox { Header = Tr.T("User name"), Text = t.Username ?? "" };
        var pass = new PasswordBox { Header = Tr.T("Password"), Password = t.Password ?? "" };
        var problem = Editors.Problem();
        // No two tunnels of one type may share a name.
        string? Taken(string n) => Model.Config.NameTaken(n, t.Type, id) is { } other ? Tr.F($"Another {TunnelType.Label(t.Type)} tunnel is called {other.Name.Trim()}.") : null;
        var taken = Ui.Note("");
        taken.Foreground = Ui.Brush("SystemFillColorCriticalBrush");
        void ShowTaken() { taken.Text = Taken(name.Text) ?? ""; taken.Visibility = taken.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed; }
        name.TextChanged += (_, _) => ShowTaken();
        ShowTaken();
        var form = Ui.Stack(12, problem, name, taken);
        if (t.IsOpenVPN)
        {
            form.Children.Add(user);
            form.Children.Add(pass);
            form.Children.Add(Ui.Note(t.AsksForSignIn ? Tr.T("This profile asks for a user name and password.") : Tr.T("Only needed when the server asks for them.")));
            form.Children.Add(Ui.Note(Tr.T("They are kept in the helper's settings file, which only the system and administrators can read.")));
        }
        // Snakey: which protocol, BBR, and what the server's owner needs.
        ComboBox? protocol = null;
        ToggleSwitch? bbr = null;
        ToggleSwitch? passthrough = null;
        ToggleSwitch? fastHop = null;
        var offered = t.SnakeyProtocols();
        if (t.Type == TunnelType.Snakey)
        {
            form.Children.Add(Ui.Heading(Tr.T("Connection")));
            if (offered.Count > 0)
            {
                protocol = new ComboBox { Header = Tr.T("Protocol"), HorizontalAlignment = HorizontalAlignment.Stretch };
                protocol.Items.Add(Tr.T("Automatic: ") + string.Join(Tr.T(", then "), offered.Select(p => p.Shown())));
                foreach (var p in offered) protocol.Items.Add(Ui.WithProtocol(p, new TextBlock { Text = $"{p.Shown()} ({p.Summary()})" }));
                protocol.SelectedIndex = t.PinnedSnakeyProtocol() is { } pinned && offered.Contains(pinned) ? offered.IndexOf(pinned) + 1 : 0;
                form.Children.Add(protocol);
                if (openProtocols)
                {
                    // For a CI picture: the second item chosen and the list open.
                    var box = protocol;
                    box.SelectedIndex = Math.Min(1, box.Items.Count - 1);
                    box.Loaded += (_, _) => box.IsDropDownOpen = true;
                }
                if (t.SnakeyUsesBbr() is { } uses)
                {
                    bbr = new ToggleSwitch { Header = Tr.T("BBR on Viper"), IsOn = uses, OnContent = Tr.F($"On: paces what {Model.Here} sends (can help on a lossy uplink)"), OffContent = Tr.T("Off") };
                    var b = bbr;
                    void ShowBbr()
                    {
                        var chosen = protocol.SelectedIndex > 0 ? offered[protocol.SelectedIndex - 1] : (SnakeyProtocol?)null;
                        b.Visibility = chosen is null or SnakeyProtocol.Viper ? Visibility.Visible : Visibility.Collapsed;
                    }
                    protocol.SelectionChanged += (_, _) => ShowBbr();
                    ShowBbr();
                    form.Children.Add(bbr);
                }
                if (t.SnakeyPassthrough() is { } pt)
                {
                    passthrough = new ToggleSwitch { Header = Tr.T("Passthrough on Mamba, Krait and Cobra"), IsOn = pt, OnContent = Tr.T("On: encrypts only the headers of already encrypted traffic"), OffContent = Tr.T("Off") };
                    var ptSwitch = passthrough;
                    var ptNote = Ui.Note(Snakey.PassthroughNote);
                    void ShowPassthrough()
                    {
                        var chosen = protocol.SelectedIndex > 0 ? offered[protocol.SelectedIndex - 1] : (SnakeyProtocol?)null;
                        ptSwitch.Visibility = ptNote.Visibility = chosen is null or SnakeyProtocol.Mamba or SnakeyProtocol.Krait or SnakeyProtocol.Cobra ? Visibility.Visible : Visibility.Collapsed;
                    }
                    protocol.SelectionChanged += (_, _) => ShowPassthrough();
                    ShowPassthrough();
                    form.Children.Add(passthrough);
                    form.Children.Add(ptNote);
                }
            }
            var knowsFastHop = Model.Status?.Knows("path") ?? true;
            fastHop = new ToggleSwitch { Header = Tr.T("Fast Hop"), IsOn = t.FastHop == true, IsEnabled = knowsFastHop, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
            form.Children.Add(fastHop);
            form.Children.Add(Ui.Note(knowsFastHop ? Snakey.FastHopNote : Tr.T("Fast Hop: the Snake that runs this tunnel is older and would not keep this. Update it first.")));
            if (t.SnakeyDevice() is { } dev)
            {
                form.Children.Add(Ui.Heading(Model.HereFirst));
                if (dev.name.Length > 0) form.Children.Add(Ui.Note(Tr.T("Name: ") + dev.name));
                if (Snakey.CodeOf(dev.name, dev.pin, t.SnakeyMambaKey()) is { } code) form.Children.Add(Ui.Copyable(Tr.T("Device code"), code));
                form.Children.Add(Ui.Copyable(Tr.T("Pin"), dev.pin));
                if (t.SnakeyMambaKey() is { } mk) form.Children.Add(Ui.Copyable(Tr.T("Mamba key"), mk));
                form.Children.Add(Ui.Note(TellOwner));
            }
        }
        // The profile holds keys: it is only shown when asked for.
        var conf = new TextBox
        {
            Text = t.Conf.ReplaceLineEndings("\r"), AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap, IsSpellCheckEnabled = false,
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas"), MinHeight = 160, MaxHeight = 320,
        };
        ScrollViewer.SetHorizontalScrollBarVisibility(conf, ScrollBarVisibility.Auto);
        ScrollViewer.SetVerticalScrollBarVisibility(conf, ScrollBarVisibility.Auto);
        var kind = t.IsOpenVPN ? Tr.T("OpenVPN profile (.ovpn)") : t.Type == TunnelType.Snakey ? Tr.T("Snakey profile") : Tr.T("WireGuard profile (.conf)");
        form.Children.Add(new Expander
        {
            Header = Tr.T("VPN profile"), IsExpanded = showProfile, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = Ui.Stack(8, Ui.Note(Tr.F($"The {kind} holds this tunnel's keys. Change an address, a port or a setting here instead of importing the file again.")), conf),
        });
        // Whether the person's other devices get it.
        ToggleSwitch? forAll = null;
        var savedBefore = Model.Syncing?.Tunnels.IsSaved(id) == true;
        if (Model.Syncing?.Tunnels is { } shared)
        {
            forAll = new ToggleSwitch { Header = Tr.T("Save for all devices"), IsOn = savedBefore, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
            form.Children.Add(forAll);
            form.Children.Add(Ui.Note(shared.On
                ? Tr.T("Your other devices get the tunnel with its key, user name and password. Switched off, it is taken out, and every device keeps what it has.")
                : Tr.T("Your other devices can get the tunnel with its key, user name and password, and this device gets the tunnels that are saved for all devices.")));
        }
        Task<string?> ThenShare(Task<string?> saving)
        {
            if (forAll is not null && forAll.IsOn != savedBefore) Share(saving, forAll.IsOn);
            return saving;
        }
        async void Share(Task<string?> saving, bool on)
        {
            if (await saving is null && Model.Syncing is not null) await ExitEditor.NotShared(Root, t.Label, await Model.SaveTunnels([id], on));
        }
        var dialog = Editors.Dialog(Root, Tr.T("Edit tunnel"), form);
        Editors.OnSave(dialog, problem, () => Task.FromResult((Taken(name.Text) ?? changed()) is { } why ? why : Saved.Behind(Model, Tr.F($"Saving \u201c{t.Label}\u201d"), ThenShare(Model.Save(c =>
        {
            var x = c.Tunnels.Find(y => y.Id == id);
            // Removed in another app meanwhile: added again.
            if (x is null) c.Tunnels.Add(x = Json.Read<Tunnel>(Json.Write(t)));
            if (name.Text.Trim().Length > 0) x.Name = name.Text.Trim();
            // The text box keeps lines apart with a carriage return alone.
            var text = conf.Text.ReplaceLineEndings("\n");
            if (text.Trim() != x.Conf.ReplaceLineEndings("\n").Trim()) x.Conf = text.EndsWith('\n') ? text : text + "\n";
            if (protocol is not null)
            {
                var chosen = protocol.SelectedIndex > 0 ? offered[protocol.SelectedIndex - 1] : (SnakeyProtocol?)null;
                if (x.PinnedSnakeyProtocol() != chosen) x.SetSnakeyProtocol(chosen);
            }
            if (bbr is not null && x.SnakeyUsesBbr() is { } was && was != bbr.IsOn) x.SetSnakeyBbr(bbr.IsOn);
            if (passthrough is not null && x.SnakeyPassthrough() is { } ptWas && ptWas != passthrough.IsOn) x.SetSnakeyPassthrough(passthrough.IsOn);
            if (fastHop is not null && (x.FastHop == true) != fastHop.IsOn) x.FastHop = fastHop.IsOn ? true : null;
            if (!x.IsOpenVPN) return;
            x.Username = user.Text.Length > 0 ? user.Text : null;
            x.Password = pass.Password.Length > 0 ? pass.Password : null;
        })))));
        await Ui.InTurn(dialog);
        Rebuild();
    }

    /// Pairing with a snakey server by icons; "Other ways…" opens
    /// the invite dialog.
    private async Task Pair(string? connectAtOnce = null)
    {
        await PairingDialog.Show(Model, Root, Invite, connectAtOnce);
        Rebuild();
    }

    /// A snakey server's owner hands out an invite line. The helper makes
    /// this computer's key from it; the owner then adds the key's pin on
    /// the server.
    private async Task Invite()
    {
        var invite = new TextBox { Header = Tr.T("Invite"), PlaceholderText = Tr.T("snakey-invite:…"), AcceptsReturn = false, IsSpellCheckEnabled = false };
        var name = new TextBox { Header = Tr.T("Tunnel name"), PlaceholderText = Tr.T("Home server") };
        var device = new TextBox { Header = Tr.F($"Name of {Model.Here} on the server"), Text = Model.DeviceName };
        var problem = Editors.Problem();
        var form = Ui.Stack(12, problem, invite, name, device,
            Ui.Note(Tr.T("The server's owner makes the invite on the server (snakey device invite, or the router's Snake page).")));
        var dialog = Editors.Dialog(Root, Tr.T("Add a Snakey tunnel"), form);
        dialog.PrimaryButtonText = Tr.T("Add");
        (SnakeyImport made, string device)? added = null;
        Editors.OnSave(dialog, problem, async () =>
        {
            if (invite.Text.Trim().Length == 0) return Tr.T("Paste the invite.");
            var called = name.Text.Trim().Length > 0 ? name.Text.Trim() : "Snakey";
            SnakeyImport made;
            try
            {
                made = await Model.Helper.SnakeyImportAsync(invite.Text.Trim(), device.Text.Trim());
            }
            catch (Exception e)
            {
                return Format.Sentence(e.Message);
            }
            var said = await Model.Save(c => c.AddSnakey(called, made.Conf));
            if (said is null) added = (made, device.Text.Trim());
            return said;
        });
        await Ui.InTurn(dialog);
        Rebuild();
        if (added is { } a) await Added(a.made, a.device);
    }

    private static string TellOwner => Tr.T("The server lets in only devices its owner allowed, so give the owner this device code. On a server with the snakey program, they run \u201csnakey device add\u201d and paste the code when it asks. On a Snake router, or a computer with Snake, they add the device by its code. Until then this tunnel keeps trying by itself.");

    /// After an invite: what the server's owner has to add, with copy buttons.
    private async Task Added(SnakeyImport made, string device)
    {
        var form = Ui.Stack(12, Ui.Text(Tr.F($"The tunnel is added. The server lets {Model.Here} in once its owner adds it there.")));
        if (Snakey.CodeOf(device, made.Pin, made.MambaKey) is { } code) form.Children.Add(Ui.Copyable(Tr.T("Device code"), code));
        form.Children.Add(Ui.Copyable(Tr.T("Pin"), made.Pin));
        if (!string.IsNullOrEmpty(made.MambaKey)) form.Children.Add(Ui.Copyable(Tr.T("Mamba key"), made.MambaKey));
        form.Children.Add(Ui.Note(TellOwner));
        var dialog = Editors.Dialog(Root, Tr.F($"Tell the server about {Model.Here}"), form);
        dialog.PrimaryButtonText = "";
        dialog.CloseButtonText = Tr.T("Done");
        dialog.DefaultButton = ContentDialogButton.Close;
        await Ui.InTurn(dialog);
    }

    private async Task Remove(string id)
    {
        var t = Model.Config.Tunnels.FirstOrDefault(x => x.Id == id);
        if (t is null) return;
        // A tunnel an exit or policy needs cannot go: it would be left without it.
        if (Model.Config.ExitsKeeping(id) is { Count: > 0 } exits)
        {
            var names = string.Join(", ", exits.Select(e => $"“{e.Name}”"));
            await Ui.Tell(Root, Tr.F($"Could not remove \u201c{t.Label}\u201d"), exits.TrueForAll(e => e.Tunnels.Contains(id))
                ? Tr.F($"These exits still go through it: {names}. Take it out of them first.")
                : Tr.F($"These exits still go through it, some by way of a saved router: {names}. Give them another way first."));
            return;
        }
        var (used, byName) = Model.Config.PoliciesKeeping(id);
        if (used.Count > 0)
        {
            var which = used.Count == 1 ? Tr.T("that policy") : Tr.T("those policies");
            await Ui.Tell(Root, Tr.F($"Could not remove \u201c{t.Label}\u201d"), (byName
                ? Tr.F($"This tunnel is still in use by {Format.Quoted(used)}. Take it out of {which} first.")
                : Tr.F($"This tunnel is still in use by {Format.Quoted(used)}, also through a saved router, a folder or the Default page. Choose another way for {which} first."))
                + (Model.Config.Policies.Any(p => p.From is not null && p.Tunnels.Contains(id)) ? " " + Tr.T("For a policy that follows a router, choose another tunnel on that router's page.") : ""));
            return;
        }
        if (!await Ui.Confirm(Root, Tr.F($"Remove \u201c{t.Label}\u201d?"), Tr.F($"Its keys are removed from {Model.Here}.") + (Model.Syncing?.Tunnels.IsSaved(id) == true ? " " + Tr.T("Your other devices keep the tunnel.") : ""), Tr.T("Remove"))) return;
        await Report(await Model.Save(c => c.RemoveTunnel(id)));
    }

    private async Task RemoveExit(string id)
    {
        await Report(await ExitEditor.Delete(Model, Root, id));
    }

    private async Task Report(string? problem)
    {
        // Undone with a refused change before it: that one's message already said so.
        if (problem is not null && problem != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Model.NotSaved, problem);
        Rebuild();
    }
}
