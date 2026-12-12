using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Connected mode: working together with a snake router at home.
public sealed class RouterPage(AppModel model) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, Model.Config.Mode, Model.Config.Router, Model.Status?.Home });

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title("Router"));
        if (HelperProblem(page)) return;
        var connected = Model.Config.Mode == Mode.Connected;
        var toggle = new ToggleSwitch { IsOn = connected, OnContent = "On", OffContent = "Off" };
        toggle.Toggled += async (_, _) =>
        {
            if (toggle.IsOn == (Model.Config.Mode == Mode.Connected)) return;
            var on = toggle.IsOn;
            await Report(await Model.Save(c => c.Mode = on ? Mode.Connected : Mode.Isolated));
        };
        page.Children.Add(Ui.Card(Ui.Row(Ui.Label("Work with my snake router",
            "At home the router carries the traffic and this computer only tells it which of the router's policies a connection follows. " +
            "Away from home this computer uses its own tunnels. The router never gives its tunnel keys to this computer."), toggle)));
        if (!connected) return;

        var home = Model.Status?.Home ?? new HomeStatus();
        var (glyph, title) = home.State switch
        {
            HomeStatus.Home => (Ui.Glyph.Completed, "At home"),
            HomeStatus.Found => (Ui.Glyph.Link, "A snake router is on this network"),
            _ => (Ui.Glyph.Globe, "Away from home"),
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
        var card = Ui.Card(Ui.Across(12, Ui.Icon(glyph, 28), lines));
        var actions = Ui.Across(8, Ui.Button("Look again", Ui.Glyph.Refresh, () => _ = Model.CheckHome()));
        if (home.State == HomeStatus.Found && home.Key is not null)
        {
            ((StackPanel)card.Child).Children.Add(Ui.Note("Compare the fingerprint with the one the router's own page shows (policy editor, \"Offer to the snake app on devices\"). " +
                "If they match, this is your router."));
            actions.Children.Insert(0, Ui.Button("Use this router as home", null, () => _ = Pair(home.Key), accent: true));
        }
        if (Model.Config.Router is not null && !string.IsNullOrEmpty(Model.Config.Router.Key))
            actions.Children.Add(Ui.Button("Forget the saved router", null, () => _ = Forget()));
        ((StackPanel)card.Child).Children.Add(actions);
        page.Children.Add(card);

        if (home.Missing.Count > 0)
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, "The router does not offer some policies any more",
                string.Join(", ", home.Missing) + ". Connections of your policies that use them follow the kill switch."));
        if (home.Policies.Count > 0)
        {
            page.Children.Add(Ui.Heading("Policies the router offers"));
            page.Children.Add(Ui.Note("Choose one in a policy of this computer (Policies, \"At home, use the router's\")."));
            foreach (var p in home.Policies)
                page.Children.Add(Ui.Card(Ui.Row(Ui.Label(p.Name, "Through " + string.Join(", then ", p.Tunnels)),
                    Ui.Note(p.Restricted == true ? "Only for chosen devices" : ""))));
        }
    }

    private async Task Pair(string key) => await Report(await Model.Save(c => c.Router = new RouterLink { Key = key, Port = c.Router?.Port }));

    private async Task Forget()
    {
        if (!await Ui.Confirm(XamlRoot, "Forget the saved router?", "This computer then treats every network as away from home until you choose a router again.", "Forget")) return;
        await Report(await Model.Save(c => c.Router = null));
    }

    private async Task Report(string? problem)
    {
        if (problem is not null) await Ui.Tell(XamlRoot, "Not saved", problem);
        await Model.CheckHome();
        Rebuild();
    }
}
