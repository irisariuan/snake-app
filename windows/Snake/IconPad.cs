using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// All 64 icons to press, and the ones pressed so far (PairEntry says how
/// many the other side shows). Drawn once: 64
/// drawings are too many to make again at every press.
internal sealed class IconPad
{
    private const int Columns = 9;
    public Grid Keys { get; } = new() { ColumnSpacing = 4, RowSpacing = 4 };
    public StackPanel Slots { get; } = new() { Spacing = 6 };
    private readonly StackPanel row = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
    /// Says the same in words. A screen reader reads each change of it:
    /// a panel has no automation peer to name.
    private readonly TextBlock said = Ui.Note("");

    public IconPad(Action<int> pressed)
    {
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetLiveSetting(said, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
        Slots.Children.Add(row);
        Slots.Children.Add(said);
        for (var c = 0; c < Columns; c++) Keys.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        for (var n = 0; n < PairingIcons.All.Length; n++)
        {
            var number = n;
            var name = PairingIcons.All[n].Name;
            var cell = new StackPanel { Spacing = 2 };
            cell.Children.Add(Ui.PairingIcon(n, 26));
            cell.Children.Add(new TextBlock { Text = name, FontSize = 10, TextAlignment = TextAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis });
            var key = new Button { Content = cell, Padding = new Thickness(1, 5, 1, 4), HorizontalAlignment = HorizontalAlignment.Stretch };
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(key, name);
            ToolTipService.SetToolTip(key, name);
            key.Click += (_, _) => pressed(number);
            if (n % Columns == 0) Keys.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
            Grid.SetRow(key, n / Columns);
            Grid.SetColumn(key, n % Columns);
            Keys.Children.Add(key);
        }
    }

    public void Show(PairEntry entry)
    {
        row.Children.Clear();
        for (var i = 0; i < entry.Count; i++)
        {
            var filled = i < entry.Numbers.Count;
            row.Children.Add(new Border
            {
                Width = 44, Height = 44, CornerRadius = new CornerRadius(4), BorderThickness = new Thickness(1),
                BorderBrush = Ui.Brush(i == entry.Numbers.Count ? "AccentFillColorDefaultBrush" : "ControlStrokeColorDefaultBrush"),
                Child = filled
                    ? Ui.PairingIcon(entry.Numbers[i], 28)
                    : new TextBlock { Text = $"{i + 1}", Foreground = Ui.Brush("TextFillColorSecondaryBrush"), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
            });
        }
        var text = Tr.F($"Entered {entry.Numbers.Count} of {entry.Count}") + (entry.Numbers.Count > 0 ? ": " + string.Join(", ", entry.Numbers.Select(n => PairingIcons.All[n].Name)) : "");
        if (said.Text != text)
        {
            said.Text = text;
            Microsoft.UI.Xaml.Automation.Peers.FrameworkElementAutomationPeer.FromElement(said)?.RaiseAutomationEvent(Microsoft.UI.Xaml.Automation.Peers.AutomationEvents.LiveRegionChanged);
        }
        foreach (var key in Keys.Children) ((Button)key).IsEnabled = !entry.IsFull;
    }
}
