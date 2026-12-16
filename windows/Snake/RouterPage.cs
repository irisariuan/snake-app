using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Saved snake routers: recognising them on a network, what each
/// policy does there, the tunnel that reaches one from elsewhere, and
/// copying a router's policies.
public sealed class RouterPage(AppModel model) : LivePage(model)
{
    protected override string Key() => Json.Write(new
    {
        Model.Problem, Model.Config.Mode, Model.Config.Routers, Model.Status?.Home, Model.Status?.Stopped,
        p = Model.Config.Policies.Select(p => new { p.Id, p.Name, p.AtRouters, p.Via }).ToList(),
    });

    /// router (the first saved router's sheet), copy.
    protected override void Open(string[] what)
    {
        if (what[0] == "router" && Model.Config.Routers.Count > 0) _ = EditRouter(Model.Config.Routers[0].Key, isNew: false);
        if (what[0] == "copy") _ = Copy();
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title("Routers"));
        if (HelperProblem(page)) return;
        var c = Model.Config;
        var connected = c.Mode == Mode.Connected;
        var toggle = new ToggleSwitch { IsOn = connected, OnContent = "On", OffContent = "Off" };
        toggle.Toggled += async (_, _) =>
        {
            if (toggle.IsOn == (Model.Config.Mode == Mode.Connected)) return;
            var on = toggle.IsOn;
            await Report(await Model.Save(cfg => cfg.Mode = on ? Mode.Connected : Mode.Isolated));
        };
        page.Children.Add(Ui.Card(Ui.Row(Ui.Label("Work with my snake routers",
            "On a saved router's network the router carries the traffic, and each policy says what it does there: use one of the router's policies, leave it to the router, " +
            "or still use this computer's own tunnels. The router never gives its tunnel keys to this computer."), toggle)));

        var looks = connected || c.Policies.Any(p => p.Kind == PolicyKind.Via);
        if (!looks && c.Routers.Count == 0) return;

