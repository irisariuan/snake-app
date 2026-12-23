using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The newest connections and what was decided for each.
public sealed class ActivityPage(AppModel model) : LivePage(model)
{
    public override bool NeedsActivity => true;

    protected override string Key() => Json.Write(new { Model.Problem, r = Model.Records.Select(r => new { r.Time, r.Dst, r.Name, r.Via, r.Error, r.Abandoned, r.NoAnswer, r.App.Pid, r.Way, r.TookMs }).ToList() });

    // Controls are made anew on each build (WinUI refuses an element that
    // still sits in the old page); the search text carries over.
    private TextBox search = new();
    private readonly List<(FrameworkElement row, string hay, string key)> rows = [];
    /// The rows the person opened (FlowRecord.RowKeys): they stay open when
    /// the page is built again.
    private readonly HashSet<string> open = [];
    private TextBlock noResults = new();

    /// The rows on screen keep their place when new ones come in above.
    /// At the top nothing is held, so the newest rows show.
    protected override Action? HoldPlace()
    {
        if (!IsLoaded || Scroller.VerticalOffset <= 0) return null;
        // From the first row on screen down: the first one can be dropped.
        var places = rows.Where(x => x.row.Visibility == Visibility.Visible && x.row.IsLoaded)
            .Select(x => (x.key, y: Top(x.row), x.row.ActualHeight))
            .Where(x => x.y + x.ActualHeight > 0 && x.y < Scroller.ViewportHeight).ToList();
        return () =>
        {
            Scroller.UpdateLayout();
            foreach (var (key, y, _) in places)
            {
                var row = rows.FirstOrDefault(x => x.key == key && x.row.Visibility == Visibility.Visible).row;
                if (row is null) continue;
                Scroller.ChangeView(null, Scroller.VerticalOffset + Top(row) - y, null, disableAnimation: true);
                return;
            }
        };
    }

    /// How far a row's top is below the top of the visible part.
    private double Top(UIElement row) => row.TransformToVisual(Scroller).TransformPoint(default).Y;

