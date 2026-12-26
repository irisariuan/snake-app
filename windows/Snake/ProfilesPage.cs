using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Profiles: which policies are on, and through which exit. One runs at a time:
/// the one picked by hand, else the one linked to the saved router of
/// this network, else the default. With no profiles every policy runs.
public sealed class ProfilesPage(AppModel model) : LivePage(model)
{
    protected override string Key() => Json.Write(new
    {
        Model.Problem, Model.Config.Profiles, Model.Config.DefaultProfile, Model.Config.ProfilePick, Model.Status?.Profile,
        r = Model.Config.Routers.Select(r => new { r.Key, r.Name }).ToList(),
        p = Model.Config.Policies.Select(p => new { p.Id, p.Name, p.Enabled, p.Exit, own = p.From is null }).ToList(), Model.Config.Exits, Model.Config.UseExits,
        t = Model.Config.Tunnels.Select(t => new { t.Id, t.Label }).ToList(),
    });

    /// For screenshots (SNAKE_OPEN): profile:<id>, new.
    protected override void Open(string[] what)
    {
        if (what[0] == "profile" && what.Length > 1 && int.TryParse(what[1], out var id)) _ = Edit(id);
        if (what[0] == "new") _ = Edit(null);
    }

    private static string Why(string why) => why switch
    {
        ProfileStatus.Picked => Tr.T("chosen by hand"),
        ProfileStatus.Router => Tr.T("linked to this network's router"),
        ProfileStatus.Default => Tr.T("the default"),
        _ => why,
    };

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Title(Titled(Tr.T("Profiles"))), Editing(Ui.Button(Tr.T("New profile"), Ui.Glyph.Add, () => _ = Edit(null), accent: true))));
        if (HelperProblem(page)) return;
        page.Children.Add(Ui.Note(Tr.T("A profile says which of your policies are on, and which exit each goes through. One profile runs at a time: the one you pick here, else the one linked to the saved router of the network you are on, else the default. Policies outside the running profile are left out. With no profile running, every policy runs.")));
        var c = Model.Config;
        var running = Model.Status?.Profile;
        page.Children.Add(Ui.Card(Ui.Label(Tr.T("Running now"),
            running is null ? (c.Profiles.Count == 0 ? Tr.T("Every policy (no profiles yet)") : Tr.T("Every policy (no profile chosen, linked or default)")) : $"{running.Name}, {Why(running.Why)}")));
        if (c.Profiles.Count == 0) return;

        var pick = new ComboBox { Header = Tr.T("Choose profile"), HorizontalAlignment = HorizontalAlignment.Stretch };
        pick.Items.Add(Tr.T("Automatically (linked router, else the default)"));
        foreach (var p in c.Profiles) pick.Items.Add(p.Name);
        pick.SelectedIndex = c.Profiles.FindIndex(p => p.Id == c.ProfilePick) + 1;
        pick.SelectionChanged += async (_, _) =>
        {
            int? want = pick.SelectedIndex > 0 ? c.Profiles[pick.SelectedIndex - 1].Id : null;
            if (want == Model.Config.ProfilePick) return;
            await Report(await Model.Save(cfg => cfg.ProfilePick = want));
        };
        var def = new ComboBox { Header = Tr.T("Default profile"), HorizontalAlignment = HorizontalAlignment.Stretch };
        def.Items.Add(Tr.T("None: every policy runs where no profile is linked"));
        foreach (var p in c.Profiles) def.Items.Add(p.Name);
        def.SelectedIndex = c.Profiles.FindIndex(p => p.Id == c.DefaultProfile) + 1;
        def.SelectionChanged += async (_, _) =>
        {
            int? want = def.SelectedIndex > 0 ? c.Profiles[def.SelectedIndex - 1].Id : null;
            if (want == Model.Config.DefaultProfile) return;
            await Report(await Model.Save(cfg => cfg.DefaultProfile = want));
        };
        page.Children.Add(Ui.Card(Ui.Stack(12, pick, def)));

        if (c.Policies.Count > 0)
            page.Children.Add(Ui.Card(Ui.Heading(Tr.T("What each policy does")),
                ExitEditor.Table(c, running?.Id, async (policy, at, exit) => await Report(await Model.Save(cfg => cfg.SetWay(exit, policy.Id, at)))),
                Ui.Note(Tr.T("Off, or the exit it goes through. A change applies at once."))));

        foreach (var p in c.Profiles)
        {
            var id = p.Id;
            var tags = new List<string>();
            if (running?.Id == p.Id) tags.Add(Tr.T("Running"));
            if (c.DefaultProfile == p.Id) tags.Add(Tr.T("Default"));
            var routers = (p.Routers ?? []).Select(k => c.Routers.FirstOrDefault(r => r.Key == k)?.Shown).Where(n => n is not null).ToList();
            var detail = (p.Policies.Count == 1 ? Tr.T("1 policy") : Tr.F($"{p.Policies.Count} policies")) + (routers.Count > 0 ? Tr.T(", runs on ") + string.Join(", ", routers) : "");
            if (p.From is { } from) detail = Tr.F($"From \u201c{c.RouterName(from.Router)}\u201d") + " · " + detail;
            var title = p.Name + (tags.Count > 0 ? "  ·  " + string.Join(", ", tags) : "");
            var glyph = running?.Id == p.Id ? "" : "";
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(glyph, 20), Ui.Label(title, detail)),
                Ui.Across(8, Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => _ = Edit(id)), Editors.Remove(() => _ = Remove(id))))));
        }
    }

    private async Task Remove(int id)
    {
        if (Model.Config.Profiles.Find(p => p.Id == id) is not { } p) return;
        if (p.From is not { } from)
        {
            await Report(await Model.Save(cfg => cfg.RemoveProfile(id)));
            return;
        }
        // Its policies go too, and the router is not followed any more.
        if (!await Ui.Confirm(Root, Tr.F($"Delete the profile \u201c{p.Name}\u201d?"),
            Tr.F($"The router \u201c{Model.Config.RouterName(from.Router)}\u201d is then not followed any more, and its policies go with the profile."), Tr.T("Delete"))) return;
        await Report(await Model.StopFollowing(from.Router, remove: true));
    }

    /// A profile: name, default, the routers that switch to it and its policies.
    private async Task Edit(int? id)
    {
        var c = Model.Config;
        var p = id is null ? new Profile { Id = c.NextProfileId() } : c.Copy().Profiles.FirstOrDefault(x => x.Id == id);
        if (p is null) return;
        // Null: the settings go by exits already.
        List<string>? had = c.UseExits == true || id is null ? null : [.. p.Routers ?? []];
        // A deleted policy may still be on its list.
        var changed = id is null ? null : Model.Watch(x => x.Profiles.Find(y => y.Id == id) is { } y
            ? new { y.Name, y.Routers, on = y.Policies.Where(n => x.Policies.Any(z => z.Id == n)), y.Exits, first = x.DefaultProfile == id } : null);
        var name = new TextBox { Header = Tr.T("Name"), Text = p.Name, PlaceholderText = Tr.T("Home, Travel, Work…") };
        var isDefault = new CheckBox { Content = Tr.T("Default profile: runs where no other is linked or chosen"), IsChecked = c.DefaultProfile == p.Id || (id is null && c.Profiles.Count == 0) };
        var problem = Editors.Problem();
        var form = Ui.Stack(12, problem, name, isDefault);

        form.Children.Add(Ui.Heading(Tr.T("Switch to it on these routers")));
        var routerBoxes = new List<(string key, CheckBox box)>();
        if (c.Routers.Count == 0) form.Children.Add(Ui.Note(Tr.F($"No saved routers yet. Save a router on the {Model.PageName(Model.Computer is null ? Tr.T("Devices") : Tr.T("Routers"))} to switch to this profile on its network.")));
        foreach (var r in c.Routers)
        {
            var other = c.Profiles.FirstOrDefault(x => x.Id != p.Id && x.Routers?.Contains(r.Key) == true);
            var box = new CheckBox { Content = r.Shown, IsChecked = p.Routers?.Contains(r.Key) == true };
            routerBoxes.Add((r.Key, box));
            form.Children.Add(other is null ? box : Ui.Stack(0, box, Ui.Note(Tr.F($"Now linked to {other.Name}: ticking moves it here."))));
        }

        form.Children.Add(Ui.Heading(Tr.T("Policies")));
        if (c.Policies.Count == 0) form.Children.Add(Ui.Note(Tr.T("No policies yet.")));
        for (var i = 0; i < c.Policies.Count; i++)
        {
            var pol = c.Policies[i];
            var title = pol.Name.Length > 0 ? pol.Name : Tr.F($"Policy {pol.Id}");
            var pick = ExitEditor.WayPick(c, pol, p, title, exit => p.SetWay(exit, pol));
            pick.Width = 240;
            form.Children.Add(Ui.Row(new TextBlock { Text = $"{i + 1}.  {title}", TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center }, pick));
        }

        var dialog = Editors.Dialog(Root, id is null ? Tr.T("New profile") : Tr.T("Edit profile"), form);
        Editors.OnSave(dialog, problem, async () =>
        {
            var n = name.Text.Trim();
            if (n.Length == 0) return Tr.T("Give the profile a name.");
            if (Model.Config.Profiles.Any(x => (id is null || x.Id != p.Id) && string.Equals(x.Name, n, StringComparison.OrdinalIgnoreCase))) return Tr.F($"Another profile is called {n}.");
            if (changed?.Invoke() is { } elsewhere) return elsewhere;
            p.Name = n;
            // In the list's order, without those that are gone.
            p.Policies = [.. c.Policies.Select(x => x.Id).Where(p.Policies.Contains)];
            var linked = routerBoxes.Where(b => b.box.IsChecked == true).Select(b => b.key).ToList();
            p.Routers = null;
            return Saved.Behind(Model, Tr.F($"Saving the profile \u201c{n}\u201d"), Model.Save(cfg =>
            {
                // The number may have been taken meanwhile, by another app.
                if (id is null) p.Id = cfg.NextProfileId();
                var at = cfg.Profiles.FindIndex(x => x.Id == p.Id);
                // A copy: saving settles its exits (SettleExits).
                var put = Json.Read<Profile>(Json.Write(p));
                var gone = had is null ? [] : cfg.TakeMade(put, had);
                if (at >= 0) cfg.Profiles[at] = put;
                else cfg.Profiles.Add(put);
                // p comes in with no routers: tick by tick, each linked
                // router moves here from whichever profile had it.
                foreach (var key in linked.Except(gone)) cfg.LinkRouter(key, p.Id);
                if (isDefault.IsChecked == true) cfg.DefaultProfile = p.Id;
                else if (cfg.DefaultProfile == p.Id) cfg.DefaultProfile = null;
            }));
        });
        // A followed one goes with its policies: its row asks first.
        if (id is not null && p.From is null)
        {
            dialog.SecondaryButtonText = Tr.T("Delete");
            Editors.OnSecond(dialog, problem, () => Saved.Behind(Model, Tr.F($"Deleting the profile \u201c{p.Name}\u201d"), Model.Save(cfg => cfg.RemoveProfile(p.Id))));
        }
        await Ui.InTurn(dialog);
        Rebuild();
    }

    private async Task Report(string? problem)
    {
        // Undone with a refused change before it: that one's message already said so.
        if (problem is not null && problem != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Model.NotSaved, problem);
        Rebuild();
    }
}
