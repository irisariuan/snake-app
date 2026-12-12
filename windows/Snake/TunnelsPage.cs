using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;

namespace Snake;

/// The device's own tunnels: import a profile, name it, sign in, remove.
public sealed class TunnelsPage(AppModel model, Window window) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, Model.Config.Tunnels, s = Model.Status?.Tunnels, o = Model.Status?.OpenVPN });

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Title("Tunnels"), Ui.Button("Import profile…", Ui.Glyph.OpenFile, () => _ = Import(), accent: true)));
        if (HelperProblem(page)) return;
        page.Children.Add(Ui.Note("A tunnel is a VPN connection this computer makes itself. Import a WireGuard (.conf) or OpenVPN (.ovpn) profile, then choose the tunnel in a policy."));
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
            var kind = t.IsOpenVPN ? "OpenVPN" : "WireGuard";
            var state = !t.Enabled ? "Off" : t.MissesSignIn ? "Needs a user name and password" : live?.ShortState ?? "Starting";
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
                Ui.Across(12, Ui.Icon(ok ? Ui.Glyph.Completed : t.Enabled ? Ui.Glyph.Warning : Ui.Glyph.Vpn, 20),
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

    private async Task Edit(string id)
    {
        var t = Model.Config.Tunnels.FirstOrDefault(x => x.Id == id);
        if (t is null) return;
        var name = new TextBox { Header = "Name", Text = t.Name };
        var user = new TextBox { Header = "User name", Text = t.Username ?? "" };
        var pass = new PasswordBox { Header = "Password", Password = t.Password ?? "" };
        var form = Ui.Stack(12, name);
        if (t.IsOpenVPN)
        {
            form.Children.Add(user);
            form.Children.Add(pass);
            form.Children.Add(Ui.Note(t.AsksForSignIn ? "This profile asks for a user name and password." : "Only needed when the server asks for them."));
            form.Children.Add(Ui.Note("They are kept in the helper's settings file, which only the system and administrators can read."));
        }
        form.MinWidth = 360;
        var dialog = new ContentDialog
        {
            XamlRoot = XamlRoot, Title = "Edit tunnel", Content = form, PrimaryButtonText = "Save", CloseButtonText = "Cancel",
            DefaultButton = ContentDialogButton.Primary,
        };
        if (await dialog.ShowAsync() != ContentDialogResult.Primary) return;
        await Report(await Model.Save(c =>
        {
            var x = c.Tunnels.First(y => y.Id == id);
            if (name.Text.Trim().Length > 0) x.Name = name.Text.Trim();
            if (!x.IsOpenVPN) return;
            x.Username = user.Text.Length > 0 ? user.Text : null;
            x.Password = pass.Password.Length > 0 ? pass.Password : null;
        }));
    }

    private async Task Remove(string id)
    {
        var t = Model.Config.Tunnels.FirstOrDefault(x => x.Id == id);
        if (t is null) return;
        var used = Model.Config.PoliciesUsing(id);
        var message = used.Count == 0 ? "No policy uses it."
            : $"These policies use it and lose it: {string.Join(", ", used)}. A policy left without a tunnel follows its kill switch.";
        if (!await Ui.Confirm(XamlRoot, $"Remove \"{t.Name}\"?", message, "Remove")) return;
        await Report(await Model.Save(c =>
        {
            c.Tunnels.RemoveAll(x => x.Id == id);
            foreach (var p in c.Policies) p.Tunnels.Remove(id);
        }));
    }

    private async Task Report(string? problem)
    {
        if (problem is not null) await Ui.Tell(XamlRoot, "Not saved", problem);
        Rebuild();
    }
}
