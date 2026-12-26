using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Saved snake routers: recognising them on a network, the exits that
/// go through one, the tunnel that reaches it from elsewhere, and
/// copying a router's policies.
public sealed class RouterPage(AppModel model) : LivePage(model)
{
    protected override string Key() => Json.Write(new
    {
        Model.Problem, Model.Config.Routers, Model.Config.Exits, Model.Config.WatchesRouters, Model.Status?.Home, Model.Status?.Stopped, f = Model.Status?.Follows.Select(f => new { f.Router, f.Text }).ToList(), knows = Model.Status?.Knows("follow_router"),
        t = Model.Config.Tunnels.Select(t => new { t.Id, t.Label }).ToList(),
    });

    // Kept across builds, each of which makes new controls.
    private TextBox search = new();
    private readonly List<(UIElement card, RouterLink router)> saved = [];
    private TextBlock noResults = new();

    /// The search only hides routers: the page is not built again while typing.
    private void Filter()
    {
        var shown = 0;
        foreach (var (card, router) in saved)
        {
            // With one router there is no search field.
            var on = saved.Count < 2 || router.Matches(search.Text);
            card.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            if (on) shown++;
        }
        noResults.Text = Tr.F($"No saved router matches \u201c{search.Text.Trim()}\u201d.");
        noResults.Visibility = shown == 0 && saved.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    /// router (the first saved router's sheet), follow (follow-on, follow-waiting: DemoFollow.cs), copy.
    protected override void Open(string[] what)
    {
        if (what[0] == "router" && Model.Config.Routers.Count > 0) _ = EditRouter(Model.Config.Routers[0].Key, isNew: false);
        if (what[0].StartsWith("follow") && Model.Config.Routers.Count > 0) _ = FollowDialog.Show(Model, Root, Model.Config.Routers[0].Key);
        if (what[0] == "copy") _ = Copy();
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title(Titled(Tr.T("Routers"))));
        if (HelperProblem(page)) return;
        var c = Model.Config;
        if (!c.WatchesRouters && c.UseExits != true)
        {
            // Without exits, looking for a router would change where the
            // policies go at home.
            page.Children.Add(Ui.Card(ExitEditor.Note(Model, Report)));
            return;
        }
        if (!c.WatchesRouters)
        {
            var look = Ui.Button(Tr.T("Look for a router"), null, () => { }, accent: true);
            look.Click += async (_, _) => await Report(await Model.Save(cfg => cfg.Mode = Mode.Connected));
            page.Children.Add(Ui.Card(Ui.Stack(12, Ui.Note(Tr.T("On the network of a router with Snake, save it here. Policies can then go through it, also from elsewhere.")), look)));
            return;
        }

        var home = Model.Status?.Home ?? new HomeStatus();
        if (Model.Status?.Stopped == true)
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("Routing is stopped"), Tr.T("Start routing on the Overview page to look for routers.")));
        else
        {
            var (glyph, title) = home.State switch
            {
                HomeStatus.Home => (Ui.Glyph.Completed, Tr.F($"At {(string.IsNullOrEmpty(home.Name) ? Tr.T("a saved router") : home.Name)}")),
                HomeStatus.Found => (Ui.Glyph.Link, Tr.T("A Snake router is on this network")),
                _ => (Ui.Glyph.Globe, Tr.T("Away from saved routers")),
            };
            var lines = Ui.Stack(2, Ui.Big(title));
            if (home.Router is not null) lines.Children.Add(Ui.Note(Tr.F($"Router {home.Router}, Snake {home.Version}")));
            if (home.Fingerprint is not null) lines.Children.Add(Ui.Note(Tr.F($"Key fingerprint: {home.Fingerprint}")));
            if (home.State == HomeStatus.Home)
                lines.Children.Add(Ui.Note(home.Marking switch
                {
                    "tag" => Tr.T("Connections are marked with a tag on their packets."),
                    "register" => Tr.F($"{Model.HereFirst} tells the router about each connection."),
                    _ => Tr.T("The router cannot be told about connections from here."),
                }));
            if (home.State is HomeStatus.Away or HomeStatus.Off && !string.IsNullOrEmpty(home.Error)) lines.Children.Add(Ui.Note(Format.Sentence(home.Error!)));
            var card = Ui.Card(Ui.Lead(Ui.Icon(glyph, 28), lines));
            var actions = Ui.Across(8, Ui.Button(Tr.T("Look again"), Ui.Glyph.Refresh, () => _ = Model.CheckHome()));
            if (home.State == HomeStatus.Found && home.Key is not null)
            {
                ((StackPanel)card.Child).Children.Add(Ui.Note(Tr.T("Compare the fingerprint with the one the router's own page shows (policy editor, \"Offer to the Snake App on devices\"). If they match, this is your router.")));
                actions.Children.Insert(0, Ui.Button(Tr.T("Save this router…"), null, () => _ = EditRouter(home.Key, isNew: true), accent: true));
            }
            if (home.State == HomeStatus.Home && home.Key is not null)
                actions.Children.Add(Ui.Button(Tr.T("Copy its policies…"), null, () => _ = Copy()));
            ((StackPanel)card.Child).Children.Add(actions);
            page.Children.Add(card);
            if (home.Missing.Count > 0)
                page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("The router does not offer some policies any more"),
                    string.Join(", ", home.Missing) + Tr.T(". Exits that name these go by their kill switch here.")));
        }

        if (home.State == HomeStatus.Home) page.Children.Add(Ui.Note(Tr.T("This router is saved. Exits that go through it use it directly here.")));
        else if (home.State == HomeStatus.Away && c.Routers.Count > 0) page.Children.Add(Ui.Note(Tr.T("Exits that go through a saved router reach it through the tunnel to it.")));

        var typing = search.FocusState != FocusState.Unfocused;
        search = new TextBox { PlaceholderText = Tr.T("Search"), Width = 280, IsSpellCheckEnabled = false, Text = search.Text };
        search.TextChanged += (_, _) => Filter();
        if (typing)
        {
            var box = search;
            box.Loaded += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectionStart = box.Text.Length; };
        }
        saved.Clear();
        noResults = Ui.Note("");
        page.Children.Add(c.Routers.Count < 2 ? Ui.Heading(Tr.T("Saved routers")) : Ui.Row(Ui.Heading(Tr.T("Saved routers")), search));
        if (c.Routers.Count == 0)
            page.Children.Add(Ui.Card(Ui.Text(Tr.T("No saved routers yet.")), Ui.Note(Tr.F($"Connect {Model.Here} to your Snake router's network; the router then shows here and can be saved."))));
        foreach (var r in c.Routers)
        {
            var key = r.Key;
            var here = home.State == HomeStatus.Home && home.Key == key;
            var exits = Through(c, key).Select(e => e.Name).ToList();
            var says = new List<string>();
            if (!string.IsNullOrEmpty(r.Group)) says.Add(Tr.F($"Group {r.Group}"));
            says.Add(exits.Count == 0 ? Tr.T("no exit goes through it") : Tr.F($"exits: {string.Join(", ", exits)}"));
            var tunnel = c.Tunnels.FirstOrDefault(t => t.Id == r.Tunnel)?.Label;
            says.Add(tunnel is null ? Tr.T("no tunnel to it") : Tr.F($"reached through the tunnel {tunnel}"));
            if (r.Tags.Count > 0) says.Add(Tr.F($"tags {string.Join(", ", r.Tags)}"));
            var followed = Model.Status?.FollowOf(key);
            var follow = Ui.Button(followed is null ? Tr.T("Follow this router") : Tr.T("Its policies"), null, () => _ = FollowDialog.Show(Model, Root, key));
            var card = Ui.Card(Ui.Row(
                Ui.Lead(Ui.Icon(here ? Ui.Glyph.Completed : Ui.Glyph.Network, 20), Ui.Label(r.Shown + (here ? Tr.T("  (here now)") : ""), string.Join(", ", says) + ".", more: followed?.Text)),
                Ui.Across(8, follow, Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => _ = EditRouter(key, isNew: false)), Editors.Remove(() => _ = Forget(key)))));
            saved.Add((card, r));
            page.Children.Add(card);
        }
        page.Children.Add(noResults);
        if (c.Routers.Count > 0)
            page.Children.Add(Ui.Note(Model.Status?.Knows("follow_router") == false ? FollowDialog.Older
                : Tr.F($"{Model.HereFirst} can use the policies of a router as a profile of its own, also away from the router. When they change on the router, they change here too.")));
        Filter();

        if (home.State == HomeStatus.Home && home.Policies.Count > 0)
        {
            page.Children.Add(Ui.Heading(Tr.T("Policies this router offers")));
            page.Children.Add(Ui.Note(Tr.T("Choose one of these in an exit that goes through this router. The policies with that exit then follow it.")));
            foreach (var p in home.Policies)
            {
                var used = Through(c, home.Key).Where(e => e.RouterPolicy == p.Name).Select(e => e.Name).ToList();
                page.Children.Add(Ui.Card(Ui.Row(Ui.Label(p.Name, Tr.F($"Through {string.Join(Tr.T(", then "), p.Tunnels)}"), more: used.Count == 0 ? Tr.T("No exit follows it") : Tr.T("Used by ") + string.Join(", ", used)),
                    Ui.Note(p.Restricted == true ? Tr.T("Only for chosen devices") : ""))));
            }
        }
    }

    private static IEnumerable<Exit> Through(ClientConfig c, string? router) => c.Exits.Where(e => e.Kind == ExitKind.Router && e.Router == router);

    /// A router's sheet: its name and group, the tunnel that reaches it
    /// from elsewhere, and the exits that go through it.
    private async Task EditRouter(string key, bool isNew)
    {
        var c = Model.Config;
        var r = c.Copy().Routers.FirstOrDefault(x => x.Key == key) ?? new RouterLink { Key = key };
        var changed = Model.Watch(x => x.Routers.Find(y => y.Key == key));
        var home = Model.Status?.Home;
        var name = new TextBox { Header = Tr.T("Name"), Text = r.Name ?? "", PlaceholderText = Tr.T("Home, Office, Parents…") };
        var (group, readGroup) = Editors.Named(Tr.T("Group (a label only)"), c.Routers.Select(x => x.Group ?? "").Where(g => g.Length > 0).Distinct().ToList(), r.Group, Tr.T("New group…"));
        var tags = new TextBox { Header = Tr.T("Tags"), Text = string.Join(", ", r.Tags) };
        var tunnel = new ComboBox { Header = Tr.T("Tunnel that reaches this router"), HorizontalAlignment = HorizontalAlignment.Stretch };
        tunnel.Items.Add(Tr.T("None"));
        foreach (var t in c.Tunnels) tunnel.Items.Add(t.Label);
        tunnel.SelectedIndex = c.Tunnels.FindIndex(t => t.Id == r.Tunnel) + 1;
        var form = Ui.Stack(12, name, group, tags, Ui.Note(Tr.T("With commas between them. The group and tags are labels: they change no routing.")), tunnel,
            Ui.Note(Tr.F($"A tunnel of {Model.Here} that ends at this router, such as its Snakey server. Away from the router's network, exits that go through the router reach it this way.")));
        var problem = Editors.Problem();
        form.Children.Insert(0, problem);
        if (!isNew)
        {
            var exits = Through(c, key).ToList();
            form.Children.Add(Ui.Heading(Tr.T("Exits through this router")));
            if (exits.Count == 0) form.Children.Add(Ui.Note(Tr.T("No exit goes through it yet. Choose this router in a policy, or add an exit for it.")));
            foreach (var e in exits) form.Children.Add(ExitEditor.Label(Model, e));
        }
        var dialog = Editors.Dialog(Root, isNew ? Tr.T("Save this router") : Tr.T("Edit router"), form);
        Editors.OnSave(dialog, problem, async () =>
        {
            if (readGroup() is not { } inGroup) return Tr.T("Give the group a name.");
            r.Name = name.Text.Trim().Length > 0 ? name.Text.Trim() : null;
            r.Group = inGroup.Length > 0 ? inGroup : null;
            r.Tags = RouterLink.TagsOf(tags.Text);
            r.Tunnel = tunnel.SelectedIndex > 0 ? c.Tunnels[tunnel.SelectedIndex - 1].Id : null;
            if (home?.Key == key && home.Policies.Count > 0) r.Offered = home.Policies.Select(x => x.Name).ToList();
            if (changed() is { } elsewhere) return elsewhere;
            return Saved.Behind(Model, Tr.T("Saving the router"), SaveThenLook(cfg =>
            {
                var at = cfg.Routers.FindIndex(x => x.Key == key);
                if (at >= 0) cfg.Routers[at] = r;
                else cfg.Routers.Add(r);
            }));
        });
        await Ui.InTurn(dialog);
        Rebuild();
    }

    /// Saves, then asks where this computer is: a saved router can change it.
    private async Task<string?> SaveThenLook(Action<ClientConfig> change)
    {
        var said = await Model.Save(change);
        if (said is null) await Model.CheckHome();
        return said;
    }

    /// Copies the rules of this router's policies into policies of this
    /// computer. Tunnels are matched by name; keys never leave the router.
    private async Task Copy()
    {
        RouterCopies? copies;
        try
        {
            copies = await Model.Helper.CopiesAsync();
        }
        catch (Exception e)
        {
            await Ui.Tell(Root, Tr.T("The router's policies could not be read"), Format.Sentence(e.Message) + Tr.T("\n\nThe router needs a Snake version that lets devices copy its policies."));
            return;
        }
        if (copies.Enter > 0) copies = await EnterIcons(copies.Enter);
        if (copies is null) return;
        if (copies.Policies.Count == 0)
        {
            await Ui.Tell(Root, Tr.T("Nothing to copy"), Tr.T("This router has no policies a device may copy."));
            return;
        }
        var boxes = copies.Policies.Select(p =>
        {
            var n = p.Domains.Count + p.Asns.Count + p.Cidrs.Count;
            return (p.Name, box: new CheckBox { Content = Tr.F($"{p.Name}  ({(n == 1 ? Tr.T("1 rule") : Tr.F($"{n} rules"))}, through {(p.Tunnels.Count == 0 ? Tr.T("no tunnel") : string.Join(Tr.T(", then "), p.Tunnels))})"), IsChecked = true });
        }).ToList();
        var problem = Editors.Problem();
        var form = Ui.Stack(8, problem,
            Ui.Note(Tr.F($"Each copy becomes a policy of {Model.Here} with the same rules, in a folder named after the router. A copy uses the tunnel of {Model.Here} with the same name; without one it goes via the router when the router has a tunnel set, else it is saved turned off for you to finish. Rules for devices and the router's keys are not copied.")));
        foreach (var b in boxes) form.Children.Add(b.box);
        var dialog = Editors.Dialog(Root, Tr.F($"Copy policies from {copies.Router}"), form);
        dialog.PrimaryButtonText = Tr.T("Copy");
        Editors.OnSave(dialog, problem, async () =>
        {
            var names = boxes.Where(b => b.box.IsChecked == true).Select(b => b.Name).ToList();
            if (names.Count == 0) return Tr.T("Tick at least one policy.");
            List<Policy> made;
            try
            {
                made = await Model.Helper.CopyAsync(names, copies.Id);
            }
            catch (Exception e)
            {
                return Format.Sentence(e.Message);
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
        await Ui.InTurn(dialog);
        Rebuild();
    }

    /// Asks for the icons the router's page shows and gives the policies
    /// the router then names; null when the person cancels.
    private async Task<RouterCopies?> EnterIcons(int count)
    {
        var entry = new PairEntry(count);
        RouterCopies? got = null;
        var sending = false;
        using var closing = new CancellationTokenSource();
        var problem = Editors.Problem();
        problem.Title = Tr.T("Not copied");
        var asking = Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.T("Asking the router…")));
        IconPad? pad = null;
        var body = Ui.Stack(12);
        var dialog = Editors.Dialog(Root, Tr.T("Copy policies"), body);
        dialog.PrimaryButtonText = Tr.T("Continue");
        dialog.SecondaryButtonText = Tr.T("Undo");

        void Show()
        {
            pad!.Show(entry);
            pad.Keys.Visibility = sending ? Visibility.Collapsed : Visibility.Visible;
            asking.Visibility = sending ? Visibility.Visible : Visibility.Collapsed;
            dialog.IsPrimaryButtonEnabled = !sending && entry.IsFull;
            dialog.IsSecondaryButtonEnabled = !sending && entry.Numbers.Count > 0;
        }

        async Task Send()
        {
            sending = true;
            problem.IsOpen = false;
            Show();
            string? said = null;
            try
            {
                var c = await Model.Helper.CopiesAsync(entry.Numbers, closing.Token);
                if (closing.IsCancellationRequested) return;
                if (c.Enter == 0)
                {
                    got = c;
                    dialog.Hide();
                    return;
                }
                said = c.Problem;
                entry = new PairEntry(c.Enter);
            }
            catch (Exception e)
            {
                // The icons stay: they may be sent again when the answer got lost.
                if (closing.IsCancellationRequested) return;
                said = e.Message;
            }
            sending = false;
            problem.Message = Format.Sentence(said ?? "");
            problem.IsOpen = said is not null;
            Show();
        }

        pad = new IconPad(n =>
        {
            entry.Add(n);
            Show();
        });
        body.Children.Add(problem);
        body.Children.Add(Ui.Note(Tr.F($"Press the {count} icons the router shows, in the same order. The same icon can come more than once. To see them, open Policies on the router's Snake page and press \u201cLet a device copy\u201d.")));
        body.Children.Add(pad.Slots);
        body.Children.Add(asking);
        body.Children.Add(pad.Keys);
        dialog.PrimaryButtonClick += (sender, args) =>
        {
            // The dialog stays open until the router has answered.
            args.Cancel = true;
            if (!sending && entry.IsFull) _ = Send();
        };
        dialog.SecondaryButtonClick += (sender, args) =>
        {
            args.Cancel = true;
            if (sending) return;
            entry.Undo();
            Show();
        };
        dialog.Closed += (_, _) => closing.Cancel();
        Show();
        await Ui.InTurn(dialog);
        return got;
    }

    private async Task Forget(string key)
    {
        var c = Model.Config;
        var through = Through(c, key).Select(e => e.Name).ToList();
        var own = c.UseExits == true ? [] : c.Policies.Where(p => p.Action == Words.Via && p.Via == key).Select(p => p.Name).ToList();
        var message = Tr.T("Nothing goes through it any more, until you save it again.") +
            (through.Count > 0 ? Tr.F($" These exits go through it: {string.Join(", ", through)}. Each then uses its own tunnels. The policies of one without any go out directly, or are blocked if they may not leave without a tunnel.") : "") +
            (own.Count > 0 ? Tr.F($" These policies go via it: {string.Join(", ", own)}. Each changes to its own tunnels. One without any then goes out directly, or is blocked if it may not leave without a tunnel.") : "") +
            (Model.Status?.FollowOf(key) is not null ? Tr.T(" The policies followed from it stay, as your own.") : "");
        if (!await Ui.Confirm(Root, Tr.F($"Forget {c.RouterName(key)}?"), message, Tr.T("Forget"))) return;
        await Report(await Model.Save(cfg => cfg.ForgetRouter(key)));
    }

    private async Task Report(string? problem)
    {
        // Undone with a refused change before it: that one's message already said so.
        if (problem is not null && problem != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Model.NotSaved, problem);
        await Model.CheckHome();
        Rebuild();
    }
}
