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
        SystemBackdrop = new MicaBackdrop();
        ExtendsContentIntoTitleBar = true;
        var icon = Path.Combine(AppContext.BaseDirectory, "Assets", "Snake.ico");
        if (File.Exists(icon)) AppWindow.SetIcon(icon);
        AppWindow.Resize(new SizeInt32(1120, 760));
        // SNAKE_WINDOW=x,y,width,height places the window (used for screenshots).
        if (Environment.GetEnvironmentVariable("SNAKE_WINDOW")?.Split(',') is { Length: 4 } at && at.All(v => int.TryParse(v, out _)))
            AppWindow.MoveAndResize(new RectInt32(int.Parse(at[0]), int.Parse(at[1]), int.Parse(at[2]), int.Parse(at[3])));

        var titleBar = new TitleBar { Title = "Snake", Subtitle = model.Demo ? "Sample data" : "" };
        if (File.Exists(icon)) titleBar.IconSource = new ImageIconSource { ImageSource = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(icon)) };
        SetTitleBar(titleBar);

        pages = new()
        {
            ["overview"] = () => new OverviewPage(model, Show),
            ["policies"] = () => new PoliciesPage(model, this),
            ["tunnels"] = () => new TunnelsPage(model, this),
            ["router"] = () => new RouterPage(model),
            ["profiles"] = () => new ProfilesPage(model),
            ["activity"] = () => new ActivityPage(model),
            ["settings"] = () => new SettingsPage(model),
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
        nav.MenuItems.Add(Item("Profiles", "profiles", "\uE77B"));
        nav.MenuItems.Add(Item("Routers", "router", Ui.Glyph.Network));
        nav.MenuItems.Add(Item("Activity", "activity", Ui.Glyph.History));
        nav.MenuItems.Add(Item("Settings", "settings", "\uE713"));
        helperItem = Item("Helper", "helper", Ui.Glyph.Repair);
        nav.FooterMenuItems.Add(helperItem);
        // Closing the window keeps routing (the helper is a service of its
        // own). Quit asks whether routing should stop too.
        var quit = new NavigationViewItem { Content = "Quit…", Tag = "quit", Icon = Ui.Icon("\uE7E8"), SelectsOnInvoked = false };
        nav.FooterMenuItems.Add(quit);
        nav.ItemInvoked += async (sender, e) =>
        {
            if (e.InvokedItemContainer == quit) await Quit();
        };
        nav.SelectionChanged += (_, e) =>
        {
            if (e.SelectedItem is NavigationViewItem { Tag: string tag } && pages.TryGetValue(tag, out var make)) nav.Content = make();
        };

        var root = new Grid();
        root.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        root.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        root.Children.Add(titleBar);
        Grid.SetRow(nav, 1);
        root.Children.Add(nav);
        Content = root;

        model.Changed += () =>
        {
            // A mark on "Helper" when it needs the person: not running,
            // or older than the one this app carries.
            var needs = !model.Demo && (model.HelperMissing || model.UpdateNeeded);
            helperItem.InfoBadge = needs ? helperBadge : null;
            // A pause shows in the title bar and the taskbar, on every page.
            var paused = model.Status?.Paused?.Text(DateTimeOffset.Now);
            titleBar.Subtitle = paused ?? (model.Demo ? "Sample data" : "");
            Title = paused is null ? "Snake" : "Snake, " + paused.ToLowerInvariant();
        };
        model.Start();
        // SNAKE_PAGE opens a page directly (used for screenshots).
        // The navigation view refuses a selection before it is loaded.
        nav.Loaded += async (_, _) =>
        {
            Show(Environment.GetEnvironmentVariable("SNAKE_PAGE") ?? "overview");
            if (Environment.GetEnvironmentVariable("SNAKE_OPEN") != "quit") return;
            // For screenshots: the Quit question, once the helper's state is known.
            for (var i = 0; i < 50 && model.Status is null; i++) await Task.Delay(100);
            await Quit();
        };
    }

    private bool asking;

    /// Quit: stop routing and close, or only close and keep routing.
    private async Task Quit()
    {
        if (asking) return;
        // Nothing is routing: there is nothing to ask.
        if (model.Status is null or { Stopped: true })
        {
            Close();
            return;
        }
        asking = true;
        var d = new ContentDialog
        {
            XamlRoot = Content.XamlRoot, Title = "Quit Snake?",
            Content = Ui.Text("Routing is done by the helper, which keeps working without this window. Stop routing too, and this computer's traffic goes out as if Snake were not installed, until you start it again."),
            PrimaryButtonText = "Stop routing and quit", SecondaryButtonText = "Just close", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Secondary,
        };
        var answer = await d.ShowAsync();
        asking = false;
        if (answer == ContentDialogResult.None) return;
        if (answer == ContentDialogResult.Primary && await model.SetRouting(false) is { } problem)
        {
            await Ui.Tell(Content.XamlRoot, "Routing could not stop", problem);
            return;
        }
        Close();
    }

    private static NavigationViewItem Item(string text, string tag, string glyph) =>
        new() { Content = text, Tag = tag, Icon = Ui.Icon(glyph) };

    /// Opens a page by its name.
    public void Show(string page)
    {
        var all = nav.MenuItems.Concat(nav.FooterMenuItems).OfType<NavigationViewItem>();
        nav.SelectedItem = all.FirstOrDefault(i => (string)i.Tag == page && pages.ContainsKey(page)) ?? all.First();
    }
}
