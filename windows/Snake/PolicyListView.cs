using Microsoft.UI.Input;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Controls.Primitives;
using Microsoft.UI.Xaml.Input;
using Microsoft.UI.Xaml.Media;
using Microsoft.UI.Xaml.Media.Animation;
using Microsoft.UI.Xaml.Shapes;
using SnakeKit;
using Windows.Foundation;

namespace Snake;

/// The policy list: one card per row (a folder's header or a policy),
/// indented by how deep it sits, so rows of one level line up (a policy
/// starts where a folder's arrow of that level starts). Folders open and
/// close in place, the rows under them sliding; rows and whole folders
/// drag with the mouse or a pen, with a blue drop line whose indent shows
/// how deep the row lands. Where a drop lands follows the rules all the
/// apps share (PolicyTree.Plan, policy-list-rules.md); the arrows on each
/// row do the same moves from the keyboard.
public sealed class PolicyListView : Grid
{
    public const double Indent = 28;
    private const double Gap = 8;

    private readonly PolicyTree tree;
    private readonly StackPanel rows = new() { Spacing = Gap };
    private readonly Canvas overlay = new() { IsHitTestVisible = false };
    private readonly Func<ListRow, UIElement> content;
    private readonly Func<string, bool> isOpen;
    private readonly Action<string, bool> setOpen;
    private readonly Func<ListRow, string?, int, Task> drop;
    private readonly Action<bool> hold;
    private readonly List<(ListRow row, int depth, Border card)> cards = [];
    private readonly Dictionary<Border, double> faint = [];

    /// content(row) makes what a card shows (made anew on each call: a
    /// control cannot sit in two places). drop(row, folder, index) saves a
    /// move; hold(true) keeps the page from redrawing during a drag.
    public PolicyListView(ClientConfig config, Func<ListRow, UIElement> content, Func<string, bool> isOpen, Action<string, bool> setOpen,
        Func<ListRow, string?, int, Task> drop, Action<bool> hold, Func<ListRow, double>? opacity = null)
    {
        tree = new PolicyTree(config);
        this.content = content;
        this.isOpen = isOpen;
        this.setOpen = setOpen;
        this.drop = drop;
        this.hold = hold;
        // Rows below a folder that opens or closes slide to their new place.
        rows.ChildrenTransitions = [new RepositionThemeTransition()];
        Children.Add(rows);
        Children.Add(overlay);
        foreach (var (row, depth) in tree.Shown())
        {
            var card = Card(row, depth);
            if (opacity?.Invoke(row) is { } o and < 1) card.Opacity = faint[card] = o;
            cards.Add((row, depth, card));
            rows.Children.Add(card);
        }
        ShowOpen();
    }

    private Border Card(ListRow row, int depth)
    {
        var card = new Border
        {
            Child = Inner(row),
            Padding = row.IsFolder ? new Thickness(12, 10, 16, 10) : new Thickness(12, 16, 16, 16),
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(1),
            Background = Ui.Brush("CardBackgroundFillColorDefaultBrush"),
            BorderBrush = Ui.Brush("CardStrokeColorDefaultBrush"),
            Margin = new Thickness(depth * Indent, 0, 0, 0),
        };
        card.PointerPressed += (_, e) => Press(row, card, e);
        card.PointerMoved += (_, e) => Moved(card, e);
        card.PointerReleased += (_, e) => _ = Released(card, e);
        card.PointerCaptureLost += (_, _) => Cancel();
        if (row.IsFolder)
            card.DoubleTapped += (_, e) =>
            {
                // The rest of the header, not its buttons.
                if (!InButton(e.OriginalSource as DependencyObject, card)) Toggle(row.Folder!);
            };
        return card;
    }

