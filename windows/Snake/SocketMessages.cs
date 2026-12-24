using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using SnakeKit;

namespace Snake;

/// What a WebSocket says, the newest first. It stays while more comes, so that
/// an open message stays open.
public sealed partial class SocketMessages : StackPanel
{
    private readonly AppModel model;
    private readonly long exchange;
    private readonly TextBlock note = Ui.Note("");
    private readonly StackPanel list = Ui.Stack(4);
    private readonly Button older;
    /// The rows in list, the newest first.
    private readonly List<(long N, Expander Box)> rows = [];
    private List<SocketMessage> messages = [];
    private int most = 50;

    public SocketMessages(AppModel model, Exchange e)
    {
        (this.model, exchange, Spacing) = (model, e.Id, 8);
        older = Ui.Button(Tr.T("Show older messages"), null, () =>
        {
            most += 50;
            Fill();
        });
        Children.Add(Ui.Heading(Tr.T("Messages")));
        Children.Add(note);
        Children.Add(list);
        Children.Add(older);
        Update(e, false);
    }

    /// read: e is more than the list's, which has only their number.
    public void Update(Exchange e, bool read)
    {
        messages = e.Messages;
        note.Text = messages.Count > 0 ? Tr.T("Newest first. Choose a message to see all of it.")
            : e.MessageCount == 0 ? e.Done ? Tr.T("There were no messages.") : Tr.T("No messages yet.")
            : !read ? "" : e.Done ? Tr.T("Its messages were not kept.") : Tr.T("Its messages so far were not kept. While live traffic is on, new ones show here.");
        Fill();
    }

    /// The choice between parsed and raw is another: open ones follow it.
    public void Redraw()
    {
        foreach (var (_, box) in rows) (box.Content as ExchangeContents)?.Fill();
    }

    private void Fill()
    {
        // The open ones stay while newer ones come.
        var open = rows.Where(r => r.Box.IsExpanded).Select(r => r.N).ToHashSet();
        var shown = Enumerable.Reverse(messages).Where((m, i) => i < most || open.Contains(m.N)).ToList();
        var stay = shown.Select(m => m.N).ToHashSet();
        for (var i = rows.Count - 1; i >= 0; i--)
        {
            if (stay.Contains(rows[i].N)) continue;
            rows.RemoveAt(i);
            list.Children.RemoveAt(i);
        }
        for (var i = 0; i < shown.Count; i++)
        {
            if (i < rows.Count && rows[i].N == shown[i].N) continue;
            var box = Row(shown[i]);
            rows.Insert(i, (shown[i].N, box));
            list.Children.Insert(i, box);
        }
        older.Visibility = messages.Count > most ? Visibility.Visible : Visibility.Collapsed;
    }

    private Expander Row(SocketMessage m)
    {
        var way = m.Sent ? Tr.T("Sent") : Tr.T("Received");
        var arrow = Ui.Text(m.Sent ? "\u2191" : "\u2193");
        AutomationProperties.SetName(arrow, way);
        var line = Ui.Text(m.Line);
        (line.FontFamily, line.FontSize, line.MaxLines, line.TextTrimming) = (new FontFamily("Cascadia Mono, Consolas"), 12, 2, TextTrimming.CharacterEllipsis);
        var about = Ui.Note($"{m.Time.ToLocalTime():T} \u00b7 {m.Detail}");
        if (m.Blocked) about.Foreground = Ui.Brush("SystemFillColorCriticalBrush");
        var box = new Expander
        {
            Header = Ui.Lead(arrow, Ui.Stack(2, line, about)), IsEnabled = m.Opens,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        AutomationProperties.SetName(box, $"{way}, {m.Line}, {m.Detail}");
        box.Expanding += async (_, _) =>
        {
            // Read again each time: it can be gone, and how it is shown can be another.
            box.Content = Ui.Note(Tr.T("Waiting\u2026"));
            UIElement got;
            try
            {
                var body = (await model.Helper.MessageAsync(exchange, m.N)).Parsed;
                got = body is null ? Ui.Note(Tr.T("This message cannot be shown.")) : new ExchangeContents(Tr.T("Message"), body);
            }
            catch (Exception x)
            {
                got = Ui.Info(InfoBarSeverity.Error, "", model.Said(x));
            }
            box.Content = got;
        };
        return box;
    }
}
