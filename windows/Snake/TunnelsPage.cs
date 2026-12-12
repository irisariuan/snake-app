using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;

namespace Snake;

/// The device's own tunnels: import a profile, name it, sign in, remove.
public sealed class TunnelsPage(AppModel model, Window window) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, Model.Config.Tunnels, s = Model.Status?.Tunnels, o = Model.Status?.OpenVPN, k = Model.Status?.Snakey, Model.Status?.Stopped });

    /// tunnel:<id>, invite.
    protected override void Open(string[] what)
    {
        if (what[0] == "tunnel") _ = Edit(what[1], showProfile: true);
        if (what[0] == "invite") _ = Invite();
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Title("Tunnels"), Ui.Across(8,
            Ui.Button("Add from a snakey invite…", Ui.Glyph.Link, () => _ = Invite()),
            Ui.Button("Import profile…", Ui.Glyph.OpenFile, () => _ = Import(), accent: true))));
        if (HelperProblem(page)) return;
        page.Children.Add(Ui.Note("A tunnel is a VPN connection this computer makes itself. Import a WireGuard (.conf) or OpenVPN (.ovpn) profile, or paste the invite of a snakey server, then choose the tunnel in a policy."));
        if (Model.Config.Tunnels.Any(t => t.Type == TunnelType.Snakey) && Model.Status is { Stopped: not true, Snakey: false })
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, "Snakey tunnels do not work with this helper", "They stay off. WireGuard tunnels work."));
        if (Model.Config.Tunnels.Any(t => t.IsOpenVPN) && Model.Status?.OpenVPN == false)
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, "This helper was built without OpenVPN", "OpenVPN tunnels stay off. WireGuard tunnels work."));
        if (Model.Config.Tunnels.Count == 0)
        {
            page.Children.Add(Ui.Card(Ui.Text("No tunnels yet."), Ui.Note("Your VPN provider or your own server gives you the profile file.")));
            return;
        }
        foreach (var t in Model.Config.Tunnels)
        {
            var live = Model.Status?.Tunnels.FirstOrDefault(s => s.Id == t.Id);
            var kind = t.IsOpenVPN ? "OpenVPN" : t.Type == TunnelType.Snakey ? "Snakey" : "WireGuard";
            var state = Model.Status?.Stopped == true ? "Routing is stopped" : !t.Enabled ? "Off" : t.MissesSignIn ? "Needs a user name and password" : live?.ShortState ?? "Starting";
            var ok = t.Enabled && live is { Running: true } && string.IsNullOrEmpty(live.Error);
            var on = new ToggleSwitch { IsOn = t.Enabled, OnContent = "", OffContent = "", MinWidth = 0 };
            var id = t.Id;
            on.Toggled += async (_, _) =>
            {
                var want = on.IsOn;
                if (Model.Config.Tunnels.FirstOrDefault(x => x.Id == id)?.Enabled == want) return;
                await Report(await Model.Save(c => c.Tunnels.First(x => x.Id == id).Enabled = want));
            };
            var used = Model.Config.PoliciesUsing(t.Id);
            page.Children.Add(Ui.Card(Ui.Row(
                Ui.Lead(Ui.Icon(ok ? Ui.Glyph.Completed : t.Enabled ? Ui.Glyph.Warning : Ui.Glyph.Vpn, 20),
                    Ui.Label(t.Name, $"{kind}. {state}. " + (used.Count == 0 ? "No policy uses it." : "Used by " + string.Join(", ", used) + "."))),
                Ui.Across(8, on, Ui.Button("Edit", Ui.Glyph.Edit, () => _ = Edit(id)), Ui.Button("Remove", Ui.Glyph.Delete, () => _ = Remove(id))))));
        }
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
            if (info.Length > 1 << 20) throw new IOException("the file is larger than 1 MB, so it is not a profile");
            text = await File.ReadAllTextAsync(picked.Path);
        }
        catch (Exception e)
        {
            await Ui.Tell(XamlRoot, "The file could not be read", e.Message);
            return;
        }
        string? id = null;
        var problem = await Model.Save(c => id = c.AddTunnel(picked.Path, text).Id);
        if (problem is not null)
        {
            await Ui.Tell(XamlRoot, "The profile was not accepted", problem);
            return;
        }
        Rebuild();
        if (id is not null && Model.Config.Tunnels.FirstOrDefault(t => t.Id == id) is { MissesSignIn: true }) await Edit(id);
    }

    /// The tunnel's name, its sign-in (OpenVPN) and the profile text
    /// itself. The dialog stays open with the helper's words when the
    /// helper refuses the profile.
    private async Task Edit(string id, bool showProfile = false)
    {
        var t = Model.Config.Tunnels.FirstOrDefault(x => x.Id == id);
        if (t is null) return;
        var name = new TextBox { Header = "Name", Text = t.Name };
        var user = new TextBox { Header = "User name", Text = t.Username ?? "" };
        var pass = new PasswordBox { Header = "Password", Password = t.Password ?? "" };
        var problem = Editors.Problem();
        var form = Ui.Stack(12, problem, name);
        if (t.IsOpenVPN)
        {
            form.Children.Add(user);
            form.Children.Add(pass);
            form.Children.Add(Ui.Note(t.AsksForSignIn ? "This profile asks for a user name and password." : "Only needed when the server asks for them."));
            form.Children.Add(Ui.Note("They are kept in the helper's settings file, which only the system and administrators can read."));
        }
        // The profile holds keys: it is only shown when asked for.
        var conf = new TextBox
        {
            Text = t.Conf.ReplaceLineEndings("\r"), AcceptsReturn = true, TextWrapping = TextWrapping.NoWrap, IsSpellCheckEnabled = false,
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas"), MinHeight = 160, MaxHeight = 320,
        };
        ScrollViewer.SetHorizontalScrollBarVisibility(conf, ScrollBarVisibility.Auto);
        ScrollViewer.SetVerticalScrollBarVisibility(conf, ScrollBarVisibility.Auto);
        var kind = t.IsOpenVPN ? "OpenVPN profile (.ovpn)" : t.Type == TunnelType.Snakey ? "snakey profile" : "WireGuard profile (.conf)";
        form.Children.Add(new Expander
        {
            Header = "Edit the " + kind, IsExpanded = showProfile, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = Ui.Stack(8, Ui.Note("The profile holds this tunnel's keys. Change an address, a port or a setting here instead of importing the file again."), conf),
        });
        var dialog = Editors.Dialog(XamlRoot, "Edit tunnel", form);
        Editors.OnSave(dialog, problem, () => Model.Save(c =>
        {
            var x = c.Tunnels.First(y => y.Id == id);
            if (name.Text.Trim().Length > 0) x.Name = name.Text.Trim();
            // The text box keeps lines apart with a carriage return alone.
            var text = conf.Text.ReplaceLineEndings("\n");
            if (text.Trim() != x.Conf.ReplaceLineEndings("\n").Trim()) x.Conf = text.EndsWith('\n') ? text : text + "\n";
            if (!x.IsOpenVPN) return;
            x.Username = user.Text.Length > 0 ? user.Text : null;
            x.Password = pass.Password.Length > 0 ? pass.Password : null;
        }));
        await dialog.ShowAsync();
        Rebuild();
    }

    /// A snakey server's owner hands out an invite line. The helper makes
    /// this computer's key from it; the owner then adds the key's pin on
    /// the server.
    private async Task Invite()
    {
        var invite = new TextBox { Header = "Invite", PlaceholderText = "snakey-invite:…", AcceptsReturn = false, IsSpellCheckEnabled = false };
        var name = new TextBox { Header = "Tunnel name", PlaceholderText = "Home server" };
        var device = new TextBox { Header = "This computer's name on the server", Text = Environment.MachineName };
        var problem = Editors.Problem();
        var form = Ui.Stack(12, problem, invite, name, device,
            Ui.Note("The server's owner makes the invite on the server (snakey device add, or the router's snake page)."));
        var dialog = Editors.Dialog(XamlRoot, "Add a snakey tunnel", form);
        dialog.PrimaryButtonText = "Add";
        string? pin = null;
        Editors.OnSave(dialog, problem, async () =>
        {
            if (invite.Text.Trim().Length == 0) return "Paste the invite.";
            var called = name.Text.Trim().Length > 0 ? name.Text.Trim() : "Snakey";
            SnakeyImport made;
            try
            {
                made = await Model.Helper.SnakeyImportAsync(invite.Text.Trim(), device.Text.Trim());
            }
            catch (Exception e)
            {
                return e.Message;
            }
            var said = await Model.Save(c => c.AddSnakey(called, made.Conf));
            if (said is null) pin = made.Pin;
            return said;
        });
        await dialog.ShowAsync();
        Rebuild();
        if (!string.IsNullOrEmpty(pin))
            await Ui.Tell(XamlRoot, "Tell the server about this computer", $"The tunnel is added. The server lets this computer in once its owner adds this pin there:\n\n{pin}");
    }

    private async Task Remove(string id)
    {
        var t = Model.Config.Tunnels.FirstOrDefault(x => x.Id == id);
        if (t is null) return;
        var used = Model.Config.PoliciesUsing(id);
        var message = used.Count == 0 ? "No policy uses it."
            : $"These policies use it and lose it: {string.Join(", ", used)}. A policy left without a tunnel follows its kill switch.";
        if (!await Ui.Confirm(XamlRoot, $"Remove \"{t.Name}\"?", message, "Remove")) return;
        await Report(await Model.Save(c => c.RemoveTunnel(id)));
    }

    private async Task Report(string? problem)
    {
        if (problem is not null) await Ui.Tell(XamlRoot, "Not saved", problem);
        Rebuild();
    }
}
