using Microsoft.UI.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Tr = SnakeKit.Tr;

namespace Snake;

/// Small builders for the pages, so they read as content. Colors and
/// text styles come from the system's theme resources, so the app
/// follows light and dark mode and the accent color.
public static class Ui
{
    /// As it is now: it stays when Windows changes between light and dark. For what
    /// is not built again then, such as a dialog, use Ink.
    public static Brush Brush(string key) => (Brush)Application.Current.Resources[key];

    public static Style Style(string key) => (Style)Application.Current.Resources[key];

    /// Gives a text, an icon or another part a colour of the system that follows light and dark mode.
    public static T Ink<T>(this T on, string brush, string property = "Foreground") where T : FrameworkElement
    {
        var style = Following(typeof(T).Name, (property, brush));
        style.BasedOn = on.Style;
        on.Style = style;
        return on;
    }

    /// A style whose colours follow light and dark mode: code can only take a colour as it is now.
    private static Style Following(string type, params (string Property, string Brush)[] colours) => (Style)Microsoft.UI.Xaml.Markup.XamlReader.Load(
        $"<Style xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" TargetType=\"{type}\">"
        + string.Concat(colours.Select(c => $"<Setter Property=\"{c.Property}\" Value=\"{{ThemeResource {c.Brush}}}\"/>")) + "</Style>");

    private static readonly Lazy<Style> NoteStyle = new(() =>
    {
        var style = Following("TextBlock", ("Foreground", "TextFillColorSecondaryBrush"));
        style.BasedOn = Style("CaptionTextBlockStyle");
        return style;
    });

    private static readonly Lazy<Style> CardStyle = new(() => Following("Border", ("Background", "CardBackgroundFillColorDefaultBrush"), ("BorderBrush", "CardStrokeColorDefaultBrush")));

    /// After a change between light and dark. A RichEditBox never raises ActualThemeChanged, and
    /// puts all its text in one colour then: this comes after that.
    public static void ThemeChanged(RichEditBox box, Action then) =>
        box.RegisterPropertyChangedCallback(Control.ForegroundProperty, (_, _) => box.DispatcherQueue.TryEnqueue(Microsoft.UI.Dispatching.DispatcherQueuePriority.Low, () => then()));

    /// Segoe Fluent Icons code points (Microsoft's icon font table).
    public static class Glyph
    {
        public const string Search = "\uE721", Home = "\uE80F", Shield = "\uEA18", Vpn = "\uE705", Network = "\uE968", History = "\uE81C",
            Repair = "\uE90F", Add = "\uE710", Delete = "\uE74D", Edit = "\uE70F", Refresh = "\uE72C", OpenFile = "\uE8E5",
            Completed = "\uE930", Error = "\uE783", Warning = "\uE7BA", Blocked = "\uECE4", Globe = "\uE774", Link = "\uE71B",
            Pause = "\uE769", Play = "\uE768", Skipped = "\uE711", Lock = "\uE72E", Check = "\uE73E", List = "\uEA37", Diagnostic = "\uE9D9", Save = "\uE74E",
            Server = "\uEB77", Devices = "\uE772", Television = "\uE7F4", Computer = "\uE977", Code = "\uE943";
    }

    public static FontIcon Icon(string glyph, double size = 16) => new() { Glyph = glyph, FontSize = size };

    public static TextBlock Title(string text) => new() { Text = text, Style = Style("TitleTextBlockStyle"), Margin = new Thickness(0, 0, 0, 4) };

    public static TextBlock Heading(string text) => new() { Text = text, Style = Style("BodyStrongTextBlockStyle") };

    public static TextBlock Text(string text) => new() { Text = text, TextWrapping = TextWrapping.Wrap };

    public static Visibility Shown(bool shown) => shown ? Visibility.Visible : Visibility.Collapsed;

    /// Smaller, quieter text for explanations.
    public static TextBlock Note(string text) => new()
    {
        Text = text, TextWrapping = TextWrapping.Wrap, Style = NoteStyle.Value,
    };

    public static TextBlock Big(string text) => new() { Text = text, FontSize = 28, FontWeight = FontWeights.SemiBold };

    /// A card: the rounded panel Windows 11 groups settings in.
    public static Border Card(params UIElement[] children)
    {
        var stack = new StackPanel { Spacing = 8 };
        foreach (var c in children) stack.Children.Add(c);
        return new Border
        {
            Child = stack,
            Padding = new Thickness(16),
            CornerRadius = new CornerRadius(8),
            BorderThickness = new Thickness(1),
            Style = CardStyle.Value,
        };
    }

