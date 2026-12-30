using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using SnakeKit;

namespace Snake;

/// The way of a policy's, an exit's or a tunnel's connections, drawn from
/// this computer to the last server: which servers are skipped, and why the
/// others are not. Read again while it is open.
public static class PathDialog
{
    /// query: NetworkPath.OfPolicy, OfExit or OfTunnel. name: the policy's, the exit's or the tunnel's.
    public static async Task Show(AppModel model, XamlRoot root, string query, string name)
    {
        var shown = Ui.Stack(12, Ui.Text(Tr.T("Finding the path\u2026")));
        var problem = new InfoBar { IsClosable = false, IsOpen = false, Severity = InfoBarSeverity.Error, Title = Tr.T("Could not find the path") };
        var dialog = Editors.Dialog(root, Tr.F($"Path of \u201c{name}\u201d"), Ui.Stack(12, problem, shown), 480);
        dialog.PrimaryButtonText = "";
        dialog.CloseButtonText = Tr.T("Close");
        dialog.DefaultButton = ContentDialogButton.Close;
        using var closed = new CancellationTokenSource();
        async Task Look()
        {
            var last = "";
            while (!closed.IsCancellationRequested)
            {
                try
                {
                    var path = await model.Helper.PathAsync(query, closed.Token);
                    if (closed.IsCancellationRequested) return;
                    problem.IsOpen = false;
                    var now = Json.Write(path);
                    if (now != last)
                    {
                        last = now;
                        shown.Children.Clear();
                        foreach (var x in Draw(model, path)) shown.Children.Add(x);
                    }
                }
                catch (OperationCanceledException) when (closed.IsCancellationRequested) { return; }
                catch (Exception e)
                {
                    if (closed.IsCancellationRequested) return;
                    if (last == "") shown.Children.Clear();
                    (problem.Message, problem.IsOpen) = (model.Said(e), true);
                }
                try { await MainWindow.Main.Round(5000, closed.Token); }
                catch (OperationCanceledException) { return; }
            }
        }
        dialog.Opened += (_, _) => _ = Look();
        await Ui.InTurn(dialog);
        closed.Cancel();
    }

    private static IEnumerable<UIElement> Draw(AppModel model, NetworkPath path)
    {
        if (path.Text.Length > 0) yield return Ui.Text(Tr.Said(path.Text).ControlsShown());
        if (path.Hops.Count == 0) yield break;
        var chain = new StackPanel();
        chain.Children.Add(Step(model.HereFirst, null, path.Hops[0]));
        for (var i = 0; i < path.Hops.Count; i++) chain.Children.Add(Step(path.Hops[i].Name.ControlsShown(), path.Hops[i], i + 1 < path.Hops.Count ? path.Hops[i + 1] : null));
        yield return chain;
        yield return Ui.Note(Tr.T("The servers your connections pass, in order. With fast hop, Snake connects straight to the last one it can and skips those before it."));
    }

    /// One server, with the line to the next: green where servers are skipped.
    private static Grid Step(string name, PathHop? hop, PathHop? next)
    {
        var green = Ui.Brush("SystemFillColorSuccessBrush");
        var quiet = Ui.Brush("TextFillColorTertiaryBrush");
        var icon = Ui.Icon(hop is null ? Ui.Glyph.Computer : hop.Kind == "router" ? Ui.Glyph.Network : Ui.Glyph.Server, 20);
        if (hop?.IsStraight == true) icon.Foreground = green;
        if (hop?.IsSkipped == true) icon.Foreground = quiet;
        var mark = new Grid { Width = 28, RowSpacing = 4 };
        mark.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        mark.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        mark.Children.Add(icon);
        if (next is not null)
        {
            var line = new Border
            {
                Width = 2, MinHeight = 14, CornerRadius = new CornerRadius(1), HorizontalAlignment = HorizontalAlignment.Center, Margin = new Thickness(0, 0, 0, 4),
                Background = hop?.IsSkipped == true || next.IsSkipped ? green : quiet,
            };
            Grid.SetRow(line, 1);
            mark.Children.Add(line);
        }
        var title = Ui.Heading(name);
        title.TextWrapping = TextWrapping.Wrap;
        if (hop?.IsSkipped == true) title.Foreground = Ui.Brush("TextFillColorSecondaryBrush");
        var says = Ui.Stack(2, title);
        if (hop is not null)
        {
            var state = Ui.Text(hop.StateText);
            state.Foreground = hop.IsStraight ? green : Ui.Brush("TextFillColorSecondaryBrush");
            says.Children.Add(state);
            foreach (var note in hop.Notes) says.Children.Add(Ui.Note(Tr.Said(note).ControlsShown()));
        }
        says.Margin = new Thickness(0, 0, 0, next is null ? 0 : 14);
        var g = new Grid { ColumnSpacing = 12 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.Children.Add(mark);
        Grid.SetColumn(says, 1);
        g.Children.Add(says);
        return g;
    }

    /// The button that opens it, for a row of a list.
    public static Button Button(string name, Action open, bool can = true)
    {
        var b = Ui.Button("", null, open);
        b.Content = Ui.Icon(Ui.Glyph.Network, 14);
        b.IsEnabled = can;
        ToolTipService.SetToolTip(b, Tr.T("Show path"));
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, Tr.F($"Path of \u201c{name}\u201d"));
        return b;
    }
}
