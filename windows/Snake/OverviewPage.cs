using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

public sealed class OverviewPage(AppModel model, Action<string> show) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, Model.Status, Model.UpdateNeeded, c = Model.Checking.ToList(), r = Model.Restarting.ToList(), n = Model.Config.Policies.Count, on = PoliciesOn });

    private int PoliciesOn => Model.Status is { } s ? Model.Config.Policies.Count(p => Model.Config.IsOn(p, Model.Config.ShownProfile(s))) : 0;

    /// What the page shows without the numbers and times, which change all
    /// the time: those are written into the texts that are there.
    private string Shape(HelperStatus s) => Json.Write(new
    {
        Model.UpdateNeeded, s.Stopped, paused = s.Paused?.Text(DateTimeOffset.Now), s.Trouble, s.RouterCarries, s.ModeText, s.Interface, s.Version, s.Unsupported, on = PoliciesOn,
        t = s.Tunnels.Select(t => new { t.Id, t.Label, t.ShortState, t.Healthy, t.Running, t.IsRestarting, t.SaysProtocol, t.Protocol, seen = t.LastHandshake is not null, health = Model.HealthText(t), down = t.Health?.Down }).ToList(),
        r = Model.Restarting.ToList(),
    });

    private string? shape;
    private readonly List<(TextBlock text, Func<HelperStatus, string?> now)> numbers = [];

    protected override bool Update()
    {
        if (Model.Problem is not null || Model.Status is not { } s || shape != Shape(s)) return false;
        foreach (var (text, now) in numbers)
            if (now(s) is { } words && text.Text != words) text.Text = words;
        return true;
    }

    private TextBlock Number(TextBlock text, Func<HelperStatus, string?> now)
    {
        numbers.Add((text, now));
        return text;
    }

    private static string InAndOut(TunnelStatus t) => Tr.F($"{Format.Bytes(t.Rx)} in, {Format.Bytes(t.Tx)} out");

    private static string Detail(TunnelStatus t) => t.LastHandshake is { } seen ? Tr.F($"{t.ShortState}, heard from the server {Format.Ago(seen, DateTimeOffset.Now)}") : t.ShortState;

    /// The button that starts or stops routing. No administrator is
    /// asked: the helper itself keeps running.
    private UIElement Switch(bool start)
    {
        return Ui.Button(start ? Tr.T("Start routing") : Tr.T("Stop routing"), null, () => _ = SetRouting(start), accent: start);
    }

    private async Task SetRouting(bool on)
    {
        // Shown at once (the model changes before the helper answers).
        var problem = await Model.SetRouting(on);
        if (problem is not null) await Ui.Tell(XamlRoot, on ? Tr.T("Routing could not start") : Tr.T("Routing could not stop"), problem);
    }


    /// Pause for some minutes (0: until resumed), or resume (null).
    private async Task SetPause(int? minutes)
    {
        var problem = await Model.SetPause(minutes);
        if (problem is not null) await Ui.Tell(XamlRoot, minutes is null ? Tr.T("Routing could not resume") : Tr.T("Routing could not pause"), problem);
    }

    /// "Pause" with a menu of how long. Kill switches pause too.
    public static UIElement PauseMenu(Action<int> pause)
    {
        var menu = new MenuFlyout();
        menu.Items.Add(new MenuFlyoutItem { Text = Tr.T("Everything goes out directly, kill switches too"), IsEnabled = false });
        menu.Items.Add(new MenuFlyoutSeparator());
        foreach (var (text, minutes) in new[] { (Tr.T("For 5 minutes"), 5), (Tr.T("For 30 minutes"), 30), (Tr.T("For 1 hour"), 60), (Tr.T("Until I resume"), 0) })
        {
            var item = new MenuFlyoutItem { Text = text };
            item.Click += (_, _) => pause(minutes);
            menu.Items.Add(item);
        }
        return new DropDownButton { Content = Ui.Lead(Ui.Icon(Ui.Glyph.Pause), Ui.Text(Tr.T("Pause"))), Flyout = menu };
    }

    /// For screenshots (SNAKE_OPEN): paused = a pause of 30 minutes.
    protected override void Open(string[] what)
    {
        if (what[0] == "paused") _ = SetPause(30);
    }

    protected override void Build(StackPanel page)
    {
        shape = null;
        numbers.Clear();
        page.Children.Add(Ui.Title(Tr.T("Overview")));
        page.Children.Add(new UpdateCard());
        if (HelperProblem(page, show)) return;
        var s = Model.Status;
        if (s is null)
        {
            page.Children.Add(new ProgressRing { IsActive = true, HorizontalAlignment = HorizontalAlignment.Left });
            return;
        }
        shape = Shape(s);
        if (Model.UpdateNeeded)
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("The helper can be updated"),
                Tr.T("The installed helper is not the one this version of the app carries."), Ui.Button(Tr.T("Open Helper"), null, () => show("helper"))));

        if (s.Stopped == true)
        {
            page.Children.Add(Ui.Card(Ui.Row(
                Ui.Lead(Ui.Icon(Ui.Glyph.Blocked, 28), Ui.Stack(2, Ui.Big(Tr.T("Routing is stopped")),
                    Ui.Note(Tr.T("No policy applies: this computer's traffic goes out as if Snake were not installed. It stays stopped after a restart, until you start it.")))),
                Switch(true))));
            return;
        }
        if (s.Paused is { } p)
        {
            page.Children.Add(Ui.Card(Ui.Row(
                Ui.Lead(Ui.Icon(Ui.Glyph.Pause, 28), Ui.Stack(2, Ui.Big(p.Text(DateTimeOffset.Now)),
                    Ui.Note(Tr.T("Everything goes out directly, as if Snake were off: no policies, no kill switches. Tunnels stay connected, so resuming is instant.")))),
                Ui.Button(Tr.T("Resume"), Ui.Glyph.Play, () => _ = SetPause(null), accent: true))));
            return;
        }
        var state = s.Trouble ? Tr.T("A tunnel is not working") : s.RouterCarries ? Tr.T("Your router is routing") : Tr.T("Routing");
        page.Children.Add(Ui.Card(
            Ui.Row(Ui.Lead(Ui.Icon(s.Trouble ? Ui.Glyph.Warning : Ui.Glyph.Completed, 28), Ui.Stack(2, Ui.Big(state), Ui.Note(s.ModeText))), new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { PauseMenu(m => _ = SetPause(m)), Switch(false) } }),
            Ui.Note(PoliciesOn == 1 ? Tr.F($"1 policy on. Network adapter: {s.Interface}. Helper {s.Version}. Closing this window keeps routing.")
                : Tr.F($"{PoliciesOn} policies on. Network adapter: {s.Interface}. Helper {s.Version}. Closing this window keeps routing."))));

        var totals = new Grid { ColumnSpacing = 12 };
        (string, Func<HelperStatus, ulong>)[] cells = [(Tr.T("Direct"), x => x.Stats.Direct), (Tr.T("Through a tunnel"), x => x.Stats.Tunnel), (Tr.T("Blocked"), x => x.Stats.Blocked), (Tr.T("Failed"), x => x.Stats.Failed), (Tr.T("Name lookups"), x => x.Stats.Dns)];
        for (var i = 0; i < cells.Length; i++)
        {
            totals.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var (title, count) = cells[i];
            var card = Ui.Card(Ui.Note(title), Number(Ui.Big(count(s).ToString("N0")), x => count(x).ToString("N0")));
            Grid.SetColumn(card, i);
            totals.Children.Add(card);
        }
        page.Children.Add(Ui.Heading(Tr.T("Connections since routing started")));
        page.Children.Add(totals);

        page.Children.Add(Ui.Heading(Tr.T("Tunnels")));
        if (s.Tunnels.Count == 0)
            page.Children.Add(Ui.Card(Ui.Text(Tr.T("No tunnels yet.")), Ui.Note(Tr.T("Add a WireGuard, OpenVPN or Snakey tunnel on the Exits page.")),
                Ui.Button(Tr.T("Open Tunnels"), null, () => show("tunnels"))));
        foreach (var t in s.Tunnels)
        {
            var ok = t.Healthy;
            var id = t.Id;
            var detail = Detail(t);
            TunnelStatus? Now(HelperStatus x) => x.Tunnels.FirstOrDefault(y => y.Id == id);
            var label = Ui.Label(t.Label, detail, t.SaysProtocol && t.Protocol is { } over ? Snakey.Parse(over) : null, Model.HealthText(t), t.Health?.Down == true);
            if (Ui.Inside(label).OfType<TextBlock>().FirstOrDefault(x => x.Text == detail) is { } line) Number(line, x => Now(x) is { } y ? Detail(y) : null);
            page.Children.Add(Ui.Card(Ui.Row(
                Ui.Lead(Ui.Icon(ok ? Ui.Glyph.Completed : t.Running ? Ui.Glyph.Warning : Ui.Glyph.Blocked, 20), label),
                Ui.Across(12, Number(Ui.Note(InAndOut(t)), x => Now(x) is { } y ? InAndOut(y) : null),
                    RestartButton(t.Id, t.Running && !t.IsRestarting && !Model.Restarting.Contains(t.Id))))));
        }
        if (s.Unsupported.Count > 0)
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("Rules not applied"), string.Join(", ", s.Unsupported.Select(Tr.Said))));
    }
}
