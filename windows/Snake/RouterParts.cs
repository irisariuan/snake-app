using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// What the pages about routers have in common: the router of this
/// network, a router's sheet, and copying its policies. rebuild: draws the
/// page again after a change.
public sealed class RouterParts(AppModel model, Action rebuild)
{
    private static XamlRoot Root => MainWindow.Main.Content.XamlRoot;

    /// What these parts show of the state, for the page's Key.
    public object Key => new
    {
        model.Config.WatchesRouters, model.Config.UseExits, model.Status?.Home, model.Status?.Stopped, knows = model.Status?.Knows("exits"),
        f = model.Status?.Follows.Select(f => new { f.Router, f.Text }).ToList(), follows = model.Status?.Knows("follow_router"),
    };

    /// While this computer does not look for routers: how it starts to.
    /// False when it looks already.
    public bool LookFor(StackPanel page)
    {
        var c = model.Config;
        if (!c.WatchesRouters && c.UseExits != true)
        {
            // Without exits, looking for a router would change where the
            // policies go at home.
            page.Children.Add(Ui.Card(ExitEditor.Note(model, Report)));
            return true;
        }
        if (!c.WatchesRouters)
        {
            var look = Ui.Button(Tr.T("Look for a router"), null, () => { }, accent: true);
            look.Click += async (_, _) => await Report(await model.Save(cfg => cfg.Mode = Mode.Connected));
            page.Children.Add(Ui.Card(Ui.Stack(12, Ui.Note(Tr.T("On the network of a router with Snake, save it here. Policies can then go through it, also from elsewhere.")), look)));
            return true;
        }
        return false;
    }

