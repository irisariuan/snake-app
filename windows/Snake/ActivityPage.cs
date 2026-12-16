using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The newest connections and what was decided for each.
public sealed class ActivityPage(AppModel model) : LivePage(model)
{
    protected override string Key() => Json.Write(new { Model.Problem, r = Model.Records.Select(r => new { r.Time, r.Dst, r.Name, r.Via, r.Error, r.Abandoned, r.NoAnswer, r.TookMs, r.App.Pid }).ToList() });

    /// The rows the person opened, by what their record is (FlowRecord.RowKeys),
    /// so an open row stays open when the page is built again for new records.
    private readonly HashSet<string> open = [];

    // Controls are made anew on each build (WinUI refuses an element that
    // still sits in the old page); the search text carries over.
    private TextBox search = new();
    private readonly List<(UIElement row, string hay)> rows = [];
    private TextBlock noResults = new();

    /// The search only hides rows: the page is not built again while typing.
    private void Filter()
    {
        var needle = search.Text.Trim().ToLowerInvariant();
        var shown = 0;
        foreach (var (row, hay) in rows)
        {
            var on = needle.Length == 0 || hay.Contains(needle);
            row.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            if (on) shown++;
        }
        noResults.Visibility = shown == 0 && needle.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private string Went(FlowRecord r) => r.IsAbandoned ? "Not used: the app connected another way" : r.IsLookup
        ? r.Via switch
        {
            "block" => "Answered \"No such name\"",
            // The name is looked up directly, but the program's connections go to the router's policy.
            "direct" when r.Verdict.Action == "router" => "Asked directly \u00b7 app protected by " +
                (string.IsNullOrEmpty(r.Verdict.RouterPolicy) ? "the router" : $"the router\u2019s \u201c{r.Verdict.RouterPolicy}\u201d"),
            "direct" when r.Verdict.Action == "block" => "Asked directly, connections blocked",
            "direct" => "Asked directly",
            var v => "Asked through " + Model.Config.TunnelLabel(v),
        }
        : r.Via switch
        {
            "block" => "Blocked",
            "direct" => "Direct",
            var v when v.StartsWith("router:") => "Router's policy " + v[7..],
            var v => "Through " + Model.Config.TunnelLabel(v),
        };

    protected override void Build(StackPanel page)
    {
        var lookups = Prefs.Get("activityShowsLookups", true);
        var toggle = new Microsoft.UI.Xaml.Controls.Primitives.ToggleButton { Content = "DNS lookups", IsChecked = lookups };
        ToolTipService.SetToolTip(toggle, lookups ? "Hide DNS lookups" : "Show DNS lookups");
        toggle.Click += (_, _) => { Prefs.Set("activityShowsLookups", toggle.IsChecked == true); Rebuild(); };
        var typing = search.FocusState != FocusState.Unfocused;
        search = new TextBox { PlaceholderText = "Program, PID, site, policy or DNS", Width = 280, IsSpellCheckEnabled = false, Text = search.Text };
        search.TextChanged += (_, _) => Filter();
        if (typing)
        {
            var box = search;
            box.Loaded += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectionStart = box.Text.Length; };
        }
        noResults = Ui.Note("No results");
        rows.Clear();
        page.Children.Add(Ui.Row(Ui.Title("Activity"), Ui.Across(8, search, toggle)));
        if (HelperProblem(page)) return;
        var records = Model.Records.Where(r => lookups || !r.IsLookup).ToList();
        if (records.Count == 0)
        {
            page.Children.Add(Ui.Card(Ui.Text("No connections yet."), Ui.Note("Every connection a program opens shows here with the policy that decided it.")));
            return;
        }
        page.Children.Add(Ui.Note("Newest first. Windows tries a refused connection three times, so a blocked one can show three times."));
        var openWhat = Environment.GetEnvironmentVariable("SNAKE_OPEN");
        var opened = false;
        var keys = FlowRecord.RowKeys(records);
        // Rows no longer in the list cannot be open.
        open.IntersectWith(keys);
        for (var at = records.Count - 1; at >= 0 && at >= records.Count - 200; at--)
        {
            var r = records[at];
            var key = keys[at];
            var how = (r.HasNoAnswer && !r.IsAbandoned && !r.IsLookup ? "No answer \u00b7 " : "") + Went(r);
            var glyph = r.IsLookup ? (r.Via == "block" ? Ui.Glyph.Blocked : r.Verdict.Action == "router" ? Ui.Glyph.Lock : Ui.Glyph.Search)
                : r.Via switch { "block" => Ui.Glyph.Blocked, "direct" => Ui.Glyph.Globe, var v when v.StartsWith("router:") => Ui.Glyph.Network, _ => Ui.Glyph.Vpn };
            if (!string.IsNullOrEmpty(r.Error)) glyph = Ui.Glyph.Warning;
            if (r.HasNoAnswer) glyph = Ui.Glyph.Warning;
            if (r.IsAbandoned) glyph = Ui.Glyph.Skipped;
            var who = r.App.DisplayName.Length > 0 ? r.App.DisplayName : "Unknown program";
            if (r.App.Pid is > 0) who += $"  ·  PID {r.App.Pid}";
            if (r.App.StartedBy is { } parent) who += $"  (started by {parent})";
            UIElement where;
            if (r.IsLookup)
            {
                var tag = new Border
                {
                    Child = new TextBlock { Text = "DNS", FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold },
                    Padding = new Thickness(5, 0, 5, 1), CornerRadius = new CornerRadius(3), VerticalAlignment = VerticalAlignment.Center,
                    Background = Ui.Brush("ControlFillColorSecondaryBrush"), BorderBrush = Ui.Brush("ControlStrokeColorDefaultBrush"), BorderThickness = new Thickness(1),
                };
                var answer = r.Answers is { Count: > 0 } a ? "  →  " + string.Join(", ", a) : "";
                where = Ui.Across(6, tag, Ui.Note((r.Name ?? "") + answer));
            }
            else where = Ui.Note(string.IsNullOrEmpty(r.Name) ? r.Dst : $"{r.Name}  ({r.Dst})");
            var why = r.Verdict.Matched ? $"{how}, by policy \"{r.Verdict.PolicyName}\"" : r.IsLookup ? how : $"{how}, no policy matched";
            UIElement whyLine = Ui.Note(why);
            if (r.TookText is { } took)
            {
                // How long the answer took; one second or more in the caution colour.
                var time = Ui.Note("\u00b7  " + took);
                if (r.IsSlow) time.Foreground = Ui.Brush("SystemFillColorCautionBrush");
                ToolTipService.SetToolTip(time, r.IsLookup ? "How long the lookup took to answer" : "How long the connection took to open");
                whyLine = Ui.Across(6, (TextBlock)whyLine, time);
            }
            var lines = Ui.Stack(2, Ui.Text(who), where, whyLine);
            if (!string.IsNullOrEmpty(r.Error)) lines.Children.Add(Ui.Note(r.Error));
            var header = Ui.Row(Ui.Lead(Ui.Icon(glyph, 18), lines), Ui.Note($"{r.Time.ToLocalTime():T}  {r.Network.ToUpperInvariant()}"));
            // The details are only built when the row is opened.
            var row = new Expander
            {
                Header = header, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
                Padding = new Thickness(16, 8, 16, 12),
            };
            var record = r;
            row.Expanding += (_, _) => { row.Content ??= Details(record, how); open.Add(key); };
            row.Collapsed += (_, _) => open.Remove(key);
            if (open.Contains(key))
            {
                row.Content = Details(record, how);
                row.IsExpanded = true;
            }
            page.Children.Add(row);
            var hay = string.Join("\n", r.IsLookup ? "dns lookup" : "", r.App.Pid?.ToString() ?? "", r.App.DisplayName, r.App.Path ?? "", r.App.StartedBy ?? "",
                r.Name ?? "", r.Dst, r.Verdict.PolicyName ?? "", how, string.Join(" ", r.Answers ?? [])).ToLowerInvariant();
            rows.Add((row, hay));
            // For screenshots: one row open (a connection started by another program, or a lookup).
            if (!opened && (openWhat == "row" && !r.IsLookup && r.App.Parents.Count > 0 || openWhat == "row-dns" && r.IsLookup && r.Via != "block" && r.Verdict.Matched))
            {
                opened = true;
                row.Content = Details(record, how);
                row.IsExpanded = true;
            }
        }
        page.Children.Add(noResults);
        Filter();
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
        if (r.IsLookup)
        {
            Line("Lookup", r.Name);
            Line("Server asked", r.Dst + "  " + r.Network.ToUpperInvariant());
            Line("Answer", r.Answers is { Count: > 0 } a ? string.Join("\n", a) : r.Via == "block" ? "No such name" : null);
        }
        else
        {
            Line("Destination", r.Dst + "  " + r.Network.ToUpperInvariant());
            Line("Name", r.Name);
        }
        Line("Went", how);
        Line("Answered in", r.TookText);
        Line("Policy", v.Matched ? $"{v.PolicyName} (number {c.Policies.FindIndex(p => p.Id == v.Policy) + 1} in the list)" : r.IsLookup ? "None matched" : "None matched: direct");
        Line("Matched rule", v.Rule switch
        {
            null or "" => null,
            "app" => "the program",
            "all" => "all traffic",
            var rule when rule.StartsWith("leak:") => "leak protection: " + rule[5..] switch { "dot" => "DNS over TLS", "doh" => "DNS over HTTPS", "quic" => "QUIC", "ipv6" => "IPv6", var o => o },
            var rule => rule,
        });
        Line("Decided", !v.Matched ? null : string.IsNullOrEmpty(v.Place) || v.Place == "away" ? "as away from saved routers" : "as at the router " + v.Place);
        Line("Tunnels, in order", v.Tunnels.Count > 0 ? string.Join(", then ", v.Tunnels.Select(c.TunnelLabel)) : null);
        Line("Kill switch", v.Action == Words.Tunnel ? (v.KillSwitch == true ? "on" : "off") : null);
        Line("Router's policy", v.RouterPolicy);
        Line("Via the router", v.Via);
        Line("DNS server", v.DnsServer);
        Line("Problem", r.Error);
        var actions = Ui.Across(8);
        if (r.App.Pid is > 0)
            actions.Children.Add(Ui.Button("Copy rule for this process", null, () => Ui.Copy($"app:pid:{r.App.Pid}")));
        if (r.App.DisplayName.Length > 0)
            actions.Children.Add(Ui.Button("Copy rule for this program name", null, () => Ui.Copy("app:name:" + r.App.DisplayName)));
        var dir = System.IO.Path.GetDirectoryName(r.App.Path);
        if (!string.IsNullOrEmpty(dir))
            actions.Children.Add(Ui.Button("Copy rule for this program's folder", null, () => Ui.Copy("app:folder:" + dir)));
        return Ui.Stack(10, grid, actions, Ui.Note("Paste a copied rule into a policy's rule list (Policies, Edit, Rules)."));
    }

}
