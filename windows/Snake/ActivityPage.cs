using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The newest connections and what was decided for each, and the requests in
/// those that Snake opened (ActivityPage.Requests.cs).
public sealed partial class ActivityPage : LivePage
{
    public ActivityPage(AppModel model) : base(model)
    {
        interception = new(model);
        Loaded += (_, _) =>
        {
            if (turns % 2 == 0) _ = Follow(++turns);
        };
        Unloaded += (_, _) => { if (turns % 2 == 1) turns++; };
    }

    public override bool NeedsActivity => true;

    protected override string Key() => Json.Write(new { Model.Problem, Model.RecordsRead, r = Model.Records.Select(r => new { r.Time, r.Dst, r.Name, r.ReverseName, r.Via, r.Error, r.Abandoned, r.NoAnswer, r.App.Pid, r.Way, r.TookMs, r.Intercepted, r.Conn }).ToList(), ShowsTraffic, KnowsPages, pages.List.Full, Unable, CanSendAgain, CanPauseAnswers, live.Seq, live.Content, requests = live.Events.Count, live.Hold, live.HoldWhat, live.Waiting, wanted, trafficProblem });

    // Controls are made anew on each build (WinUI refuses an element that
    // still sits in the old page); the search text carries over.
    private TextBox search = new();

    /// A row on screen. It keeps its control while its record is in the
    /// list, so it stays open, and keeps the keyboard, as others come and go.
    private sealed class Row(string key, Expander box)
    {
        public string Key { get; } = key;
        public Expander Box { get; } = box;
        /// What it shows, as text: it is only changed when this does.
        public string Shown = "";
        public string Hay = "";
        public Func<UIElement> Details = () => new StackPanel();
        /// The requests in its details: they change more often than the rest.
        public StackPanel Requests = new();
        public string RequestsShown = "";
    }

    private readonly List<Row> rows = [];
    /// Where the rows are, while the page shows a list, and the title it was built with.
    private StackPanel? list;
    private string title = "";
    /// The rows the person opened (FlowRecord.RowKeys): they stay open when
    /// the whole page is built again.
    private readonly HashSet<string> open = [];
    private TextBlock noResults = new();

    /// New data only changes the rows it is about. What is on screen keeps
    /// its place when rows come in above; at the top nothing is held, so
    /// the newest rows show.
    protected override bool Update()
    {
        if (list is null || Model.Problem is not null || Model.Records.Count + Requests.Count == 0 || title != Titled(Tr.T("Activity"))
            || Model.Computer is not null && !Model.ConfigRead) return false;
        // From the first row on screen down: the first one can be dropped.
        var places = Scroller.VerticalOffset <= 0 ? [] : rows.Where(r => r.Box.IsLoaded && r.Box.Visibility == Visibility.Visible)
            .Select(r => (row: r, y: Top(r.Box))).Where(x => x.y + x.row.Box.ActualHeight > 0 && x.y < Scroller.ViewportHeight).ToList();
        ShowTraffic();
        if (!Fill(list)) return false;
        if (places.FirstOrDefault(x => rows.Contains(x.row) && x.row.Box.Visibility == Visibility.Visible) is { row: not null } place)
        {
            Scroller.UpdateLayout();
            var moved = Top(place.row.Box) - place.y;
            if (moved != 0) Scroller.ChangeView(null, Scroller.VerticalOffset + moved, null, disableAnimation: true);
        }
        if (Environment.GetEnvironmentVariable("SNAKE_OPEN") == "row-stays" && Model.Records.Count != checkedCount)
        {
            checkedCount = Model.Records.Count;
            _ = CheckStays();
        }
        return true;
    }

    /// For CI (SNAKE_OPEN=row-stays): puts the keyboard in the search box and
    /// scrolls down once, then writes where the open row and the keyboard
    /// are after each new record. Neither may move.
    private async Task CheckStays()
    {
        if (rows.FirstOrDefault(r => open.Contains(r.Key)) is not { } row) return;
        if (!scrolled) search.Focus(FocusState.Programmatic);
        if (!scrolled) scrolled = Scroller.ChangeView(null, Scroller.VerticalOffset + Top(row.Box) - 100, null, disableAnimation: true);
        await Task.Delay(700);
        App.Note("rows", FormattableString.Invariant($"scrolled={scrolled} offset={Scroller.VerticalOffset:0} top={Top(row.Box):0} open={row.Box.IsExpanded} typing={search.FocusState != FocusState.Unfocused} rows={rows.Count}"));
    }

