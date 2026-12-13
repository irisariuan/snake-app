using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The newest connections and what was decided for each.
public sealed class ActivityPage(AppModel model) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, r = Model.Records.Select(r => new { r.Time, r.Dst, r.Via, r.Error, r.App.Pid }).ToList() });

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title("Activity"));
        if (HelperProblem(page)) return;
        if (Model.Records.Count == 0)
        {
            page.Children.Add(Ui.Card(Ui.Text("No connections yet."), Ui.Note("Every connection a program opens shows here with the policy that decided it.")));
            return;
        }
        page.Children.Add(Ui.Note("Newest first. Windows tries a refused connection three times, so a blocked one can show three times."));
        foreach (var r in Enumerable.Reverse(Model.Records).Take(200))
        {
            var (glyph, how) = r.Via switch
            {
                "block" => (Ui.Glyph.Blocked, "Blocked"),
                "direct" => (Ui.Glyph.Globe, "Direct"),
                var v when v.StartsWith("router:") => (Ui.Glyph.Network, "Router's policy " + v[7..]),
                var v => (Ui.Glyph.Vpn, "Tunnel " + (Model.Config.Tunnels.FirstOrDefault(t => t.Id == v)?.Name ?? v)),
            };
            if (!string.IsNullOrEmpty(r.Error)) glyph = Ui.Glyph.Warning;
            var who = r.App.DisplayName.Length > 0 ? r.App.DisplayName : "Unknown program";
            if (r.App.Pid is > 0) who += $"  ·  PID {r.App.Pid}";
            if (r.App.StartedBy is { } parent) who += $"  (started by {parent})";
            var where = string.IsNullOrEmpty(r.Name) ? r.Dst : $"{r.Name}  ({r.Dst})";
            var why = r.Verdict.Matched ? $"{how}, by policy \"{r.Verdict.PolicyName}\"" : $"{how}, no policy matched";
            var lines = Ui.Stack(2, Ui.Text(who), Ui.Note(where), Ui.Note(why));
            if (!string.IsNullOrEmpty(r.Error)) lines.Children.Add(Ui.Note(r.Error));
            var header = Ui.Row(Ui.Lead(Ui.Icon(glyph, 18), lines), Ui.Note($"{r.Time.ToLocalTime():T}  {r.Network.ToUpperInvariant()}"));
            // The details are only built when the row is opened.
            var row = new Expander
            {
                Header = header, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
                Padding = new Thickness(16, 8, 16, 12),
            };
            var record = r;
            row.Expanding += (_, _) => row.Content ??= Details(record, how);
            page.Children.Add(row);
            if (page.Children.OfType<Expander>().Count() == 3 && Environment.GetEnvironmentVariable("SNAKE_OPEN") == "row")
            {
                // For screenshots: one row open.
                row.Content = Details(record, how);
                row.IsExpanded = true;
            }
        }
    }

    private StackPanel Details(FlowRecord r, string how)
    {
        var grid = new Grid { ColumnSpacing = 16, RowSpacing = 4 };
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        void Line(string label, string? value)
        {
            if (string.IsNullOrEmpty(value)) return;
            var at = grid.RowDefinitions.Count;
            grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            var l = Ui.Note(label);
            var v = new TextBlock { Text = value, TextWrapping = TextWrapping.Wrap, IsTextSelectionEnabled = true };
            Grid.SetRow(l, at);
            Grid.SetRow(v, at);
            Grid.SetColumn(v, 1);
            grid.Children.Add(l);
            grid.Children.Add(v);
        }
        var c = Model.Config;
        var v = r.Verdict;
        Line("Time", r.Time.ToLocalTime().ToString("F"));
        Line("Program", r.App.Path ?? r.App.Id);
        Line("Process id", r.App.Pid is > 0 ? r.App.Pid.ToString() : null);
        for (var i = 0; i < r.App.Parents.Count; i++)
            Line(i == 0 ? "Started by" : "", r.App.Parents[i] + (i < r.App.ParentPids.Count ? $"  (PID {r.App.ParentPids[i]})" : ""));
        Line("On behalf of", r.App.Owners.Count > 0 ? string.Join(", ", r.App.Owners) : null);
        Line("Destination", r.Dst + "  " + r.Network.ToUpperInvariant());
        Line("Name", r.Name);
        Line("Went", how);
        Line("Policy", v.Matched ? $"{v.PolicyName} (number {c.Policies.FindIndex(p => p.Id == v.Policy) + 1} in the list)" : "None matched: direct");
        Line("Matched rule", v.Rule switch
        {
            null or "" => null,
            "app" => "the program",
            "all" => "all traffic",
            var rule when rule.StartsWith("leak:") => "leak protection: " + rule[5..] switch { "dot" => "DNS over TLS", "doh" => "DNS over HTTPS", "quic" => "QUIC", "ipv6" => "IPv6", var o => o },
            var rule => rule,
        });
        Line("Decided", !v.Matched ? null : string.IsNullOrEmpty(v.Place) || v.Place == "away" ? "as away from saved routers" : "as at the router " + v.Place);
        Line("Tunnels, in order", v.Tunnels.Count > 0 ? string.Join(", then ", v.Tunnels.Select(id => c.Tunnels.FirstOrDefault(t => t.Id == id)?.Name ?? id)) : null);
        Line("Kill switch", v.Action == Words.Tunnel ? (v.KillSwitch == true ? "on" : "off") : null);
        Line("Router's policy", v.RouterPolicy);
        Line("Via the router", v.Via);
        Line("DNS server", v.DnsServer);
        Line("Problem", r.Error);
        var actions = Ui.Across(8);
        if (r.App.Pid is > 0)
            actions.Children.Add(Ui.Button("Copy rule for this process", null, () => CopyText($"pid:{r.App.Pid}")));
        if (r.App.DisplayName.Length > 0)
            actions.Children.Add(Ui.Button("Copy rule for this program name", null, () => CopyText("name:" + r.App.DisplayName)));
        var dir = System.IO.Path.GetDirectoryName(r.App.Path);
        if (!string.IsNullOrEmpty(dir))
            actions.Children.Add(Ui.Button("Copy rule for this program's folder", null, () => CopyText("folder:" + dir)));
        return Ui.Stack(10, grid, actions, Ui.Note("Paste a copied rule into a policy's rule list (Policies, Edit, Rules)."));
    }

    private static void CopyText(string text)
    {
        var data = new Windows.ApplicationModel.DataTransfer.DataPackage();
        data.SetText(text);
        Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(data);
    }
}
