using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using Windows.Graphics;

namespace Snake;

/// The window: Windows 11's own title bar control and navigation pane
/// on a Mica backdrop, with the pages on the right.
public sealed class MainWindow : Window
{
    private readonly AppModel model;
    private readonly NavigationView nav;
    private readonly Dictionary<string, Func<UIElement>> pages;
    private readonly NavigationViewItem helperItem;
    private readonly InfoBadge helperBadge = new() { Value = 1 };

    public MainWindow(AppModel model)
    {
        this.model = model;
        Title = "Snake";
        var plain = Environment.GetEnvironmentVariable("SNAKE_TEST") == "plain";
        if (!plain) SystemBackdrop = new MicaBackdrop();
        ExtendsContentIntoTitleBar = !plain;
        var icon = Path.Combine(AppContext.BaseDirectory, "Assets", "Snake.ico");
        if (File.Exists(icon)) AppWindow.SetIcon(icon);
        AppWindow.Resize(new SizeInt32(1120, 760));

        var titleBar = new TitleBar { Title = "Snake", Subtitle = model.Demo ? "Sample data" : "" };
        if (File.Exists(icon)) titleBar.IconSource = new ImageIconSource { ImageSource = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(icon)) };
        if (!plain) SetTitleBar(titleBar);

        pages = new()
        {
            ["overview"] = () => new OverviewPage(model, Show),
            ["policies"] = () => new PoliciesPage(model, this),
            ["tunnels"] = () => new TunnelsPage(model, this),
            ["router"] = () => new RouterPage(model),
            ["activity"] = () => new ActivityPage(model),
            ["helper"] = () => new HelperPage(model),
        };
        nav = new NavigationView
        {
            IsBackButtonVisible = NavigationViewBackButtonVisible.Collapsed,
            IsSettingsVisible = false,
            PaneDisplayMode = NavigationViewPaneDisplayMode.Left,
            OpenPaneLength = 220,
            IsPaneToggleButtonVisible = false,
        };
        nav.MenuItems.Add(Item("Overview", "overview", Ui.Glyph.Home));
        nav.MenuItems.Add(Item("Policies", "policies", Ui.Glyph.Shield));
        nav.MenuItems.Add(Item("Tunnels", "tunnels", Ui.Glyph.Vpn));
        nav.MenuItems.Add(Item("Router", "router", Ui.Glyph.Network));
        nav.MenuItems.Add(Item("Activity", "activity", Ui.Glyph.History));
        helperItem = Item("Helper", "helper", Ui.Glyph.Repair);
        nav.FooterMenuItems.Add(helperItem);
        nav.SelectionChanged += (_, e) =>
        {
            if (e.SelectedItem is NavigationViewItem { Tag: string tag }) nav.Content = pages[tag]();
        };

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        if (!plain) root.Children.Add(titleBar);
        Grid.SetRow(nav, 1);
        root.Children.Add(nav);
        Content = root;

        model.Changed += () =>
        {
            // A mark on "Helper" when it needs the person: not running,
            // or older than the one this app carries.
            var needs = !model.Demo && (model.HelperMissing || model.UpdateNeeded);
            helperItem.InfoBadge = needs ? helperBadge : null;
        };
        model.Start();
        // SNAKE_PAGE opens a page directly (used for screenshots).
        // The navigation view refuses a selection before it is loaded.
        var test = Environment.GetEnvironmentVariable("SNAKE_TEST");
        if (test == "text") pages["overview"] = () => new TextBlock { Text = "test" };
        if (test != "empty") nav.Loaded += (_, _) => Show(Environment.GetEnvironmentVariable("SNAKE_PAGE") ?? "overview");
    }

    private static NavigationViewItem Item(string text, string tag, string glyph) =>
        new() { Content = text, Tag = tag, Icon = Ui.Icon(glyph) };

    /// Opens a page by its name.
    public void Show(string page)
    {
        var all = nav.MenuItems.Concat(nav.FooterMenuItems).OfType<NavigationViewItem>();
        nav.SelectedItem = all.FirstOrDefault(i => (string)i.Tag == page) ?? all.First();
    }
}