    /// A row with a label on the left and something on the right.
    public static Grid Row(UIElement left, UIElement? right)
    {
        var g = new Grid { ColumnSpacing = 12 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.Children.Add(left);
        if (right is FrameworkElement r)
        {
            r.VerticalAlignment = VerticalAlignment.Center;
            Grid.SetColumn(r, 1);
            g.Children.Add(r);
        }
        return g;
    }

    /// A box for names, addresses and patterns: nothing typed is changed.
    internal static TextBox Typed(string header, string text, string placeholder = "", double height = 0)
    {
        var box = new TextBox
        {
            Header = header, PlaceholderText = placeholder, IsSpellCheckEnabled = false, IsTextPredictionEnabled = false,
            AcceptsReturn = height > 0, MinHeight = height, FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas"),
        };
        // After AcceptsReturn: a box for one line cuts the text at its first line.
        box.Text = text;
        return box;
    }

    public static StackPanel Stack(double spacing, params UIElement[] children)
    {
        var s = new StackPanel { Spacing = spacing };
        foreach (var c in children) s.Children.Add(c);
        return s;
    }

    public static StackPanel Across(double spacing, params UIElement[] children)
    {
        var s = new StackPanel { Spacing = spacing, Orientation = Orientation.Horizontal };
        foreach (var c in children) s.Children.Add(c);
        return s;
    }

    /// Everything put into an element by code, from the top: also what is
    /// hidden (another tab), but not the parts of a control's own template.
    /// whole: the elements that are not looked into.
    public static IEnumerable<FrameworkElement> Inside(object? from, Func<FrameworkElement, bool>? whole = null)
    {
        if (from is not FrameworkElement e) yield break;
        yield return e;
        if (whole?.Invoke(e) == true) yield break;
        IEnumerable<object?> under = e switch
        {
            Panel p => p.Children,
            Border b => [b.Child],
            UserControl u => [u.Content],
            ContentControl c => [c.Content],
            _ => [],
        };
        foreach (var part in under)
            foreach (var x in Inside(part, whole)) yield return x;
    }

    /// Puts text on the clipboard.
    public static void Copy(string text)
    {
        var data = new Windows.ApplicationModel.DataTransfer.DataPackage();
        data.SetText(text);
        Windows.ApplicationModel.DataTransfer.Clipboard.SetContent(data);
    }

    /// Puts text on the clipboard, but not in its history or on the
    /// person's other devices.
    public static void CopyPrivately(string text)
    {
        var data = new Windows.ApplicationModel.DataTransfer.DataPackage();
        data.SetText(text);
        Windows.ApplicationModel.DataTransfer.Clipboard.SetContentWithOptions(data,
            new Windows.ApplicationModel.DataTransfer.ClipboardContentOptions { IsAllowedInHistory = false, IsRoamable = false });
    }

    /// A value shown in full, selectable, with a Copy button beside it.
    public static UIElement Copyable(string label, string value)
    {
        var text = new TextBlock { Text = value, IsTextSelectionEnabled = true, TextWrapping = TextWrapping.Wrap, FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas") };
        return Stack(4, Note(label), Row(text, Button(Tr.T("Copy"), null, () => Copy(value))));
    }

    /// How wide a line of body text is, for columns sized to their content.
    public static double TextWidth(string text)
    {
        var t = new TextBlock { Text = text };
        t.Measure(new Windows.Foundation.Size(double.PositiveInfinity, double.PositiveInfinity));
        return Math.Ceiling(t.DesiredSize.Width);
    }

    /// An icon with text beside it; the text wraps in the room that is left.
    public static Grid Lead(FrameworkElement icon, FrameworkElement text)
    {
        var g = new Grid { ColumnSpacing = 12 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        icon.VerticalAlignment = VerticalAlignment.Center;
        text.VerticalAlignment = VerticalAlignment.Center;
        g.Children.Add(icon);
        Grid.SetColumn(text, 1);
        g.Children.Add(text);
        return g;
    }

    /// A label with one or two lines.
    public static StackPanel Label(string title, string? detail = null, SnakeKit.SnakeyProtocol? protocol = null, string? more = null, bool bad = false)
    {
        var s = new StackPanel { Spacing = 2, VerticalAlignment = VerticalAlignment.Center };
        s.Children.Add(Text(title));
        if (!string.IsNullOrEmpty(detail))
            s.Children.Add(protocol is { } p ? WithProtocol(p, Note(detail), 12, Brush("TextFillColorSecondaryBrush")) : Note(detail));
        if (!string.IsNullOrEmpty(more))
        {
            var note = Note(more);
            if (bad) note.Ink("SystemFillColorCriticalBrush");
            s.Children.Add(note);
        }
        return s;
    }

    /// A snakey protocol's icon (assets/protocols): a PathIcon with the
    /// icon's path data (32 x 32), scaled by a Viewbox. A PathIcon paints
    /// in its Foreground, by default the theme's text colour, so the icon
    /// follows light and dark mode. Pass the brush of the text beside it
    /// when that text is not the default colour.
    public static Viewbox ProtocolIcon(SnakeKit.SnakeyProtocol p, double size = 16, Brush? foreground = null)
    {
        var icon = (PathIcon)Microsoft.UI.Xaml.Markup.XamlReader.Load(
            $"<PathIcon xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" Width=\"32\" Height=\"32\" Data=\"{SnakeKit.ProtocolIconData.IconPath(p)}\"/>");
        if (foreground is not null) icon.Foreground = foreground;
        return new Viewbox { Width = size, Height = size, Child = icon, VerticalAlignment = VerticalAlignment.Center };
    }

    /// The colour 0xRRGGBB.
    public static Windows.UI.Color Rgb(uint c) => Windows.UI.Color.FromArgb(255, (byte)(c >> 16), (byte)(c >> 8), (byte)c);

    /// A pairing icon on its tile: in its colour, with that colour's mark
    /// in the corner, or without a colour.
    public static Grid PairingTile(int n, SnakeKit.PairColor? color, double size) =>
        PairingTile(n, color?.Mark, color is null ? Brush("ControlFillColorSecondaryBrush") : new SolidColorBrush(Rgb(color.Tile)), color is null ? Brush("TextFillColorPrimaryBrush") : new SolidColorBrush(Rgb(color.Ink)), size);

    /// The same with brushes that the caller may change later.
    public static Grid PairingTile(int n, SnakeKit.PairingIcon? mark, Brush tile, Brush ink, double size)
    {
        var g = new Grid { Width = size, Height = size, CornerRadius = new CornerRadius(size * 0.2), Background = tile };
        var icon = PairingIcon(SnakeKit.PairingIcons.Number(n), size * (mark is null ? 0.72 : 0.66), ink);
        if (mark is not null)
        {
            (icon.HorizontalAlignment, icon.VerticalAlignment) = (HorizontalAlignment.Left, VerticalAlignment.Top);
            icon.Margin = new Thickness(size * 0.08, size * 0.06, 0, 0);
        }
        g.Children.Add(icon);
        if (mark is not null) g.Children.Add(PairingMark(mark, ink, size));
        return g;
    }

    /// The mark in the corner of a tile of this size.
    public static Viewbox PairingMark(SnakeKit.PairingIcon mark, Brush ink, double size)
    {
        var m = PairingIcon(mark, size * 0.24, ink);
        (m.HorizontalAlignment, m.VerticalAlignment) = (HorizontalAlignment.Right, VerticalAlignment.Bottom);
        m.Margin = new Thickness(0, 0, size * 0.07, size * 0.07);
        return m;
    }

    /// One of the 64 pairing icons (the person's drawings, SnakeKit
    /// PairingIconData.cs) or a colour's mark in a size x size box.
    public static Viewbox PairingIcon(SnakeKit.PairingIcon? icon, double size, Brush brush)
    {
        var canvas = new Canvas { Width = 32, Height = 32 };
        foreach (var s in icon?.Shapes ?? [])
        {
            var path = (Microsoft.UI.Xaml.Shapes.Path)Microsoft.UI.Xaml.Markup.XamlReader.Load(
                $"<Path xmlns=\"http://schemas.microsoft.com/winfx/2006/xaml/presentation\" Data=\"{s.Markup}\"/>");
            if (s.Paint == SnakeKit.PairPaint.Stroke)
            {
                path.Stroke = brush;
                path.StrokeThickness = s.Width;
                path.StrokeStartLineCap = PenLineCap.Round;
                path.StrokeEndLineCap = PenLineCap.Round;
                path.StrokeLineJoin = PenLineJoin.Round;
            }
            else path.Fill = brush;
            canvas.Children.Add(path);
        }
        return new Viewbox { Width = size, Height = size, Child = canvas };
    }

    /// The protocol's icon in front of a text that names it; the text
    /// still wraps.
    public static Grid WithProtocol(SnakeKit.SnakeyProtocol p, FrameworkElement text, double size = 16, Brush? foreground = null)
    {
        var g = new Grid { ColumnSpacing = 6 };
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = GridLength.Auto });
        g.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
        var icon = ProtocolIcon(p, size, foreground);
        icon.VerticalAlignment = VerticalAlignment.Top;
        icon.Margin = new Thickness(0, 2, 0, 0);
        g.Children.Add(icon);
        text.VerticalAlignment = VerticalAlignment.Center;
        Grid.SetColumn(text, 1);
        g.Children.Add(text);
        return g;
    }

    public static Button Button(string text, string? glyph, Action click, bool accent = false)
    {
        var b = new Button();
        if (glyph is null) b.Content = text;
        else b.Content = Across(8, Icon(glyph, 14), new TextBlock { Text = text });
        if (accent) b.Style = Style("AccentButtonStyle");
        b.Click += (_, _) => click();
        return b;
    }

    public static InfoBar Info(InfoBarSeverity severity, string title, string message, UIElement? action = null)
    {
        var bar = new InfoBar { Severity = severity, Title = title, Message = message, IsOpen = true, IsClosable = false };
        if (action is Microsoft.UI.Xaml.Controls.Primitives.ButtonBase b) bar.ActionButton = b;
        return bar;
    }

    /// A scrolling page body with the usual margins.
    public static ScrollViewer Page(StackPanel content)
    {
        content.Spacing = 12;
        content.Padding = new Thickness(36, 24, 36, 36);
        content.MaxWidth = 1000;
        content.HorizontalAlignment = HorizontalAlignment.Stretch;
        return new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto };
    }

