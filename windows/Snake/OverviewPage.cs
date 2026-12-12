using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

public sealed class OverviewPage(AppModel model, Action<string> show) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, Model.Status, Model.UpdateNeeded, n = Model.Config.Policies.Count });

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title("Overview"));
        if (HelperProblem(page, show)) return;
        var s = Model.Status;
        if (s is null)
        {
            page.Children.Add(new ProgressRing { IsActive = true, HorizontalAlignment = HorizontalAlignment.Left });
            return;
        }
        if (Model.UpdateNeeded)
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, "The helper can be updated",
                "The installed helper is not the one this version of the app carries.", Ui.Button("Open Helper", null, () => show("helper"))));

        var state = s.Trouble ? "A tunnel is not working" : s.Home?.State == HomeStatus.Home ? "Your router is routing" : "Routing";
        page.Children.Add(Ui.Card(
            Ui.Across(12, Ui.Icon(s.Trouble ? Ui.Glyph.Warning : Ui.Glyph.Completed, 28), Ui.Stack(2, Ui.Big(state), Ui.Note(s.ModeText))),
            Ui.Note($"{Model.Config.Policies.Count(p => p.Enabled)} policies on. Network adapter: {s.Interface}. Helper {s.Version}.")));

        var totals = new Grid { ColumnSpacing = 12 };
        (string, ulong)[] cells = [("Direct", s.Stats.Direct), ("Through a tunnel", s.Stats.Tunnel), ("Blocked", s.Stats.Blocked), ("Failed", s.Stats.Failed), ("Name lookups", s.Stats.Dns)];
        for (var i = 0; i < cells.Length; i++)
        {
            totals.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            var card = Ui.Card(Ui.Note(cells[i].Item1), Ui.Big(cells[i].Item2.ToString("N0")));
            Grid.SetColumn(card, i);
            totals.Children.Add(card);
        }
        page.Children.Add(Ui.Heading("Connections since the helper started"));
        page.Children.Add(totals);

        page.Children.Add(Ui.Heading("Tunnels"));
        if (s.Tunnels.Count == 0)
            page.Children.Add(Ui.Card(Ui.Text("No tunnels yet."), Ui.Note("Import a WireGuard or OpenVPN profile on the Tunnels page."),
                Ui.Button("Open Tunnels", null, () => show("tunnels"))));
        foreach (var t in s.Tunnels)
        {
            var ok = t.Running && string.IsNullOrEmpty(t.Error);
            var detail = t.LastHandshake is { } seen ? $"{t.ShortState}, heard from the server {Format.Ago(seen, DateTimeOffset.Now)}" : t.ShortState;
            page.Children.Add(Ui.Card(Ui.Row(
                Ui.Across(12, Ui.Icon(ok ? Ui.Glyph.Completed : t.Running ? Ui.Glyph.Warning : Ui.Glyph.Blocked, 20), Ui.Label(t.Name, detail)),
                Ui.Note($"{Format.Bytes(t.Rx)} in, {Format.Bytes(t.Tx)} out"))));
        }
        if (s.Unsupported.Count > 0)
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, "Some rules are not applied on this device", string.Join(", ", s.Unsupported)));
    }
}
