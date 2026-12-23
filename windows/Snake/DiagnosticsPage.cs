using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Asks DNS about a name, and shows what the helper reported lately.
public sealed class DiagnosticsPage : LivePage
{
    // Controls are made anew on each build; what they hold is kept here.
    private readonly HelperLog log = new();
    /// Why the log cannot be read.
    private string? logProblem;
    private ListView list = new();
    private TextBlock logNote = new();
    private Button copy = new();

    private LookupQuestion question = new();
    private LookupAnswer? answer;
    private string? complaint;
    private bool working;
    /// Counts the questions: only the newest one's answer is shown.
    private int asked;
    private StackPanel result = new();
    private Button ask = new();
    private TextBlock footer = new();

    /// Counts how often the page came on or left the screen; odd: on it.
    private int turns;

    public DiagnosticsPage(AppModel model) : base(model)
    {
        Loaded += (_, _) =>
        {
            if (turns % 2 == 0) _ = Follow(++turns);
        };
        Unloaded += (_, _) => { if (turns % 2 == 1) turns++; };
    }

    protected override string Key() => Json.Write(new { Model.Problem, t = Model.Config.Tunnels.Select(t => new { t.Id, l = Model.Config.TunnelLabel(t.Id) }).ToList() });

    /// For screenshots (SNAKE_OPEN): lookup.
    protected override void Open(string[] what)
    {
        if (what[0] != "lookup") return;
        question = question with { Name = "example.com" };
        Rebuild();
        _ = Run();
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title(Titled(Tr.T("Diagnostics"))));
        if (HelperProblem(page)) return;

        page.Children.Add(Ui.Heading(Tr.T("Look up a name")));
        var name = new TextBox { Header = Tr.T("Name or address"), PlaceholderText = "example.com", Text = question.Name, IsSpellCheckEnabled = false };
        var type = new ComboBox { Header = Tr.T("Type"), MinWidth = 120, ItemsSource = LookupQuestion.Types, SelectedItem = question.Type };
        var tunnels = Model.Config.Tunnels.Select(t => t.Id).ToList();
        List<string> ways = ["", LookupQuestion.Direct, .. tunnels];
        // The tunnel asked through may be gone.
        if (!ways.Contains(question.Via)) question = question with { Via = "" };
        var via = new ComboBox { Header = Tr.T("Send it"), MinWidth = 260 };
        via.Items.Add(Tr.T("Where your policies say"));
        via.Items.Add(Tr.T("Directly"));
        foreach (var t in tunnels) via.Items.Add(Tr.F($"Through \u201c{Model.Config.TunnelLabel(t)}\u201d"));
        via.SelectedIndex = ways.IndexOf(question.Via);
        var server = new TextBox { Header = Tr.T("DNS server (automatic)"), PlaceholderText = "1.1.1.1", MinWidth = 220, Text = question.Server, IsSpellCheckEnabled = false };
        footer = Ui.Note("");
        ask = Ui.Button(Tr.T("Look up"), Ui.Glyph.Search, () => _ = Run(), accent: true);
        result = Ui.Stack(8);

        name.TextChanged += (_, _) => Changed(question with { Name = name.Text });
        server.TextChanged += (_, _) => Changed(question with { Server = server.Text });
        type.SelectionChanged += (_, _) => Changed(question with { Type = type.SelectedItem as string ?? "A" });
        via.SelectionChanged += (_, _) => Changed(question with { Via = ways[Math.Max(0, via.SelectedIndex)] });
        foreach (var box in new[] { name, server })
            box.KeyDown += (_, e) =>
            {
                if (e.Key != Windows.System.VirtualKey.Enter) return;
                e.Handled = true;
                _ = Run();
            };
        page.Children.Add(Ui.Card(Ui.Stack(12, name, Ui.Across(12, type, via, server), footer, ask, result)));
        ShowLookup();