    /// The router of this network, or that there is none.
    public void Here(StackPanel page)
    {
        var c = model.Config;
        var home = model.Status?.Home ?? new HomeStatus();
        if (model.Status?.Stopped == true)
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
                    "register" => Tr.F($"{model.HereFirst} tells the router about each connection."),
                    _ => Tr.T("The router cannot be told about connections from here."),
                }));
            if (home.State is HomeStatus.Away or HomeStatus.Off && !string.IsNullOrEmpty(home.Error)) lines.Children.Add(Ui.Note(Format.Sentence(home.Error!)));
            var card = Ui.Card(Ui.Lead(Ui.Icon(glyph, 28), lines));
            var actions = Ui.Across(8, Ui.Button(Tr.T("Look again"), Ui.Glyph.Refresh, () => _ = model.CheckHome()));
            if (home.State == HomeStatus.Found && home.Key is not null)
            {
                ((StackPanel)card.Child).Children.Add(Ui.Note(Tr.T("Compare the fingerprint with the one the router's own page shows (policy editor, \"Offer to the Snake App on devices\"). If they match, this is your router.")));
                actions.Children.Insert(0, Ui.Button(Tr.T("Save this router…"), null, () => _ = Edit(home.Key, isNew: true), accent: true));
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
    }

    /// The policies the router of this network offers.
    public void Offers(StackPanel page)
    {
        var c = model.Config;
        if (model.Status?.Home is not { } home) return;
        if (home.State == HomeStatus.Home && home.Policies.Count > 0)
        {
            page.Children.Add(Ui.Heading(Tr.T("Policies this router offers")));
            page.Children.Add(Ui.Note(Tr.T("Choose one of these in an exit that goes through this router. The policies with that exit then follow it.")));
            foreach (var p in home.Policies)
            {
                var used = c.ExitsByRouter(home.Key).Where(e => e.RouterPolicy == p.Name).Select(e => e.Name).ToList();
                page.Children.Add(Ui.Card(Ui.Row(Ui.Label(p.Name, Tr.F($"Through {string.Join(Tr.T(", then "), p.Tunnels)}"), more: used.Count == 0 ? Tr.T("No exit follows it") : Tr.T("Used by ") + string.Join(", ", used)),
                    Ui.Note(p.Restricted == true ? Tr.T("Only for chosen devices") : ""))));
            }
        }
    }

    /// A router's sheet: its name and group, the tunnel that reaches it
    /// from elsewhere, and the exits that go through it.
    public async Task Edit(string key, bool isNew)
    {
        var c = model.Config;
        var r = c.Copy().Routers.FirstOrDefault(x => x.Key == key) ?? new RouterLink { Key = key };
        var changed = model.Watch(x => x.Routers.Find(y => y.Key == key));
        var home = model.Status?.Home;
        var name = new TextBox { Header = Tr.T("Name"), Text = r.Name ?? "", PlaceholderText = Tr.T("Home, Office, Parents…") };
        var (group, readGroup) = Editors.Named(Tr.T("Group (a label only)"), c.Routers.Select(x => x.Group ?? "").Where(g => g.Length > 0).Distinct().ToList(), r.Group, Tr.T("New group…"));
        var tags = new TextBox { Header = Tr.T("Tags"), Text = string.Join(", ", r.Tags) };
        var tunnel = new ComboBox { Header = Tr.T("Tunnel that reaches this router"), HorizontalAlignment = HorizontalAlignment.Stretch };
        tunnel.Items.Add(Tr.T("None"));
        foreach (var t in c.Tunnels) tunnel.Items.Add(t.Label);
        tunnel.SelectedIndex = c.Tunnels.FindIndex(t => t.Id == r.Tunnel) + 1;
        var form = Ui.Stack(12, name, group, tags, Ui.Note(Tr.T("With commas between them. The group and tags are labels: they change no routing.")), tunnel,
            Ui.Note(Tr.F($"A tunnel of {model.Here} that ends at this router, such as its Snakey server. Away from the router's network, exits that go through the router reach it this way.")));
        var problem = Editors.Problem();
        form.Children.Insert(0, problem);
        if (!isNew)
        {
            var exits = c.ExitsByRouter(key).ToList();
            form.Children.Add(Ui.Heading(Tr.T("Exits through this router")));
            if (exits.Count == 0) form.Children.Add(Ui.Note(Tr.T("No exit goes through it yet. Choose this router in a policy, or add an exit for it.")));
            foreach (var e in exits) form.Children.Add(ExitEditor.Label(model, e));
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
            return Saved.Behind(model, Tr.T("Saving the router"), SaveThenLook(cfg =>
            {
                var at = cfg.Routers.FindIndex(x => x.Key == key);
                if (at >= 0) cfg.Routers[at] = r;
                else cfg.Routers.Add(r);
            }));
        });
        await Ui.InTurn(dialog);
        rebuild();
    }

    /// Saves, then asks where this computer is: a saved router can change it.
    private async Task<string?> SaveThenLook(Action<ClientConfig> change)
    {
        var said = await model.Save(change);
        if (said is null) await model.CheckHome();
        return said;
    }

    /// Copies the rules of this router's policies into policies of this
    /// computer. Tunnels are matched by name; keys never leave the router.
    public async Task Copy()
    {
        RouterCopies? copies;
        try
        {
            copies = await model.Helper.CopiesAsync();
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
            var n = (Hiss.Is(p.Domains) ? Hiss.PolicyCount(p.Domains) : p.Domains.Count) + p.Asns.Count + p.Cidrs.Count;
            return (p.Name, box: new CheckBox { Content = Tr.F($"{p.Name}  ({(n == 1 ? Tr.T("1 rule") : Tr.F($"{n} rules"))}, through {(p.Tunnels.Count == 0 ? Tr.T("no tunnel") : string.Join(Tr.T(", then "), p.Tunnels))})"), IsChecked = true });
        }).ToList();
        var problem = Editors.Problem();
        var form = Ui.Stack(8, problem,
            Ui.Note(Tr.F($"Each copy becomes a policy of {model.Here} with the same rules, in a folder named after the router. A copy uses the tunnel of {model.Here} with the same name; without one it goes via the router when the router has a tunnel set, else it is saved turned off for you to finish. Rules for devices and the router's keys are not copied.")));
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
                made = await model.Helper.CopyAsync(names, copies.Id);
            }
            catch (Exception e)
            {
                return Format.Sentence(e.Message);
            }
            return await model.Save(cfg =>
            {
                foreach (var p in made)
                {
                    cfg.Policies.Add(p);
                    if (!string.IsNullOrEmpty(p.Folder) && cfg.Folders.All(f => f.Name != p.Folder)) cfg.Folders.Add(new Folder { Name = p.Folder! });
                }
            });
        });
        await Ui.InTurn(dialog);
        rebuild();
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
                var c = await model.Helper.CopiesAsync(entry.Numbers, closing.Token);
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

    public async Task Forget(string key)
    {
        var c = model.Config;
        var message = c.WhatForgettingDoes(key, model.Status?.FollowOf(key) is not null);
        if (!await Ui.Confirm(Root, Tr.F($"Forget the router \u201c{c.RouterName(key)}\u201d?"), message, Tr.T("Forget"))) return;
        await Report(await model.Save(cfg => cfg.ForgetRouter(key)));
    }

    public async Task Report(string? problem)
    {
        // Undone with a refused change before it: that one's message already said so.
        if (problem is not null && problem != AppModel.UndoneWithEarlier) await Ui.Tell(Root, model.NotSaved, problem);
        await model.CheckHome();
        rebuild();
    }
}
