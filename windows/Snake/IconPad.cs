using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using SnakeKit;

namespace Snake;

/// All 64 icons to press, in their groups, the colours if they have any,
/// and the ones pressed so far (PairEntry says how many the other side
/// shows). The icons are drawn once: 64 drawings are too many to make again
/// at every press. Names are for screen readers only.
internal sealed class IconPad
{
    /// A tile, so that two groups fit beside each other in a dialog.
    private const double Tile = 29;
    public Grid Keys { get; } = new() { ColumnSpacing = 22, RowSpacing = 8, HorizontalAlignment = HorizontalAlignment.Left };
    public StackPanel Colors { get; } = new() { Orientation = Orientation.Horizontal, Spacing = 8 };
    public StackPanel Slots { get; } = new() { Spacing = 6 };
    private readonly StackPanel row = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    /// How many there are. A screen reader reads each change of it, with
    /// the names: a panel has no automation peer to name.
    private readonly TextBlock said = Ui.Note("");
    private string named = "";
    private readonly List<(Button Key, Grid Tile, int Number)> keys = [];
    /// The colour of all the tiles, and of what is drawn on them.
    private readonly SolidColorBrush tile = new(), ink = new();
    private int? color;

    /// colored: the person chose this colour; null for icons without colours.
    public IconPad(Action<int> pressed, Action<int>? colored = null)
    {
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetLiveSetting(said, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        Slots.Children.Add(row);
        Slots.Children.Add(said);
        for (var c = 0; c < 2; c++) Keys.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        for (var g = 0; g < PairingGroup.All.Length; g++)
        {
            var group = PairingGroup.All[g];
            var icons = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 1 };
            foreach (var n in group.Icons)
            {
                var drawn = colored is null ? Ui.PairingTile(n, null, Tile) : Ui.PairingTile(n, PairColor.All[0].Mark, tile, ink, Tile);
                var key = new Button { Content = drawn, Padding = new Thickness(1.5), BorderThickness = new Thickness(0), Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), MinWidth = 0, MinHeight = 0 };
                key.Click += (_, _) => pressed(n);
                keys.Add((key, drawn, n));
                icons.Children.Add(key);
            }
            var cell = new StackPanel { Spacing = 2 };
            cell.Children.Add(new TextBlock { Text = group.Name, Style = Ui.Style("CaptionTextBlockStyle"), Foreground = Ui.Brush("TextFillColorSecondaryBrush") });
            cell.Children.Add(icons);
            if (g % 2 == 0) Keys.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetRow(cell, g / 2);
            Grid.SetColumn(cell, g % 2);
            Keys.Children.Add(cell);
        }
        if (colored is null)
        {
            foreach (var k in keys) Name(k.Key, new PairPick(k.Number).Name);
            return;
        }
        for (var c = 0; c < PairColor.All.Length; c++)
        {
            var number = c;
            var paint = PairColor.All[c];
            var dot = new Grid { Width = 32, Height = 32, CornerRadius = new CornerRadius(16), Background = new SolidColorBrush(Ui.Rgb(paint.Tile)) };
            dot.Children.Add(Ui.PairingIcon(paint.Mark, 13, new SolidColorBrush(Ui.Rgb(paint.Ink))));
            // Its own ring: the button's border changes under the pointer.
            var ring = new Border { Child = dot, Padding = new Thickness(2), BorderThickness = new Thickness(2.5), CornerRadius = new CornerRadius(20.5) };
            var choose = new Button { Content = ring, Padding = new Thickness(0), BorderThickness = new Thickness(0), CornerRadius = new CornerRadius(20.5), Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent), MinWidth = 0, MinHeight = 0 };
            Name(choose, paint.Mark.Name);
            choose.Click += (_, _) => colored(number);
            Colors.Children.Add(choose);
        }
    }

    public void Show(PairEntry entry)
    {
        if (entry.Color is { } now && now != color) Paint(now);
        row.Children.Clear();
        for (var i = 0; i < entry.Count; i++)
        {
            row.Children.Add(i < entry.Picks.Count
                ? Ui.PairingTile(entry.Picks[i].N, PairColor.Number(entry.Picks[i].Color), 44)
                : new Border
                {
                    Width = 44, Height = 44, CornerRadius = new CornerRadius(9), BorderThickness = new Thickness(i == entry.Picks.Count ? 2 : 1),
                    BorderBrush = Ui.Brush(i == entry.Picks.Count ? "AccentFillColorDefaultBrush" : "ControlStrokeColorDefaultBrush"),
                });
        }
        var count = Tr.F($"Entered {entry.Picks.Count} of {entry.Count}");
        var text = count + (entry.Picks.Count > 0 ? ": " + string.Join(", ", entry.Picks.Select(p => p.Name)) : "");
        if (named != text)
        {
            named = text;
            said.Text = count;
            Name(said, text);
            Microsoft.UI.Xaml.Automation.Peers.FrameworkElementAutomationPeer.FromElement(said)?.RaiseAutomationEvent(Microsoft.UI.Xaml.Automation.Peers.AutomationEvents.LiveRegionChanged);
        }
        foreach (var k in keys) k.Key.IsEnabled = !entry.IsFull;
        foreach (var c in Colors.Children) ((Button)c).IsEnabled = !entry.IsFull;
        // The tiles have their own colours, which stay when a button is off.
        Keys.Opacity = Colors.Opacity = entry.IsFull ? 0.5 : 1;
    }

    /// All icons in the colour chosen now.
    private void Paint(int chosen)
    {
        color = chosen;
        var paint = PairColor.All[chosen];
        tile.Color = Ui.Rgb(paint.Tile);
        ink.Color = Ui.Rgb(paint.Ink);
        foreach (var k in keys)
        {
            k.Tile.Children.RemoveAt(k.Tile.Children.Count - 1);
            k.Tile.Children.Add(Ui.PairingMark(paint.Mark, ink, Tile));
            Name(k.Key, new PairPick(k.Number, chosen).Name);
        }
        for (var c = 0; c < Colors.Children.Count; c++)
        {
            var choose = (Button)Colors.Children[c];
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetItemStatus(choose, c == chosen ? Tr.T("Chosen") : "");
            ((Border)choose.Content).BorderBrush = c == chosen ? Ui.Brush("TextFillColorPrimaryBrush") : new SolidColorBrush(Microsoft.UI.Colors.Transparent);
        }
    }

    private static void Name(DependencyObject element, string name) => Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(element, name);
}
