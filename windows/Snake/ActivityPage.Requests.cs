using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The requests in intercepted connections, rows among the others. They are
/// read while the page is open; without the switch they are there without
/// their headers and bodies.
public sealed partial class ActivityPage
{
    private readonly LiveTraffic live = new();
    private readonly InterceptionState interception;
    private readonly BrowserPagesState pages = new();
    /// What the browser told of its pages is only this computer's own too.
    private bool KnowsPages => Model.Computer is null && Model.Status?.Knows("browser_pages") == true;
    private string? trafficProblem;
    /// What the person chose and the helper has not answered yet.
    private bool? wanted;
    private bool sending;
    /// Counts what the person did: an answer asked for before is dropped.
    private int turn;
    private int holds; // choices of Hold on their way: what is read meanwhile may not have them yet
    /// Counts how often the page came on or left the screen; odd: on it.
    private int turns;

    private Border bar = new();
    private ToggleSwitch keep = new();
    private Button clear = new();
    private TextBlock barNote = new();

    /// Only this computer's own: another one does not hand them out.
    private List<Exchange> Requests => Model.Computer is null ? live.Events : [];
    private bool ShowsTraffic => Model.Computer is null && (Model.Config.Mitm?.On == true || live.Events.Count > 0 || KnowsPages && pages.List.Full);
    /// Why nothing can be seen now (null: it can).
    private string? Unable => Model.Status?.Knows("mitm_activity") == false ? Tr.T("The Snake that runs the policies is older and cannot show requests here. Update it first.")
        : Model.Status?.Stopped == true ? Tr.T("Requests can be seen while Snake is on.") : null;

    /// The switch above the list.
    private Border TrafficBar()
    {
        keep = new ToggleSwitch { OnContent = Tr.T("On"), OffContent = Tr.T("Off"), MinWidth = 0, IsOn = wanted ?? live.Content };
        AutomationProperties.SetName(keep, Tr.T("Live traffic"));
        keep.Toggled += (_, _) => _ = KeepContent(keep.IsOn);
        clear = Ui.Button(Tr.T("Clear"), Ui.Glyph.Delete, () => _ = Clear());
        ToolTipService.SetToolTip(clear, Tr.T("Clear the requests"));
        export = Ui.Button(Tr.T("Save as HAR\u2026"), Ui.Glyph.Save, () => _ = SaveHar(null));
        ToolTipService.SetToolTip(export, Tr.T("Save the requests as a HAR file"));
        barNote = Ui.Note("");
        bar = Ui.Card(Ui.Row(Ui.Label(Tr.T("Live traffic"), Tr.T("Shows requests with their headers and bodies from now on. These stay on this device until you switch this off or have not looked for 10 minutes, and can hold passwords.")),
            Ui.Across(8, export, clear, keep)), PauseControl(), barNote);
        ShowTraffic();
        return bar;
    }

