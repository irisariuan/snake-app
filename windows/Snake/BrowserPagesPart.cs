using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using SnakeKit;

namespace Snake;

/// What the browser told of its pages. The Activity page keeps it while its
/// parts are built again.
internal sealed class BrowserPagesState
{
    public BrowserPages List = new();
    /// The page whose servers are shown, and those.
    public long? Open;
    public BrowserPage? Page;
    public string? Problem;
    /// The whole part is open.
    public bool Expanded;
    /// Counts what the person did: an answer asked for before is dropped.
    public int Turn;
}

/// The pages above the list of connections: one row that opens, with a row
/// for each page and its servers inside.
/// - menu: what "Add … to…" offers for a server.
/// - full: whether the browser sends full requests has changed.
internal sealed class BrowserPagesPart : UserControl
{
    private readonly AppModel model;
    private readonly BrowserPagesState state;
    private readonly Func<FlowRecord, RecordRule, List<RecordRule>, MenuFlyout> menu;
    private readonly Action full;
    private readonly StackPanel body = new() { Spacing = 12 };
    private string? shown;
    /// Counts how often the part came on or left the screen; odd: on it.
    private int turns;

    public BrowserPagesPart(AppModel model, BrowserPagesState state, Func<FlowRecord, RecordRule, List<RecordRule>, MenuFlyout> menu, Action full)
    {
        (this.model, this.state, this.menu, this.full) = (model, state, menu, full);
        HorizontalAlignment = HorizontalAlignment.Stretch;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = body;
        Loaded += (_, _) => { if (turns % 2 == 0) _ = Follow(++turns); };
        Unloaded += (_, _) => { if (turns % 2 == 1) turns++; };
        Redraw();
    }

    private async Task Follow(int mine)
    {
        while (turns == mine)
        {
            // Closed to the tray, nobody looks at it.
            if (model.Problem is null && model.Status is { Stopped: not true } status && status.Knows("browser_pages") && MainWindow.Main.AppWindow.IsVisible) await Read();
            await MainWindow.Main.Round(2000);
        }
    }

    private async Task Read()
    {
        var mine = state.Turn;
        try
        {
            var list = await model.Helper.BrowserPagesAsync();
            var page = state.Open is { } id && list.Pages.Exists(p => p.Id == id) ? await model.Helper.BrowserPageAsync(id) : null;
            if (mine != state.Turn) return;
            var changed = list.Full != state.List.Full;
            (state.List, state.Page, state.Problem) = (list, page, null);
            if (changed) full();
        }
        catch (Exception e)
        {
            if (mine != state.Turn) return;
            state.Problem = model.Said(e);
        }
        // Not under an open menu: it would close. The next answer shows it.
        if (XamlRoot is null || VisualTreeHelper.GetOpenPopupsForXamlRoot(XamlRoot).Count == 0) Redraw();
    }

    /// Takes the pages away at once; they come back when the helper refuses.
    private async Task Clear()
    {
        state.Turn++;
        var was = state.List;
        state.List = new() { Full = was.Full };
        Redraw();
        string? why = null;
        try { state.List = await model.Helper.ClearBrowserPagesAsync(); }
        catch (Exception e) { (state.List, why) = (was, model.Said(e)); }
        state.Turn++;
        Redraw();
        if (why is not null) await Ui.Tell(MainWindow.Main.Content.XamlRoot, Tr.T("Could not clear the list"), why);
    }

    private void Show(long? id)
    {
        state.Turn++;
        (state.Open, state.Page) = (id, null);
        Redraw();
        if (id is not null) _ = Read();
    }

    private void Redraw()
    {
        // When a page last loaded something is not shown.
        var now = Json.Write(new { pages = state.List.Pages.Select(p => new { p.Id, p.Page, p.Detail }), state.Open, servers = state.Page?.Asked, state.Problem });
        if (now == shown) return;
        shown = now;
        var keepFocus = Scroller() is { } scroller ? LivePage.Focused(body, scroller) : null;
        body.Children.Clear();
        if (state.List.Pages.Count > 0) body.Children.Add(Pages());
        keepFocus?.Invoke();
        // Nothing to show takes no room either.
        Visibility = body.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    /// What the page scrolls in; null while the part is not on it.
    private ScrollViewer? Scroller()
    {
        DependencyObject? up = this;
        while (up is not (null or ScrollViewer)) up = VisualTreeHelper.GetParent(up);
        return up as ScrollViewer;
    }

    private Expander Pages()
    {
        var clear = Ui.Button(Tr.T("Clear"), Ui.Glyph.Delete, () => _ = Clear());
        AutomationProperties.SetName(clear, Tr.T("Clear the pages"));
        var rows = Ui.Stack(12, Ui.Row(Ui.Note(Tr.T("Snake's browser extension tells what pages load. Snake keeps it in memory, on this device only. You switch it off in the extension.")), clear));
        if (state.Problem is { } why) rows.Children.Add(Ui.Info(InfoBarSeverity.Error, "", why));
        foreach (var page in state.List.Pages)
        {
            var open = state.Open == page.Id;
            var button = Ui.Button(open ? Tr.T("Hide servers") : Tr.T("Show servers"), null, () => Show(open ? null : page.Id));
            AutomationProperties.SetName(button, $"{(open ? Tr.T("Hide servers") : Tr.T("Show servers"))}, {page.Page}");
            rows.Children.Add(Ui.Row(Ui.Label(page.Page, page.Detail), button));
            if (open && state.Page is { } shownPage) rows.Children.Add(Servers(shownPage));
        }
        var box = new Expander
        {
            Header = $"{Tr.T("Pages in your browser")} ({state.List.Pages.Count})", Content = rows, IsExpanded = state.Expanded,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        box.Expanding += (_, _) => state.Expanded = true;
        box.Collapsed += (_, _) => state.Expanded = false;
        return box;
    }

    private Border Servers(BrowserPage page)
    {
        var all = Ui.Stack(12);
        foreach (var s in page.Asked)
        {
            var record = s.Record();
            var rules = record.Rules();
            var count = s.Count == 1 ? Tr.T("1 request") : Tr.F($"{s.Count} requests");
            FrameworkElement? add = rules.Count == 0 ? null
                : record.CanChangePolicies() ? new DropDownButton { Content = Tr.T("Add to\u2026"), Flyout = menu(record, rules[0], rules) }
                : Ui.Button(Tr.T("Copy rule"), null, () => Ui.Copy(rules[0].Text));
            if (add is not null) AutomationProperties.SetName(add, record.CanChangePolicies() ? Tr.F($"Add {s.Name} to\u2026") : $"{Tr.T("Copy rule")}, {s.Name}");
            all.Children.Add(Ui.Row(Ui.Label(s.Name, $"{s.Way} \u00b7 {count}", more: s.Problem, bad: s.Problem is not null), add));
        }
        return Ui.Card(all);
    }
}