    /// The search only hides rows: the page is not built again while typing.
    private void Filter()
    {
        var needle = search.Text.Trim().ToLowerInvariant();
        var shown = 0;
        foreach (var (row, hay, _) in rows)
        {
            var on = needle.Length == 0 || hay.Contains(needle);
            row.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
            if (on) shown++;
        }
        noResults.Visibility = shown == 0 && needle.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    // The helper's phrase first, the same as the Policies page's.
    private string Went(FlowRecord r) => PolicyWays.Went(r) is { } way ? Tr.Said(way) : WentOld(r);

    private string WentOld(FlowRecord r) => r.IsAbandoned ? Tr.T("Not used: the app connected another way") : r.IsLookup
        ? r.Via switch
        {
            "block" => Tr.T("Answered \"No such name\""),
            // The name is looked up directly, but the program's connections go to the router's policy.
            "direct" when r.Verdict.Action == "router" => Tr.T("Asked directly \u00b7 app protected by ") +
                (string.IsNullOrEmpty(r.Verdict.RouterPolicy) ? Tr.T("the router") : Tr.F($"the router\u2019s \u201c{r.Verdict.RouterPolicy}\u201d")),
            "direct" when r.Verdict.Action == "block" => Tr.T("Asked directly, connections blocked"),
            "direct" => Tr.T("Asked directly"),
            var v => Tr.F($"Asked through {Model.Config.TunnelLabel(v)}"),
        }
        : r.Via switch
        {
            "block" => Tr.T("Blocked"),
            "direct" => Tr.T("Direct"),
            var v when v.StartsWith("router:") => Tr.F($"Router's policy {v[7..]}"),
            var v => Tr.F($"Through {Model.Config.TunnelLabel(v)}"),
        };

    protected override void Build(StackPanel page)
    {
        var lookups = Prefs.Get("activityShowsLookups", true);
        var toggle = new Microsoft.UI.Xaml.Controls.Primitives.ToggleButton { Content = Tr.T("DNS lookups"), IsChecked = lookups };
        ToolTipService.SetToolTip(toggle, lookups ? Tr.T("Hide DNS lookups") : Tr.T("Show DNS lookups"));
        toggle.Click += (_, _) => { Prefs.Set("activityShowsLookups", toggle.IsChecked == true); Rebuild(); };
        var typing = search.FocusState != FocusState.Unfocused;
        search = new TextBox { PlaceholderText = Tr.T("Program, PID, site, policy or DNS"), Width = 280, IsSpellCheckEnabled = false, Text = search.Text };
        search.TextChanged += (_, _) => Filter();
        if (typing)
        {
            var box = search;
            box.Loaded += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectionStart = box.Text.Length; };
        }
        noResults = Ui.Note(Tr.T("No results"));
        rows.Clear();
        page.Children.Add(Ui.Row(Ui.Title(Titled(Tr.T("Activity"))), Ui.Across(8, search, toggle)));
        if (HelperProblem(page)) return;
        // Keys from the whole list: the DNS switch does not change them.
        var keys = FlowRecord.RowKeys(Model.Records);
        open.IntersectWith(keys);
        var records = Model.Records.Zip(keys).Where(x => lookups || !x.First.IsLookup).ToList();
        if (records.Count == 0)
        {
            page.Children.Add(Ui.Card(Ui.Text(Tr.T("No connections yet.")), Ui.Note(Tr.T("Every connection a program opens shows here with the policy that decided it."))));
            return;
        }
        page.Children.Add(Ui.Note(Tr.T("Newest first.") + (Model.Computer is null ? Tr.T(" Windows tries a refused connection three times, so a blocked one can show three times.") : "")));
        var openWhat = Environment.GetEnvironmentVariable("SNAKE_OPEN");
        foreach (var (r, key) in Enumerable.Reverse(records).Take(200))
        {
            var how = (r.HasNoAnswer && !r.IsAbandoned && !r.IsLookup ? Tr.T("No answer \u00b7 ") : "") + Went(r);
            var glyph = r.IsLookup ? (r.Via == "block" ? Ui.Glyph.Blocked : r.Verdict.Action == "router" ? Ui.Glyph.Lock : Ui.Glyph.Search)
                : r.Via switch { "block" => Ui.Glyph.Blocked, "direct" => Ui.Glyph.Globe, var v when v.StartsWith("router:") => Ui.Glyph.Network, _ => Ui.Glyph.Vpn };
            if (!string.IsNullOrEmpty(r.Error)) glyph = Ui.Glyph.Warning;
            if (r.HasNoAnswer) glyph = Ui.Glyph.Warning;
            if (r.IsAbandoned) glyph = Ui.Glyph.Skipped;
            var who = r.App.DisplayName.Length > 0 ? r.App.DisplayName : Tr.T("Unknown program");
            if (r.App.Pid is > 0) who += $"  ·  PID {r.App.Pid}";
            if (r.App.StartedBy is { } parent) who += Tr.F($"  (started by {parent})");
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
            var why = r.Verdict.Matched ? Tr.F($"{how}, by policy \"{r.Verdict.PolicyName}\"") : r.IsLookup ? how : Tr.F($"{how}, no policy matched");
            var lines = Ui.Stack(2, Ui.Text(who), where, Ui.Note(why));
            if (!string.IsNullOrEmpty(r.Error)) lines.Children.Add(Ui.Note(Format.Sentence(r.Error)));
            var header = Ui.Row(Ui.Lead(Ui.Icon(glyph, 18), lines), Ui.Note((r.Took is { } took ? took + "  ·  " : "") + $"{r.Time.ToLocalTime():T}  {r.Network.ToUpperInvariant()}"));
            // The details are only built when the row is opened.
            var row = new Expander
            {
                Header = header, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
                Padding = new Thickness(16, 8, 16, 12),
            };
            var record = r;
            row.Expanding += (_, _) => { row.Content ??= Details(record, how); open.Add(key); };
            row.Collapsed += (_, _) => open.Remove(key);
            // For screenshots: one row open (a connection started by another program, or a lookup).
            if (!pictured && (openWhat is "row" or "row-stays" && !r.IsLookup && r.App.Parents.Count > 0 || openWhat == "row-dns" && r.IsLookup && r.Via != "block" && r.Verdict.Matched))
            {
                pictured = true;
                open.Add(key);
                // Scrolled down once: the row must then stay, open and in place, as new ones come in.
                if (openWhat == "row-stays") row.Loaded += (_, _) => { if (Scroller.VerticalOffset == 0) Scroller.ChangeView(null, Scroller.VerticalOffset + Top(row) - 100, null, disableAnimation: true); };
            }
            if (open.Contains(key))
            {
                row.Content = Details(record, how);
                row.IsExpanded = true;
            }
            page.Children.Add(row);
            var hay = string.Join("\n", r.IsLookup ? "dns lookup " + Tr.T("DNS lookups") : "", r.App.Pid?.ToString() ?? "", r.App.DisplayName, r.App.Path ?? "", r.App.StartedBy ?? "",
                r.Name ?? "", r.Dst, r.Verdict.PolicyName ?? "", how, string.Join(" ", r.Answers ?? [])).ToLowerInvariant();
            rows.Add((row, hay, key));
        }
        page.Children.Add(noResults);
        Filter();
    }