    /// What a card holds: for a folder, its arrow first, then the content.
    private UIElement Inner(ListRow row)
    {
        if (!row.IsFolder) return content(row);
        var g = new Grid { ColumnSpacing = 8 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var name = row.Folder!;
        var arrow = new Button
        {
            Content = new FontIcon { Glyph = isOpen(name) ? "" : "", FontSize = 12 },
            Width = 28, Height = 28, Padding = new Thickness(0), Background = new SolidColorBrush(Microsoft.UI.Colors.Transparent),
            BorderThickness = new Thickness(0), VerticalAlignment = VerticalAlignment.Center, Tag = "arrow",
        };
        ToolTipService.SetToolTip(arrow, isOpen(name) ? Tr.T("Close the folder") : Tr.T("Open the folder"));
        AutomationProperties(arrow, isOpen(name) ? Tr.F($"Close {name}") : Tr.F($"Open {name}"));
        arrow.Click += (_, _) => Toggle(name);
        g.Children.Add(arrow);
        var rest = content(row);
        Grid.SetColumn((FrameworkElement)rest, 1);
        g.Children.Add(rest);
        return g;
    }

    private static void AutomationProperties(UIElement e, string name) =>
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(e, name);

    private static bool InButton(DependencyObject? d, DependencyObject stop)
    {
        while (d is not null && d != stop)
        {
            if (d is ButtonBase or ToggleSwitch) return true;
            d = VisualTreeHelper.GetParent(d);
        }
        return false;
    }

    /// Opens or closes a folder at once (one click), remembering it.
    private void Toggle(string name)
    {
        var open = !isOpen(name);
        setOpen(name, open);
        foreach (var (row, _, card) in cards)
            if (row.IsFolder && row.Folder == name && card.Child is Grid g && g.Children[0] is Button b)
            {
                ((FontIcon)b.Content).Glyph = open ? "" : "";
                ToolTipService.SetToolTip(b, open ? Tr.T("Close the folder") : Tr.T("Open the folder"));
                AutomationProperties(b, open ? Tr.F($"Close {name}") : Tr.F($"Open {name}"));
            }
        ShowOpen();
    }

    /// Shows a row only when every folder it is in is open.
    private void ShowOpen()
    {
        foreach (var (row, _, card) in cards)
            card.Visibility = tree.PathOf(row).All(isOpen) ? Visibility.Visible : Visibility.Collapsed;
    }

    // Dragging.
    private ListRow? pressed;
    private Point pressAt;
    private bool dragging;
    private ListRow item;
    private List<RowBox> boxes = [];
    private double grab;
    private FrameworkElement? floating;
    private Rectangle? line;
    private Ellipse? ring;
    private DropPlan? plan;
    private ScrollViewer? scroller;

    /// For screenshots: a drag of row held with the pointer on part (0 top,
    /// 1 bottom) of the row over, as if the mouse were there.
    public void ShowDragForPicture(ListRow row, ListRow over, double part)
    {
        var card = cards.FirstOrDefault(c => c.row == row).card;
        var target = cards.FirstOrDefault(c => c.row == over).card;
        if (card is null || target is null) return;
        pressAt = new Point(40, card.TransformToVisual(rows).TransformPoint(new Point(0, 0)).Y + card.ActualHeight / 2);
        Start(row, card);
        var top = target.TransformToVisual(rows).TransformPoint(new Point(0, 0)).Y;
        Follow(top + part * target.ActualHeight);
    }

    private void Press(ListRow row, Border card, PointerRoutedEventArgs e)
    {
        // The router's policies stay in their folder.
        if (tree.Stays(row)) return;
        // Touch scrolls the page; touch moves use the arrows.
        if (e.Pointer.PointerDeviceType == PointerDeviceType.Touch) return;
        if (!e.GetCurrentPoint(card).Properties.IsLeftButtonPressed) return;
        pressed = row;
        pressAt = e.GetCurrentPoint(rows).Position;
        card.CapturePointer(e.Pointer);
    }

    private void Moved(Border card, PointerRoutedEventArgs e)
    {
        if (pressed is not { } row) return;
        var at = e.GetCurrentPoint(rows).Position;
        if (!dragging)
        {
            if (Math.Abs(at.Y - pressAt.Y) < 6 && Math.Abs(at.X - pressAt.X) < 6) return;
            Start(row, card);
        }
        AutoScroll(e);
        Follow(e.GetCurrentPoint(rows).Position.Y);
    }

    private void Start(ListRow row, Border card)
    {
        dragging = true;
        item = row;
        hold(true);
        boxes = cards.Where(c => c.card.Visibility == Visibility.Visible).Select(c =>
        {
            var top = c.card.TransformToVisual(rows).TransformPoint(new Point(0, 0)).Y;
            return new RowBox(c.row, c.depth, top, top + c.card.ActualHeight);
        }).ToList();
        var own = boxes.First(b => b.Row == row);
        grab = pressAt.Y - own.MinY;
        // The dragged row and what is in it stay in place, faint.
        foreach (var c in cards.Where(c => c.row == row || (row.IsFolder && tree.IsInside(c.row, row.Folder!)))) c.card.Opacity = 0.35;
        // The row that follows the pointer: its content, no background.
        floating = new Border
        {
            Child = Inner(row), Padding = card.Padding, Width = card.ActualWidth, Opacity = 0.9,
        };
        Canvas.SetLeft(floating, card.Margin.Left);
        overlay.Children.Add(floating);
        var accent = Ui.Brush("AccentFillColorDefaultBrush");
        line = new Rectangle { Height = 2, Fill = accent };
        ring = new Ellipse { Width = 8, Height = 8, Stroke = accent, StrokeThickness = 2 };
        overlay.Children.Add(line);
        overlay.Children.Add(ring);
        scroller = FindScroller();
    }

    private void Follow(double y)
    {
        if (floating is null || line is null || ring is null) return;
        Canvas.SetTop(floating, y - grab);
        plan = tree.Plan(item, boxes, y);
        line.Opacity = ring.Opacity = plan is null ? 0 : 1;
        if (plan is null) return;
        // Rows have a gap between them: the line sits in the middle of it.
        var lineY = boxes.Any(b => b.MinY == plan.LineY) ? plan.LineY - Gap / 2 : plan.LineY + Gap / 2;
        var x = plan.Depth * Indent;
        Canvas.SetLeft(ring, x);
        Canvas.SetTop(ring, lineY - 4);
        Canvas.SetLeft(line, x + 8);
        Canvas.SetTop(line, lineY - 1);
        line.Width = Math.Max(0, rows.ActualWidth - x - 8);
    }

    /// Near the top or bottom of the page the page scrolls.
    private void AutoScroll(PointerRoutedEventArgs e)
    {
        if (scroller is null) return;
        var y = e.GetCurrentPoint(scroller).Position.Y;
        var by = y < 48 ? -18 : y > scroller.ActualHeight - 48 ? 18 : 0;
        if (by != 0) scroller.ChangeView(null, scroller.VerticalOffset + by, null, true);
    }

    private ScrollViewer? FindScroller()
    {
        DependencyObject? d = this;
        while (d is not null && d is not ScrollViewer) d = VisualTreeHelper.GetParent(d);
        return d as ScrollViewer;
    }

    private async Task Released(Border card, PointerRoutedEventArgs e)
    {
        var was = dragging ? plan : null;
        var row = item;
        card.ReleasePointerCapture(e.Pointer);
        Cancel();
        if (was is { Moves: true }) await drop(row, was.Folder, was.Index);
    }

    private void Cancel()
    {
        var wasDragging = dragging;
        pressed = null;
        dragging = false;
        plan = null;
        overlay.Children.Clear();
        floating = null;
        line = null;
        ring = null;
        if (!wasDragging) return;
        foreach (var c in cards) c.card.Opacity = faint.GetValueOrDefault(c.card, 1);
        hold(false);
    }
}