    private bool scrolled;
    private int checkedCount;

    /// How far a row's top is below the top of the visible part.
    private double Top(UIElement row) => row.TransformToVisual(Scroller).TransformPoint(default).Y;

    /// The search only hides rows: the page is not built again while typing.
    private void Filter()
    {
        var needle = search.Text.Trim().ToLowerInvariant();
        var shown = 0;
        foreach (var row in rows)
        {
            var on = needle.Length == 0 || row.Hay.Contains(needle);
            row.Box.Visibility = on ? Visibility.Visible : Visibility.Collapsed;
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
        list = null;
        title = Titled(Tr.T("Activity"));
        page.Children.Add(Ui.Row(Ui.Title(title), Ui.Across(8, search, toggle)));
        if (HelperProblem(page)) return;
        page.Children.Add(TrafficBar());
        // Only this computer's own, like the requests.
        if (Model.Computer is null) page.Children.Add(new LeftAlonePart(Model, interception));
        if (Model.Computer is null) page.Children.Add(new BrowserPagesPart(Model, pages, UseMenu, Redraw));
        var rowsPanel = new StackPanel { Spacing = 12 };
        if (!Fill(rowsPanel))
        {
            if (Model.RecordsRead) page.Children.Add(Ui.Card(Ui.Text(Tr.T("No connections yet.")), Ui.Note(Tr.T("Every connection a program opens shows here with the policy that decided it."))));
            return;
        }
        page.Children.Add(Ui.Note(Tr.T("Newest first.") + (Model.Computer is null ? Tr.T(" Windows tries a refused connection three times, so a blocked one can show three times.") : "")));
        checkedCount = Model.Records.Count;
        list = rowsPanel;
        page.Children.Add(rowsPanel);
        page.Children.Add(noResults);
    }

    /// Brings the rows in line with the records, newest first. False: there are none.
    private bool Fill(StackPanel panel)
    {
        var lookups = Prefs.Get("activityShowsLookups", true);
        // Keys from the whole list: the DNS switch does not change them.
        var keys = FlowRecord.RowKeys(Model.Records);
        var requests = Requests;
        open.IntersectWith(keys.Concat(requests.Select(e => e.RowKey)));
        // The newest, and those that a request in the list came on.
        var named = requests.Select(e => e.Conn).OfType<long>().ToHashSet();
        var records = LiveTraffic.Among(Enumerable.Reverse(Model.Records.Zip(keys).Where(x => lookups || !x.First.IsLookup))
            .Where((x, i) => i < 200 || x.First.Conn is { } conn && named.Contains(conn)).ToList(), requests);
        if (records.Count == 0) return false;
        var there = records.Select(x => x.Key).ToHashSet();
        for (var i = rows.Count - 1; i >= 0; i--)
            if (!there.Contains(rows[i].Key)) Remove(i);
        for (var i = 0; i < records.Count; i++)
        {
            var (key, r, request) = records[i];
            if (i >= rows.Count || rows[i].Key != key)
            {
                // Records never change places; one that did gets a new row.
                if (rows.FindIndex(x => x.Key == key) is >= 0 and var old) Remove(old);
                var made = NewRow(key, r);
                rows.Insert(i, made);
                panel.Children.Insert(i, made.Box);
            }
            if (r is not null) Show(rows[i], r);
            else Show(rows[i], request!);
        }
        Filter();
        return true;

        void Remove(int i)
        {
            rows.RemoveAt(i);
            panel.Children.RemoveAt(i);
        }
    }

    private Row NewRow(string key, FlowRecord? r)
    {
        var box = new Expander
        {
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Padding = new Thickness(16, 8, 16, 12),
        };
        var row = new Row(key, box);
        // The details are only built when the row is opened.
        box.Expanding += (_, _) => { box.Content ??= row.Details(); open.Add(key); };
        box.Collapsed += (_, _) => open.Remove(key);
        // For screenshots: one row open (a connection started by another program, or a lookup).
        var openWhat = Environment.GetEnvironmentVariable("SNAKE_OPEN");
        if (!pictured && r is not null && (openWhat is "row" or "row-stays" && !r.IsLookup && r.App.Parents.Count > 0 || openWhat == "row-dns" && r.IsLookup && r.Via != "block" && r.Verdict.Matched))
        {
            pictured = true;
            open.Add(key);
        }
        return row;
    }

    private bool pictured;

    private static Border Chip(string text) => new()
    {
        Child = new TextBlock { Text = text, FontSize = 11, FontWeight = Microsoft.UI.Text.FontWeights.SemiBold },
        Padding = new Thickness(5, 0, 5, 1), CornerRadius = new CornerRadius(3), VerticalAlignment = VerticalAlignment.Center,
        Background = Ui.Brush("ControlFillColorSecondaryBrush"), BorderBrush = Ui.Brush("ControlStrokeColorDefaultBrush"), BorderThickness = new Thickness(1),
    };

    /// Puts a record in its row, if the row does not show it as it is now.
    private void Show(Row row, FlowRecord r)
    {
        var how = (r.HasNoAnswer && !r.IsAbandoned && !r.IsLookup ? Tr.T("No answer \u00b7 ") : "") + Went(r);
        var on = r.Conn is { } conn ? Requests.Where(e => e.Conn == conn).ToList() : [];
        var now = how + "\n" + Json.Write(r);
        row.Details = () => Details(row, r, how);
        ShowRequests(row, on);
        if (row.Shown == now) return;
        row.Shown = now;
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
            var answer = r.Answers is { Count: > 0 } a ? "  →  " + string.Join(", ", a) : "";
            where = Ui.Across(6, Chip("DNS"), Ui.Note((r.Name ?? "") + answer));
        }
        else where = Ui.Note(string.IsNullOrEmpty(r.Name) ? r.Dst : $"{r.Name}  ({r.Dst})");
        var why = r.Verdict.Matched ? Tr.F($"{how}, by policy \"{r.Verdict.PolicyName}\"") : r.IsLookup ? how : Tr.F($"{how}, no policy matched");
        var lines = Ui.Stack(2, Ui.Text(who), where, Ui.Note(why));
        if (!string.IsNullOrEmpty(r.Error)) lines.Children.Add(Ui.Note(Format.Sentence(r.Error)));
        var header = Ui.Row(Ui.Lead(Ui.Icon(glyph, 18), lines), Ui.Note((r.Took is { } took ? took + "  ·  " : "") + $"{r.Time.ToLocalTime():T}  {r.Network.ToUpperInvariant()}"));
        row.Box.Header = header;
        // Open rows are filled now, others when they are opened.
        row.Box.Content = open.Contains(row.Key) ? row.Details() : null;
        if (open.Contains(row.Key)) row.Box.IsExpanded = true;
        row.Hay = string.Join("\n", r.IsLookup ? "dns lookup " + Tr.T("DNS lookups") : "", r.App.Pid?.ToString() ?? "", r.App.DisplayName, r.App.Path ?? "", r.App.StartedBy ?? "",
            r.Name ?? "", r.ReverseName ?? "", r.Dst, r.Verdict.PolicyName ?? "", how, string.Join(" ", r.Answers ?? [])).ToLowerInvariant();
    }