    private bool pictured;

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
        Line(Tr.T("Time"), r.Time.ToLocalTime().ToString("F"));
        Line(Tr.T("Answered in"), r.Took);
        Line(Tr.T("Program"), r.App.Path ?? r.App.Id);
        Line(Tr.T("Process id"), r.App.Pid is > 0 ? r.App.Pid.ToString() : null);
        for (var i = 0; i < r.App.Parents.Count; i++)
            Line(i == 0 ? Tr.T("Started by") : "", r.App.Parents[i] + (i < r.App.ParentPids.Count ? $"  (PID {r.App.ParentPids[i]})" : ""));
        Line(Tr.T("On behalf of"), r.App.Owners.Count > 0 ? string.Join(", ", r.App.Owners) : null);
        if (r.IsLookup)
        {
            Line(Tr.T("Lookup"), r.Name);
            Line(Tr.T("Server asked"), r.Dst + "  " + r.Network.ToUpperInvariant());
            Line(Tr.T("Answer"), r.Answers is { Count: > 0 } a ? string.Join("\n", a) : r.Via == "block" ? Tr.T("No such name") : null);
        }
        else
        {
            Line(Tr.T("Destination"), r.Dst + "  " + r.Network.ToUpperInvariant());
            Line(Tr.T("Name"), r.Name);
        }
        Line(Tr.T("Went"), how);
        Line(Tr.T("Policy"), v.Matched ? Tr.F($"{v.PolicyName} (number {c.Policies.FindIndex(p => p.Id == v.Policy) + 1} in the list)") : r.IsLookup ? Tr.T("None matched") : Tr.T("None matched: direct"));
        Line(Tr.T("Matched rule"), v.Rule switch
        {
            null or "" => null,
            "app" => Tr.T("the program"),
            "all" => Tr.T("all traffic"),
            var rule when rule.StartsWith("leak:") => Tr.T("leak protection: ") + rule[5..] switch { "dot" => "DNS over TLS", "doh" => "DNS over HTTPS", "quic" => "QUIC", "ipv6" => "IPv6", var o => o },
            var rule => rule,
        });
        Line(Tr.T("Decided"), !v.Matched ? null : string.IsNullOrEmpty(v.Place) || v.Place == "away" ? Tr.T("as away from saved routers") : Tr.F($"as at the router {v.Place}"));
        Line(Tr.T("Tunnels, in order"), v.Tunnels.Count > 0 ? string.Join(Tr.T(", then "), v.Tunnels.Select(c.TunnelLabel)) : null);
        Line(Tr.T("Kill switch"), v.Action == Words.Tunnel ? (v.KillSwitch == true ? Tr.T("on") : Tr.T("off")) : null);
        Line(Tr.T("Router's policy"), v.RouterPolicy);
        Line(Tr.T("Via the router"), v.Via);
        Line(Tr.T("DNS server"), v.DnsServer);
        Line(Tr.T("Problem"), r.Error is { } said ? Tr.Said(said) : null);
        var actions = Ui.Across(8);
        if (r.App.Pid is > 0)
            actions.Children.Add(Ui.Button(Tr.T("Copy rule for this process"), null, () => Ui.Copy($"app:pid:{r.App.Pid}")));
        if (r.App.DisplayName.Length > 0)
            actions.Children.Add(Ui.Button(Tr.T("Copy rule for this program name"), null, () => Ui.Copy("app:name:" + r.App.DisplayName)));
        var dir = System.IO.Path.GetDirectoryName(r.App.Path);
        if (!string.IsNullOrEmpty(dir))
            actions.Children.Add(Ui.Button(Tr.T("Copy rule for this program's folder"), null, () => Ui.Copy("app:folder:" + dir)));
        return Ui.Stack(10, grid, actions, Ui.Note(Tr.T("Paste a copied rule into a policy's rule list (Policies, Edit, Rules).")));
    }

}