        var home = Model.Status?.Home ?? new HomeStatus();
        if (Model.Status?.Stopped == true)
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, "Routing is stopped", "Start routing on the Overview page to look for routers."));
        else if (looks)
        {
            var (glyph, title) = home.State switch
            {
                HomeStatus.Home => (Ui.Glyph.Completed, "At " + (string.IsNullOrEmpty(home.Name) ? "a saved router" : home.Name)),
                HomeStatus.Found => (Ui.Glyph.Link, "A snake router is on this network"),
                _ => (Ui.Glyph.Globe, "Away from saved routers"),
            };
            var lines = Ui.Stack(2, Ui.Big(title));
            if (home.Router is not null) lines.Children.Add(Ui.Note($"Router {home.Router}, snake {home.Version}"));
            if (home.Fingerprint is not null) lines.Children.Add(Ui.Note($"Key fingerprint: {home.Fingerprint}"));
            if (home.State == HomeStatus.Home)
                lines.Children.Add(Ui.Note(home.Marking switch
                {
                    "tag" => "Connections are marked with a tag on their packets.",
                    "register" => "This computer tells the router about each connection.",
                    _ => "The router cannot be told about connections from here.",
                }));
            if (home.State is HomeStatus.Away or HomeStatus.Off && !string.IsNullOrEmpty(home.Error)) lines.Children.Add(Ui.Note(home.Error!));
            var card = Ui.Card(Ui.Lead(Ui.Icon(glyph, 28), lines));
            var actions = Ui.Across(8, Ui.Button("Look again", Ui.Glyph.Refresh, () => _ = Model.CheckHome()));
            if (home.State == HomeStatus.Found && home.Key is not null)
            {
                ((StackPanel)card.Child).Children.Add(Ui.Note("Compare the fingerprint with the one the router's own page shows (policy editor, \"Offer to the snake app on devices\"). " +
                    "If they match, this is your router."));
                actions.Children.Insert(0, Ui.Button("Save this router…", null, () => _ = EditRouter(home.Key, isNew: true), accent: true));
            }
            if (home.State == HomeStatus.Home && home.Key is not null)
                actions.Children.Add(Ui.Button("Copy its policies…", null, () => _ = Copy()));
            ((StackPanel)card.Child).Children.Add(actions);
            page.Children.Add(card);
            if (home.Missing.Count > 0)
                page.Children.Add(Ui.Info(InfoBarSeverity.Warning, "The router does not offer some policies any more",
                    string.Join(", ", home.Missing) + ". Connections of your policies that use them follow the kill switch."));
        }

        page.Children.Add(Ui.Heading("Saved routers"));
        if (c.Routers.Count == 0)
            page.Children.Add(Ui.Card(Ui.Text("No saved routers yet."), Ui.Note("Connect this computer to your snake router's network; the router then shows here and can be saved.")));
        foreach (var r in c.Routers)
        {
            var key = r.Key;
            var here = home.State == HomeStatus.Home && home.Key == key;
            var own = c.Policies.Count(p => p.AtRouters?.GetValueOrDefault(key) is { IsEmpty: false });
            var via = c.Policies.Count(p => p.Kind == PolicyKind.Via && p.Via == key);
            var says = new List<string>();
            if (!string.IsNullOrEmpty(r.Group)) says.Add("Group " + r.Group);
            says.Add(own == 0 ? "no policy has its own choice here" : own == 1 ? "1 policy has its own choice here" : $"{own} policies have their own choice here");
            if (via > 0) says.Add(via == 1 ? "1 policy goes via it" : $"{via} policies go via it");
            var tunnel = c.Tunnels.FirstOrDefault(t => t.Id == r.Tunnel)?.Label;
            says.Add(tunnel is null ? "no tunnel to it" : "reached through the tunnel " + tunnel);
            page.Children.Add(Ui.Card(Ui.Row(
                Ui.Lead(Ui.Icon(here ? Ui.Glyph.Completed : Ui.Glyph.Network, 20), Ui.Label(r.Shown + (here ? "  (here now)" : ""), string.Join(", ", says) + ".")),
                Ui.Across(8, Ui.Button("Edit", Ui.Glyph.Edit, () => _ = EditRouter(key, isNew: false)), Editors.Remove(() => _ = Forget(key))))));
        }

        if (home.State == HomeStatus.Home && home.Policies.Count > 0)
        {
            page.Children.Add(Ui.Heading("Policies this router offers"));
            page.Children.Add(Ui.Note("Choose one for a policy of this computer: Edit on the router above, or the policy's \"Routers\" tab."));
            foreach (var p in home.Policies)
                page.Children.Add(Ui.Card(Ui.Row(Ui.Label(p.Name, "Through " + string.Join(", then ", p.Tunnels)),
                    Ui.Note(p.Restricted == true ? "Only for chosen devices" : ""))));
        }
    }

    /// A router's sheet: its name and group, the tunnel that reaches it
    /// from elsewhere, and what each policy does on its network.
    private async Task EditRouter(string key, bool isNew, RouterLink? draft = null)
    {
        var c = Model.Config;
        // Edit again: what was typed, not what the helper has.
        var r = draft is not null ? Json.Read<RouterLink>(Json.Write(draft))
            : c.Copy().Routers.FirstOrDefault(x => x.Key == key) ?? new RouterLink { Key = key };
        var home = Model.Status?.Home;
        var name = new TextBox { Header = "Name", Text = r.Name ?? "", PlaceholderText = "Home, Office, Parents…" };
        var group = new ComboBox { Header = "Group (a label only)", IsEditable = true, HorizontalAlignment = HorizontalAlignment.Stretch, PlaceholderText = "None" };
        foreach (var g in c.Routers.Select(x => x.Group ?? "").Where(g => g.Length > 0).Distinct()) group.Items.Add(g);
        group.Text = r.Group ?? "";
        var tunnel = new ComboBox { Header = "This computer's tunnel that ends at this router", HorizontalAlignment = HorizontalAlignment.Stretch };
        tunnel.Items.Add("None");
        foreach (var t in c.Tunnels) tunnel.Items.Add(t.Label);
        tunnel.SelectedIndex = c.Tunnels.FindIndex(t => t.Id == r.Tunnel) + 1;
        var form = Ui.Stack(12, name, group, tunnel,
            Ui.Note("Policies that go \"via\" this router use this tunnel while this computer is somewhere else, for example a snakey or WireGuard server that runs on the router."));
        var problem = Editors.Problem();
        form.Children.Insert(0, problem);
        var readPlaces = new List<(int id, Func<Place?> read)>();
        if (c.Policies.Count > 0)
        {
            form.Children.Add(Ui.Heading("What each policy does on this router's network"));
            foreach (var p in c.Policies)
            {
                // A router being saved is not in the list yet: offer what it offers now.
                var cfg = isNew ? WithRouter(c, r, home) : c;
                var (box, read) = Editors.PlacePicker(cfg, Model.Status, p, key, p.AtRouters?.GetValueOrDefault(key));
                box.Header = p.Name.Length > 0 ? p.Name : $"Policy {p.Id}";
                form.Children.Add(box);
                readPlaces.Add((p.Id, read));
            }
        }
        var dialog = Editors.Dialog(XamlRoot, isNew ? "Save this router" : "Edit router", form);
        RouterLink? typed = null;
        Editors.OnSaveBehind(dialog, problem, isNew ? "Saving the router" : $"Saving \u201c{r.Shown}\u201d", async () =>
        {
            r.Name = name.Text.Trim().Length > 0 ? name.Text.Trim() : null;
            r.Group = group.Text.Trim().Length > 0 ? group.Text.Trim() : null;
            r.Tunnel = tunnel.SelectedIndex > 0 ? c.Tunnels[tunnel.SelectedIndex - 1].Id : null;
            if (home?.Key == key && home.Policies.Count > 0) r.Offered = home.Policies.Select(x => x.Name).ToList();
            typed = Json.Read<RouterLink>(Json.Write(r));
            var sending = Model.Save(cfg =>
            {
                var at = cfg.Routers.FindIndex(x => x.Key == key);
                if (at >= 0) cfg.Routers[at] = r;
                else cfg.Routers.Add(r);
                foreach (var (id, read) in readPlaces)
                {
                    var p = cfg.Policies.FirstOrDefault(x => x.Id == id);
                    if (p is null) continue;
                    p.AtRouters ??= new();
                    if (read() is { } place) p.AtRouters[key] = place;
                    else p.AtRouters.Remove(key);
                    p.Tidy();
                }
            });
            // Looks at the network again once the helper has the router (as the Mac does).
            return Saved.Behind(CheckAfter(sending));
        }, () => typed is { } d ? EditRouter(key, isNew && Model.Config.Routers.All(x => x.Key != key), d) : Task.CompletedTask);
        await Ui.Show(dialog);
        Rebuild();
    }

    /// The helper's answer to a save; once it took the change, the home check runs again.
    private async Task<string?> CheckAfter(Task<string?> sending)
    {
        var said = await sending;
        if (said is null) await Model.CheckHome();
        return said;
    }

    private static ClientConfig WithRouter(ClientConfig c, RouterLink r, HomeStatus? home)
    {
        var copy = c.Copy();
        if (copy.Routers.All(x => x.Key != r.Key))
            copy.Routers.Add(new RouterLink { Key = r.Key, Name = r.Name, Offered = home?.Key == r.Key ? home.Policies.Select(p => p.Name).ToList() : null });
        return copy;
    }

    /// Copies the rules of this router's policies into policies of this
    /// computer. Tunnels are matched by name; keys never leave the router.
    private async Task Copy()
    {
        RouterCopies copies;
        try
        {
            copies = await Model.Helper.CopiesAsync();
        }
        catch (Exception e)
        {
            await Ui.Tell(XamlRoot, "The router's policies could not be read", e.Message + "\n\nThe router needs a snake version that lets devices copy its policies.");
            return;
        }
        if (copies.Policies.Count == 0)
        {
            await Ui.Tell(XamlRoot, "Nothing to copy", "This router has no policies a device may copy.");
            return;
        }
        var boxes = copies.Policies.Select(p =>
        {
            var n = p.Domains.Count + p.Asns.Count + p.Cidrs.Count;
            return (p.Name, box: new CheckBox { Content = $"{p.Name}  ({(n == 1 ? "1 rule" : n + " rules")}, through {(p.Tunnels.Count == 0 ? "no tunnel" : string.Join(", then ", p.Tunnels))})", IsChecked = true });
        }).ToList();
        var problem = Editors.Problem();
        var form = Ui.Stack(8, problem,
            Ui.Note("Each copy becomes a policy of this computer with the same rules, in a folder named after the router. A copy uses this computer's tunnel of the same name; " +
                "without one it goes via the router when the router has a tunnel set, else it is saved turned off for you to finish. Rules for devices and the router's keys are not copied."));
        foreach (var b in boxes) form.Children.Add(b.box);
        var dialog = Editors.Dialog(XamlRoot, $"Copy policies from {copies.Router}", form);
        dialog.PrimaryButtonText = "Copy";
        Editors.OnSave(dialog, problem, async () =>
        {
            var names = boxes.Where(b => b.box.IsChecked == true).Select(b => b.Name).ToList();
            if (names.Count == 0) return "Tick at least one policy.";
            List<Policy> made;
            try
            {
                made = await Model.Helper.CopyAsync(names);
            }
            catch (Exception e)
            {
                return e.Message;
            }
            return await Model.Save(cfg =>
            {
                foreach (var p in made)
                {
                    cfg.Policies.Add(p);
                    if (!string.IsNullOrEmpty(p.Folder) && cfg.Folders.All(f => f.Name != p.Folder)) cfg.Folders.Add(new Folder { Name = p.Folder! });
                }
            });
        });
        await Ui.Show(dialog);
        Rebuild();
    }

    private async Task Forget(string key)
    {
        var c = Model.Config;
        var via = c.Policies.Where(p => p.Kind == PolicyKind.Via && p.Via == key).Select(p => p.Name).ToList();
        var message = "This computer then treats its network like any other network." +
            (via.Count > 0 ? $" These policies go via it: {string.Join(", ", via)}. Each changes to its own tunnels, or is turned off when it has none." : "");
        if (!await Ui.Confirm(XamlRoot, $"Forget {c.RouterName(key)}?", message, "Forget")) return;
        await Report(await Model.Save(cfg => cfg.ForgetRouter(key)));
    }

    private async Task Report(string? problem)
    {
        if (problem is not null) await Ui.Tell(XamlRoot, "Could not save", problem);
        await Model.CheckHome();
        Rebuild();
    }
}
