using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Profiles: named sets of the shared policies. One runs at a time:
/// the one picked by hand, else the one linked to the saved router of
/// this network, else the default. With no profiles every policy runs.
public sealed class ProfilesPage(AppModel model) : LivePage(model)
{
    protected override string Key() => Json.Write(new
    {
        Model.Problem, Model.Config.Profiles, Model.Config.DefaultProfile, Model.Config.ProfilePick, Model.Status?.Profile,
        r = Model.Config.Routers.Select(r => new { r.Key, r.Name }).ToList(),
        p = Model.Config.Policies.Select(p => new { p.Id, p.Name }).ToList(),
    });

    /// For screenshots (SNAKE_OPEN): profile:<id>, new.
    protected override void Open(string[] what)
    {
        if (what[0] == "profile" && what.Length > 1 && int.TryParse(what[1], out var id)) _ = Edit(id);
        if (what[0] == "new") _ = Edit(null);
    }

    private static string Why(string why) => why switch
    {
        ProfileStatus.Picked => "chosen by hand",
        ProfileStatus.Router => "linked to this network's router",
        ProfileStatus.Default => "the default",
        _ => why,
    };

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Title("Profiles"), Ui.Button("New profile", Ui.Glyph.Add, () => _ = Edit(null), accent: true)));
        if (HelperProblem(page)) return;
        page.Children.Add(Ui.Note("A profile is a set of your policies; one policy can be in several. One profile runs at a time: the one you choose here, " +
            "else the one linked to the saved router of the network you are on, else the default. Without profiles every policy runs."));
        var c = Model.Config;
        var running = Model.Status?.Profile;
        page.Children.Add(Ui.Card(Ui.Label("Running now",
            running is null ? (c.Profiles.Count == 0 ? "Every policy (no profiles yet)" : "Every policy (no profile chosen, linked or default)") : $"{running.Name}, {Why(running.Why)}")));
        if (c.Profiles.Count == 0) return;

        var pick = new ComboBox { Header = "Choose profile", HorizontalAlignment = HorizontalAlignment.Stretch };
        pick.Items.Add("Automatically (linked router, else the default)");
        foreach (var p in c.Profiles) pick.Items.Add(p.Name);
        pick.SelectedIndex = c.Profiles.FindIndex(p => p.Id == c.ProfilePick) + 1;
        pick.SelectionChanged += async (_, _) =>
        {
            int? want = pick.SelectedIndex > 0 ? c.Profiles[pick.SelectedIndex - 1].Id : null;
            if (want == Model.Config.ProfilePick) return;
            await Report(await Model.Save(cfg => cfg.ProfilePick = want));
        };
        var def = new ComboBox { Header = "Default profile", HorizontalAlignment = HorizontalAlignment.Stretch };
        def.Items.Add("None: every policy runs where no profile is linked");
        foreach (var p in c.Profiles) def.Items.Add(p.Name);
        def.SelectedIndex = c.Profiles.FindIndex(p => p.Id == c.DefaultProfile) + 1;
        def.SelectionChanged += async (_, _) =>
        {
            int? want = def.SelectedIndex > 0 ? c.Profiles[def.SelectedIndex - 1].Id : null;
            if (want == Model.Config.DefaultProfile) return;
            await Report(await Model.Save(cfg => cfg.DefaultProfile = want));
        };
        page.Children.Add(Ui.Card(Ui.Stack(12, pick, def)));

        foreach (var p in c.Profiles)
        {
            var id = p.Id;
            var tags = new List<string>();
            if (running?.Id == p.Id) tags.Add("Running");
            if (c.DefaultProfile == p.Id) tags.Add("Default");
            var routers = (p.Routers ?? []).Select(k => c.Routers.FirstOrDefault(r => r.Key == k)?.Shown).Where(n => n is not null).ToList();
            var detail = $"{p.Policies.Count} {(p.Policies.Count == 1 ? "policy" : "policies")}" + (routers.Count > 0 ? ", runs on " + string.Join(", ", routers) : "");
            var title = p.Name + (tags.Count > 0 ? "  ·  " + string.Join(", ", tags) : "");
            var glyph = running?.Id == p.Id ? "" : "";
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(glyph, 20), Ui.Label(title, detail)),
                Ui.Across(8, Ui.Button("Edit", Ui.Glyph.Edit, () => _ = Edit(id)), Editors.Remove(() => _ = Remove(id))))));
        }
    }

    private async Task Remove(int id)
    {
        await Report(await Model.Save(cfg => cfg.RemoveProfile(id)));
    }

    /// A profile: name, default, the routers that switch to it and its policies.
    /// What a profile editor held when its save was refused ("Edit again"):
    /// Profile.Routers holds the ticked routers.
    private sealed record ProfileDraft(Profile Profile, bool IsNew, bool IsDefault);

    private async Task Edit(int? id, ProfileDraft? draft = null)
    {
        var c = Model.Config;
        // Edit again: what was typed, not what the helper has.
        var p = draft is not null ? Json.Read<Profile>(Json.Write(draft.Profile))
            : id is null ? new Profile { Id = c.NextProfileId() } : c.Copy().Profiles.FirstOrDefault(x => x.Id == id);
        if (p is null) return;
        var name = new TextBox { Header = "Name", Text = p.Name, PlaceholderText = "Home, Travel, Work…" };
        var isDefault = new CheckBox { Content = "Default profile: runs where no other is linked or chosen",
            IsChecked = draft?.IsDefault ?? (c.DefaultProfile == p.Id || (id is null && c.Profiles.Count == 0)) };
        var problem = Editors.Problem();
        var form = Ui.Stack(12, problem, name, isDefault);

        form.Children.Add(Ui.Heading("Switch to it on these routers"));
        var routerBoxes = new List<(string key, CheckBox box)>();
        if (c.Routers.Count == 0) form.Children.Add(Ui.Note("No saved routers yet: save one on the Routers page."));
        foreach (var r in c.Routers)
        {
            var other = c.Profiles.FirstOrDefault(x => x.Id != p.Id && x.Routers?.Contains(r.Key) == true);
            var box = new CheckBox { Content = r.Shown, IsChecked = p.Routers?.Contains(r.Key) == true };
            routerBoxes.Add((r.Key, box));
            form.Children.Add(other is null ? box : Ui.Stack(0, box, Ui.Note($"Now linked to {other.Name}: ticking moves it here.")));
        }

        form.Children.Add(Ui.Heading("Policies"));
        var policyBoxes = new List<(int id, CheckBox box)>();
        if (c.Policies.Count == 0) form.Children.Add(Ui.Note("No policies yet."));
        for (var i = 0; i < c.Policies.Count; i++)
        {
            var pol = c.Policies[i];
            var also = c.Profiles.Where(x => x.Id != p.Id && x.Policies.Contains(pol.Id)).Select(x => x.Name).ToList();
            var box = new CheckBox { Content = $"{i + 1}.  {(pol.Name.Length > 0 ? pol.Name : $"Policy {pol.Id}")}", IsChecked = p.Policies.Contains(pol.Id) };
            policyBoxes.Add((pol.Id, box));
            form.Children.Add(also.Count == 0 ? box : Ui.Stack(0, box, Ui.Note("Also in " + string.Join(", ", also))));
        }

        var dialog = Editors.Dialog(XamlRoot, id is null ? "New profile" : "Edit profile", form);
        ProfileDraft? typed = null;
        Editors.OnSaveBehind(dialog, problem, id is null ? "Saving the new profile" : $"Saving the profile \u201c{p.Name}\u201d", async () =>
        {
            var n = name.Text.Trim();
            if (n.Length == 0) return "Give the profile a name.";
            if (c.Profiles.Any(x => x.Id != p.Id && string.Equals(x.Name, n, StringComparison.OrdinalIgnoreCase))) return $"Another profile is called {n}.";
            p.Name = n;
            p.Policies = policyBoxes.Where(b => b.box.IsChecked == true).Select(b => b.id).ToList();
            var linked = routerBoxes.Where(b => b.box.IsChecked == true).Select(b => b.key).ToList();
            p.Routers = null;
            var drafted = Json.Read<Profile>(Json.Write(p));
            drafted.Routers = linked;
            typed = new ProfileDraft(drafted, id is null, isDefault.IsChecked == true);
            return Saved.Behind(Model.Save(cfg =>
            {
                var at = cfg.Profiles.FindIndex(x => x.Id == p.Id);
                if (at >= 0) cfg.Profiles[at] = p;
                else cfg.Profiles.Add(p);
                // p comes in with no routers: tick by tick, each linked
                // router moves here from whichever profile had it.
                foreach (var key in linked) cfg.LinkRouter(key, p.Id);
                if (isDefault.IsChecked == true) cfg.DefaultProfile = p.Id;
                else if (cfg.DefaultProfile == p.Id) cfg.DefaultProfile = null;
            }));
        }, () => typed is { } d ? Edit(d.IsNew ? null : d.Profile.Id, d) : Task.CompletedTask);
        if (id is not null)
        {
            dialog.SecondaryButtonText = "Delete";
            dialog.SecondaryButtonClick += async (_, args) =>
            {
                var d = args.GetDeferral();
                var said = await Model.Save(cfg => cfg.RemoveProfile(p.Id));
                if (said is not null) { args.Cancel = true; problem.Message = said; problem.IsOpen = true; }
                d.Complete();
            };
        }
        await Ui.Show(dialog);
        Rebuild();
    }

    private async Task Report(string? problem)
    {
        if (problem is not null) await Ui.Tell(XamlRoot, "Could not save", problem);
        Rebuild();
    }
}
