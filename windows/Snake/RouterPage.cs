using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The saved routers of a computer this one manages. This computer's own
/// are on the Devices page.
public sealed class RouterPage : LivePage
{
    private readonly RouterParts parts;

    public RouterPage(AppModel model) : base(model) => parts = new(model, Rebuild);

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
        if (what[0] == "router" && Model.Config.Routers.Count > 0) _ = parts.Edit(Model.Config.Routers[0].Key, isNew: false);
        if (what[0].StartsWith("follow") && Model.Config.Routers.Count > 0) _ = FollowDialog.Show(Model, Root, Model.Config.Routers[0].Key);
        if (what[0] == "copy") _ = parts.Copy();
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title(Titled(Tr.T("Routers"))));
        if (HelperProblem(page)) return;
        var c = Model.Config;
        if (parts.LookFor(page)) return;
        var home = Model.Status?.Home ?? new HomeStatus();
        parts.Here(page);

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
            var exits = c.ExitsByRouter(key).Select(e => e.Name).ToList();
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
                Ui.Across(8, follow, Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => _ = parts.Edit(key, isNew: false)), Editors.Remove(() => _ = parts.Forget(key)))));
            saved.Add((card, r));
            page.Children.Add(card);
        }
        page.Children.Add(noResults);
        if (c.Routers.Count > 0)
            page.Children.Add(Ui.Note(Model.Status?.Knows("follow_router") == false ? FollowDialog.Older
                : Tr.F($"{Model.HereFirst} can use the policies of a router as a profile of its own, also away from the router. When they change on the router, they change here too.")));
        Filter();

        parts.Offers(page);
    }
}