    public static async Task<bool> Confirm(XamlRoot root, string title, string message, string yes)
    {
        var d = new ContentDialog
        {
            XamlRoot = root, Title = title, Content = Text(message), PrimaryButtonText = yes, CloseButtonText = Tr.T("Cancel"),
            DefaultButton = ContentDialogButton.Close,
        };
        return await InTurn(d) == ContentDialogResult.Primary;
    }

    /// still: asked when its turn comes; a message that is no longer true is not shown.
    public static async Task Tell(XamlRoot root, string title, string message, Func<bool>? still = null)
    {
        var d = new ContentDialog { XamlRoot = root, Title = title, Content = Text(message), CloseButtonText = "OK" };
        await InTurn(d, still);
    }

    /// A change that was refused after its editor closed. True: edit again.
    public static async Task<bool> Refused(XamlRoot root, string title, string message)
    {
        var d = new ContentDialog
        {
            XamlRoot = root, Title = title, Content = Text(message), PrimaryButtonText = Tr.T("Edit again"), CloseButtonText = "OK",
            DefaultButton = ContentDialogButton.Primary,
        };
        return await InTurn(d) == ContentDialogResult.Primary;
    }

    private static readonly SemaphoreSlim turn = new(1, 1);
    private static ContentDialog? open;

    /// Dialogs shown now or waiting for their turn.
    public static int InLine { get; private set; }

    /// Shows a dialog once the one before it is closed: a window shows
    /// one ContentDialog at a time, and a second one would fail. Never
    /// call it from inside an open dialog and wait for it there.
    public static async Task<ContentDialogResult> InTurn(ContentDialog d, Func<bool>? still = null)
    {
        InLine++;
        await turn.WaitAsync();
        try
        {
            if (still?.Invoke() == false) return ContentDialogResult.None;
            open = d;
            return await d.ShowAsync();
        }
        finally
        {
            open = null;
            InLine--;
            turn.Release();
        }
    }

    /// Says in the open dialog's title, if there is one, that a question
    /// waits for it to be closed.
    public static void AskToClose()
    {
        var ask = Tr.T(" (close this first)");
        if (open is { Title: string title } && !title.EndsWith(ask)) open.Title = title + ask;
    }

    /// A dialog's title as it was before AskToClose.
    public static object WithoutAsk(object title)
    {
        var ask = Tr.T(" (close this first)");
        return title is string s && s.EndsWith(ask) ? s[..^ask.Length] : title;
    }
}