    /// Brings the bar up to date.
    private void ShowTraffic()
    {
        bar.Visibility = ShowsTraffic ? Visibility.Visible : Visibility.Collapsed;
        keep.IsEnabled = Unable is null || (wanted ?? live.Content); // what is kept can always be dropped
        if (keep.IsOn != (wanted ?? live.Content)) keep.IsOn = wanted ?? live.Content;
        clear.Visibility = live.Events.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
        export.Visibility = live.Events.Count > 0 && CanSendAgain ? Visibility.Visible : Visibility.Collapsed;
        ShowPause();
        barNote.Text = Unable ?? trafficProblem ?? (KnowsPages && pages.List.Full ? Tr.T("Your browser's extension adds its own requests, without contents.") : "");
        barNote.Visibility = barNote.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private async Task Follow(int mine)
    {
        while (turns == mine)
        {
            // Closed to the tray, nobody looks at it.
            if (Model.Problem is null && Model.Status is not null && ShowsTraffic && Unable is null && MainWindow.Main.AppWindow.IsVisible) await ReadTraffic();
            await MainWindow.Main.Round(1000);
        }
    }

    private async Task ReadTraffic()
    {
        var (mine, after) = (turn, live.Seq);
        try
        {
            var more = await Model.Helper.LiveAsync(after);
            if (mine != turn || holds > 0) return;
            live.Add(more, after);
            trafficProblem = null;
        }
        catch (Exception e)
        {
            if (mine != turn) return;
            trafficProblem = Model.Said(e);
        }
        Redraw();
    }

    /// Takes the requests away at once; they come back when the helper refuses.
    private async Task Clear()
    {
        turn++;
        var was = live.Events;
        live.Events = [];
        Redraw();
        string? why = null;
        try { live.Seq = Math.Max(live.Seq, (await Model.Helper.ClearLiveAsync()).Seq); }
        catch (Exception e) { (live.Events, why) = (was, Model.Said(e)); }
        turn++;
        Redraw();
        if (why is not null) await Ui.Tell(Root, Tr.T("Could not clear the list"), why);
    }

    /// Of several quick choices the last counts.
    private async Task KeepContent(bool on)
    {
        if (on == (wanted ?? live.Content)) return;
        wanted = on;
        if (sending) return;
        sending = true;
        string? why = null;
        while (wanted is { } w)
        {
            try
            {
                var got = await Model.Helper.KeepContentAsync(w);
                turn++;
                live.Switched(got.Content, got.Stay);
                if (wanted == w) break;
            }
            catch (Exception e)
            {
                why = Model.Said(e);
                break;
            }
        }
        (wanted, sending) = (null, false);
        Redraw();
        // A refused one leaves everything as it was, but the switch.
        ShowTraffic();
        if (why is not null) await Ui.Tell(Root, Model.NotSaved, why);
    }

    /// Opens another row and brings it into view.
    private void GoTo(string key)
    {
        if (rows.Find(r => r.Key == key) is not { } row) return;
        if (row.Box.Visibility != Visibility.Visible) Unfilter();
        row.Box.IsExpanded = true;
        row.Box.UpdateLayout();
        row.Box.StartBringIntoView(new BringIntoViewOptions { VerticalAlignmentRatio = 0, AnimationDesired = false });
    }

    /// The text box tells of its new text only later.
    private void Unfilter()
    {
        search.Text = "";
        Filter();
    }

    /// For screenshots (SNAKE_OPEN): the switch on, and the first or second
    /// request open.
    protected override async void Open(string[] what)
    {
        if (!Model.Demo || what[0] is not ("live" or "request" or "picture" or "messages" or "paused" or "answer" or "rule")) return;
        await KeepContent(true);
        if (what[0] == "paused") await Hold(["example.com"], LiveTraffic.Requests);
        if (what[0] == "answer") await Hold(["example.com"], LiveTraffic.Both);
        await ReadTraffic();
        if (what[0] != "live") GoTo(what[0] switch { "request" => "request|1", "picture" => "request|2", "messages" => "request|4", "answer" => "request|7", "rule" => "request|1", _ => "request|5" });
        if (what[0] == "rule") _ = NewRuleDialog.Ask(Root, Model, live.Events.Find(e => e.Id == 1)!, 1, _ => { });
    }

    /// Puts a request in its row, if the row does not show it as it is now.
    private void Show(Row row, Exchange e)
    {
        var line = e.Conn is { } conn ? Model.Records.Find(r => r.Conn == conn) : null;
        // What is open is only built again when there is more to read, or less.
        // A WebSocket's and a stream's follow it by themselves, to its end.
        var details = $"{live.Content}\n{e.WebSocket}\n{e.Stream}\n{e.Done && !e.WebSocket && !e.Stream}\n{(line is null ? "" : Went(line) + line.Verdict.PolicyName)}";
        var now = details + "\n" + Json.Write(e);
        if (row.Shown == now) return;
        var same = row.Shown.StartsWith(details + "\n", StringComparison.Ordinal);
        row.Shown = now;
        var who = e.App.DisplayName.Length > 0 ? e.App.DisplayName : Tr.T("Unknown program");
        var place = Ui.Text(e.Place);
        (place.TextWrapping, place.TextTrimming, place.MaxLines) = (TextWrapping.Wrap, TextTrimming.CharacterEllipsis, 2);
        var glyph = e.IsWaiting ? Ui.Glyph.Pause : !string.IsNullOrEmpty(e.Blocked) ? Ui.Glyph.Blocked : e.IsFailed ? Ui.Glyph.Warning : Ui.Glyph.Globe;
        row.Box.Header = Ui.Row(Ui.Lead(Ui.Icon(glyph, 18), Ui.Stack(2, Ui.Text(who), Ui.Lead(Chip(e.ShownMethod), place), Ui.Note(e.Detail))), Ui.Note($"{e.Time.ToLocalTime():T}"));
        AutomationProperties.SetName(row.Box, $"{who}, {e.ShownMethod} {e.Place}, {e.Detail}");
        row.Details = () => RequestDetails(e, line);
        var opened = open.Contains(row.Key);
        if (!same || !opened) row.Box.Content = opened ? row.Details() : null;
        if (opened) row.Box.IsExpanded = true;
        row.Hay = string.Join("\n", who, e.App.Path ?? "", e.ShownMethod, e.Address, e.Detail).ToLowerInvariant();
    }

    /// One request and its answer. The list has no headers and bodies: they
    /// are read once this is on screen.
    private StackPanel RequestDetails(Exchange e, FlowRecord? line)
    {
        var (about, notes) = (Ui.Stack(0), Ui.Stack(10));
        var messages = e.WebSocket ? new SocketMessages(Model, e) : null;
        var contents = Ui.Stack(0);
        var panel = Ui.Stack(10, about);
        // This one stays, and so does the focus on it.
        if (line is not null) panel.Children.Add(Ui.Button(Tr.T("Show the connection"), null, () => GoTo(KeyOf(line))));
        var actions = new RequestActions(this, e, line?.Verdict.Policy);
        if (e.Browser is null) panel.Children.Add(actions); // they are for what Snake saw
        panel.Children.Add(notes);
        InfoBar? problem = null;
        ExchangeContents? shown = null;
        if (messages is not null) panel.Children.Add(messages);
        if (e.Browser is null) panel.Children.Add(contents);
        var (read, had) = (false, "\n"); // e is more than the list's; the contents shown
        void Fill()
        {
            actions.Show(e);
            about.Children.Clear();
            var (grid, Line) = Lines();
            Line(Tr.T("Address"), e.Address);
            Line(Tr.T("Method"), e.ShownMethod);
            Line(Tr.T("Program"), e.App.Path ?? e.App.Id);
            Line(Tr.T("Time"), e.Time.ToLocalTime().ToString("T"));
            Line(Tr.T("Answer"), e.Progress);
            Line(Tr.T("Problem"), string.IsNullOrEmpty(e.Error) ? null : Format.Sentence(e.Error).ControlsShown());
            if (e.Browser is { } told)
            {
                Line(Tr.T("Page"), told.Page?.ControlsShown());
                Line(Tr.T("Kind"), told.Kind?.ControlsShown());
            }
            else
            {
                Line(Tr.T("Sent"), Exchange.Size(e.Sent));
                Line(Tr.T("Received"), Exchange.Size(e.Received));
            }
            Line(Tr.T("Content rules"), string.Join("\n", e.Matches.Select(x => $"{x.Rule} \u00b7 {(x.Count == 1 ? Tr.T("1 match") : Tr.F($"{x.Count} matches"))}")));
            if (e.Browser is null) Line(Tr.T("Connection"), line is null ? Tr.T("It is no longer in the list.") : Went(line));
            if (line is not null) Line(Tr.T("Policy"), line.Verdict.Matched ? line.Verdict.PolicyName : Tr.T("None matched"));
            about.Children.Add(grid);
            notes.Children.Clear();
            if (read) foreach (var why in e.Missing) notes.Children.Add(Ui.Note(why));
            notes.Visibility = notes.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
            messages?.Update(e, read);
            // A WebSocket is read each second, and what is selected here stays.
            var now = Json.Write(new { e.Parsed, e.RequestHeaders, e.RequestBody, e.AnswerHeaders, e.AnswerBody, e.WholeRequest, e.WholeAnswer });
            if (now == had) return;
            had = now;
            if (shown?.Update(e) == true) return;
            contents.Children.Clear();
            contents.Children.Add(shown = new ExchangeContents(e, Model, () => messages?.Redraw()));
        }
        Fill();
        var looking = false;
        var last = false; // the last of an answer is there shortly after its end, which builds this anew
        panel.Loaded += async (_, _) =>
        {
            if (looking) return;
            looking = true;
            do
            {
                try
                {
                    e = await Model.Helper.ExchangeAsync(e.Id);
                    read = true;
                    if (problem is not null) panel.Children.Remove(problem);
                    problem = null;
                }
                catch (Exception x)
                {
                    var why = Model.Said(x);
                    if (problem is null) panel.Children.Add(problem = Ui.Info(InfoBarSeverity.Error, "", why));
                    else if (problem.Message != why) problem.Message = why;
                    // These stay open for long: one failure does not end them.
                    if (!e.StaysOpen) break;
                    await Task.Delay(1000);
                    continue;
                }
                Fill();
                if (e.Done && last) return;
                last = e.Done;
                await Task.Delay(1000);
            } while (panel.IsLoaded);
            looking = false;
        };
        return panel;
    }

    /// The row of a connection ("": it is not in the list).
    private string KeyOf(FlowRecord line) =>
        FlowRecord.RowKeys(Model.Records).Zip(Model.Records).Where(x => x.Second.Conn == line.Conn).Select(x => x.First).FirstOrDefault("");
}