        logNote = Ui.Note("");
        copy = Ui.Button(Tr.T("Copy log"), null, () => Ui.Copy(log.Text));
        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Log")), copy));
        page.Children.Add(Ui.Note(Tr.T("What the helper did lately, the newest first. It is kept in memory only. Read it before you share it: it can name your tunnels, servers, policies and devices, and addresses.")));
        page.Children.Add(logNote);
        list = new ListView { SelectionMode = ListViewSelectionMode.None, MaxHeight = 420 };
        foreach (var line in log.Lines) list.Items.Insert(0, Row(line));
        page.Children.Add(list);
        ShowLog();
    }

    /// An answer is about what was asked: another question drops it.
    private void Changed(LookupQuestion now)
    {
        if (now == question) return;
        question = now;
        asked++;
        (answer, complaint, working) = (null, null, false);
        ShowLookup();
    }

    private async Task Run()
    {
        var q = question.Trimmed;
        if (q.Name.Length == 0 || working) return;
        var mine = ++asked;
        (answer, complaint, working) = (null, null, true);
        ShowLookup();
        try
        {
            var got = await Model.Helper.LookupAsync(q);
            if (mine != asked) return;
            answer = got;
        }
        catch (Exception e)
        {
            if (mine != asked) return;
            complaint = e.Message.Contains("routing is stopped") ? Tr.T("Routing is stopped, so nothing can be looked up. Start it first.") : Model.Said(e);
        }
        working = false;
        ShowLookup();
    }

    private void ShowLookup()
    {
        footer.Text = question.Footer + " " + Tr.T("An address gives the name it belongs to. The DNS server is an address; left empty, it is the network\u2019s, or through a tunnel the tunnel\u2019s.");
        ask.IsEnabled = !working && question.Trimmed.Name.Length > 0;
        result.Children.Clear();
        if (working) result.Children.Add(new ProgressRing { IsActive = true, Width = 20, Height = 20, HorizontalAlignment = HorizontalAlignment.Left });
        if (complaint is not null) result.Children.Add(Ui.Info(InfoBarSeverity.Error, "", complaint));
        if (answer is not { } a) return;
        result.Children.Add(Ui.Heading(Tr.T("Answer")));
        if (a.Problem is { } problem) result.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", problem));
        Records(a.Answers);
        if (a.Cut && a.Problem is null) result.Children.Add(Ui.Note(Tr.T("The answer has more than this.")));
        result.Children.Add(Ui.Note(a.Way(Model.Config.TunnelLabel)));
        if (a.Others.Count == 0) return;
        result.Children.Add(Ui.Heading(Tr.T("Who is responsible")));
        Records(a.Others);
        result.Children.Add(Ui.Note(Tr.T("Records about the servers that know the names there. They do not answer the question.")));
    }

    private void Records(List<LookupAnswer.Entry> records)
    {
        foreach (var r in records)
        {
            var title = Ui.Text(r.Title);
            title.IsTextSelectionEnabled = true;
            result.Children.Add(Ui.Stack(2, title, Ui.Note(r.Detail)));
        }
    }

    /// Reads what is new in the log while the page is on screen.
    private async Task Follow(int turn)
    {
        while (turns == turn)
        {
            // Closed to the tray, nobody looks at it.
            if (Model.Problem is null && MainWindow.Main.AppWindow.IsVisible) await ReadLog();
            await Task.Delay(2000);
        }
    }

    private async Task ReadLog()
    {
        try
        {
            var after = log.Last;
            var more = await Model.Helper.LogsAsync(after);
            if (log.Add(more, after) is { } added)
            {
                if (!added) list.Items.Clear();
                // Only the new rows: the place somebody reads at stays.
                foreach (var line in more.TakeLast(HelperLog.Most)) list.Items.Insert(0, Row(line));
                while (list.Items.Count > HelperLog.Most) list.Items.RemoveAt(list.Items.Count - 1);
            }
            logProblem = null;
        }
        catch (Exception e) { logProblem = Model.Said(e); }
        ShowLog();
    }

    private static StackPanel Row(LogLine line)
    {
        var text = Ui.Text(line.Shown);
        text.IsTextSelectionEnabled = true;
        var row = Ui.Stack(0, text, Ui.Note($"{line.Time.ToLocalTime():G}"));
        row.Margin = new Thickness(0, 4, 0, 4);
        return row;
    }

    private void ShowLog()
    {
        logNote.Text = logProblem ?? Tr.T("Nothing yet.");
        logNote.Visibility = logProblem is not null || log.Lines.Count == 0 ? Visibility.Visible : Visibility.Collapsed;
        copy.IsEnabled = log.Lines.Count > 0;
    }
}