    /// Names and values under each other.
    private static (Grid Grid, Action<string, string?> Line) Lines()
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
        return (grid, Line);
    }

    /// The requests on a connection, in its details.
    private void ShowRequests(Row row, List<Exchange> requests)
    {
        if (row.Box.Content is null) return; // never opened: Details() reads them
        var now = string.Concat(requests.Select(e => $"{e.RowKey} {e.Detail}\n"));
        if (row.RequestsShown == now) return;
        row.RequestsShown = now;
        FillRequests(row, requests);
    }

    private void FillRequests(Row row, List<Exchange> requests)
    {
        row.Requests.Children.Clear();
        row.Requests.Visibility = requests.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        if (requests.Count > 0) row.Requests.Children.Add(Ui.Heading(Tr.T("Requests")));
        foreach (var e in requests)
            row.Requests.Children.Add(Ui.Row(Ui.Label($"{e.ShownMethod} {e.Place}", e.Detail), Ui.Button(Tr.T("Show"), null, () => GoTo(e.RowKey))));
    }

    private StackPanel Details(Row row, FlowRecord r, string how)
    {
        var (grid, Line) = Lines();
        var c = Model.Config;
        var v = r.Verdict;
        Line(Tr.T("Time"), r.Time.ToLocalTime().ToString("F"));
        Line(Tr.T("Answered in"), r.Took);
        Line(Tr.T("Opened by Snake"), r.Intercepted == true ? Tr.T("Yes, for HTTPS interception") : null);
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
            Line(Tr.T("Reverse DNS name"), r.ReverseName?.ControlsShown()); // whoever owns the address wrote it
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
        var rules = r.Rules();
        var uses = Ui.Stack(8); // under each other: their names can be long
        if (r.CanChangePolicies())
            foreach (var rule in rules) uses.Children.Add(new DropDownButton { Content = Tr.F($"Add {rule.Subject} to\u2026"), Flyout = UseMenu(r, rule, rules) });
        var actions = Ui.Across(8);
        if (r.App.Pid is > 0)
            actions.Children.Add(Ui.Button(Tr.T("Copy rule for this process"), null, () => Ui.Copy($"app:pid:{r.App.Pid}")));
        if (r.App.DisplayName.Length > 0)
            actions.Children.Add(Ui.Button(Tr.T("Copy rule for this program name"), null, () => Ui.Copy("app:name:" + r.App.DisplayName)));
        var dir = System.IO.Path.GetDirectoryName(r.App.Path);
        if (!string.IsNullOrEmpty(dir))
            actions.Children.Add(Ui.Button(Tr.T("Copy rule for this program's folder"), null, () => Ui.Copy("app:folder:" + dir)));
        // Made anew: the one before still sits in the old details.
        row.Requests = new StackPanel { Spacing = 10 };
        FillRequests(row, r.Conn is { } conn ? Requests.Where(e => e.Conn == conn).ToList() : []);
        var all = Ui.Stack(10, grid, row.Requests);
        if (uses.Children.Count > 0)
        {
            all.Children.Add(uses);
            all.Children.Add(Ui.Note(Tr.T("The policy opens with the rule added. Nothing changes until you save it.")));
        }
        all.Children.Add(actions);
        all.Children.Add(Ui.Note(Tr.T("Paste a copied rule into a policy's rule list (Policies, Edit, Rules).")));
        return all;
    }

    /// The policies that can take a connection's rule, a new one, and the
    /// rule to copy. Filled when it opens: the policies may have changed.
    private MenuFlyout UseMenu(FlowRecord r, RecordRule rule, List<RecordRule> all)
    {
        var menu = new MenuFlyout();
        menu.Opening += (_, _) =>
        {
            menu.Items.Clear();
            var c = Model.Config;
            var profile = c.ShownProfile(Model.Status);
            var ready = Model.ConfigRead && Model.Problem is null;
            void Item(string text, bool on, Action act)
            {
                var item = new MenuFlyoutItem { Text = text, IsEnabled = on };
                item.Click += (_, _) => act();
                menu.Items.Add(item);
            }
            void Open(RuleUse use) => _ = new PoliciesPage(Model, MainWindow.Main).Use(use);
            foreach (var use in c.UsesOf(rule, all, r.Verdict.Policy, profile)) Item(use.Name, ready, () => Open(use));
            if (menu.Items.Count > 0) menu.Items.Add(new MenuFlyoutSeparator());
            Item(Tr.T("New policy\u2026"), ready, () => Open(c.NewUseOf(rule, all, r.Verdict.Policy, profile)));
            Item(Tr.T("Copy rule"), true, () => Ui.Copy(rule.Text));
        };
        return menu;
    }
}
