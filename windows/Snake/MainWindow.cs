using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.UI.Xaml.Media;
using SnakeKit;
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

    /// The app's one window.
    public static MainWindow Main { get; private set; } = null!;

    public MainWindow(AppModel model)
    {
        Main = this;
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

        var titleBar = new TitleBar { Title = "Snake", Subtitle = model.Demo ? Tr.T("Sample data") : "" };
        if (File.Exists(icon)) titleBar.IconSource = new ImageIconSource { ImageSource = new Microsoft.UI.Xaml.Media.Imaging.BitmapImage(new Uri(icon)) };
        SetTitleBar(titleBar);

        pages = new()
        {
            ["overview"] = () => new OverviewPage(model, Show) { FollowsTheme = true },
            ["policies"] = () => new PoliciesPage(model, this) { FollowsTheme = true },
            ["tunnels"] = () => new TunnelsPage(model, this) { FollowsTheme = true },
            ["devices"] = () => new DevicesPage(model, ShowDevice, (there, page) => ShowComputer(there, page, [DeviceCard.OfComputer(there.Computer!.Id)])) { FollowsTheme = true },
            ["server"] = () => new ServerPage(model, this),
            ["lists"] = () => new RuleListsPage(model, this) { FollowsTheme = true },
            ["profiles"] = () => new ProfilesPage(model) { FollowsTheme = true },
            ["activity"] = () => new ActivityPage(model) { FollowsTheme = true },
            ["settings"] = () => new SettingsPage(model),
            ["diagnostics"] = () => new DiagnosticsPage(model),
            ["extensions"] = () => new ExtensionsPage(model, this),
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
        nav.MenuItems.Add(Item(Tr.T("Overview"), "overview", Ui.Glyph.Home));
        nav.MenuItems.Add(Item(Tr.T("Activity"), "activity", Ui.Glyph.History));
        nav.MenuItems.Add(new NavigationViewItemHeader { Content = Tr.T("Routing") });
        // What counts for every policy is next to the policies.
        nav.MenuItems.Add(Item(Tr.T("Policies"), "policies", Ui.Glyph.Shield, ("policies", Tr.T("Policies")), ("settings", Tr.T("Default"))));
        nav.MenuItems.Add(Item(Tr.T("Profiles"), "profiles", "\uE77B"));
        nav.MenuItems.Add(Item(Tr.T("Exits"), "tunnels", Ui.Glyph.Vpn));
        nav.MenuItems.Add(Item(Tr.T("Library"), "lists", Ui.Glyph.List, ("lists", Tr.T("Rule lists")), ("extensions", Tr.T("Extensions"))));
        nav.MenuItems.Add(new NavigationViewItemHeader { Content = Tr.T("Network") });
        List<(string, string)> devices = [("devices", Tr.T("Routers and computers")), ("server", Tr.T("Snake Server"))];
        if (model.ShowsSync)
        {
            pages["sync"] = () => new SyncPage(model);
            devices.Add(("sync", Tr.T("Sync")));
        }
        nav.MenuItems.Add(Item(Tr.T("Devices"), "devices", Ui.Glyph.Network, [.. devices]));
        nav.MenuItems.Add(Item(Tr.T("Diagnostics"), "diagnostics", Ui.Glyph.Diagnostic));
        helperItem = Item(Tr.T("Helper"), "helper", Ui.Glyph.Repair);
        nav.FooterMenuItems.Add(helperItem);
        // Closing the window keeps routing (the helper is a service of its
        // own). Quit asks whether routing should stop too.
        var restart = new NavigationViewItem { Content = Tr.T("Restart"), Tag = "restart", Icon = Ui.Icon("\uE72C"), SelectsOnInvoked = false };
        nav.FooterMenuItems.Add(restart);
        var quit = new NavigationViewItem { Content = Tr.T("Quit…"), Tag = "quit", Icon = Ui.Icon("\uE7E8"), SelectsOnInvoked = false };
        nav.FooterMenuItems.Add(quit);
        // The profile switcher, like an account switcher, at the bottom
        // of the pane (see ProfileSwitcher).
        nav.PaneFooter = new ProfileSwitcher(model, () => Show("profiles"));
        nav.ItemInvoked += async (sender, e) =>
        {
            if (e.InvokedItemContainer == quit) await Quit();
            if (e.InvokedItemContainer == restart) await Restart();
            // From a device's page back to the list: the item is selected already.
            if (e.InvokedItemContainer is NavigationViewItem item && ReferenceEquals(nav.SelectedItem, item) && page == "devices" && body.Content is not DevicesPage) Open("devices");
        };
        nav.SelectionChanged += (_, e) =>
        {
            // At the page that was open there last.
            if (e.SelectedItem is NavigationViewItem { Tag: string tag } && (page is null || Owner(page) != tag)) Open(last.GetValueOrDefault(tag, tag));
        };
        bar.SelectionChanged += (_, _) =>
        {
            if (bar.SelectedItem?.Tag is string tag && tag != page) Open(tag);
        };
        var content = new Grid();
        content.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        content.RowDefinitions.Add(new RowDefinition { Height = new GridLength(1, GridUnitType.Star) });
        content.Children.Add(bar);
        Grid.SetRow(body, 1);
        content.Children.Add(body);
        nav.Content = content;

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
            titleBar.Subtitle = paused ?? (model.Demo ? Tr.T("Sample data") : "");
            Title = paused is null ? "Snake" : Tr.T("Snake, ") + paused.ToLowerInvariant();
        };
        model.Start();
        if (!model.Demo) AppUpdater.Start();
        SetUpTray();
        // SNAKE_PAGE opens a page directly (used for screenshots).
        // The navigation view refuses a selection before it is loaded.
        nav.Loaded += async (_, _) =>
        {
            Show(Environment.GetEnvironmentVariable("SNAKE_PAGE") ?? "overview");
            _ = TellRestartNote();
            var open = Environment.GetEnvironmentVariable("SNAKE_OPEN");
            // For screenshots: the window closed (Snake stays in the
            // notification area), or the icon's menu open.
            if (open is "close" or "tray")
            {
                for (var i = 0; i < 50 && model.Status is null; i++) await Task.Delay(100);
                await Task.Delay(500);
                // As the title bar's close button does: WM_CLOSE to the window
                // (Window.Close() from code closes without asking AppWindow.Closing).
                if (open == "close") PostMessageW(WinRT.Interop.WindowNative.GetWindowHandle(this), 0x0010 /* WM_CLOSE */, IntPtr.Zero, IntPtr.Zero);
                else tray?.OpenMenuForPicture();
                return;
            }
            // For the automatic check of Restart: the restarted copy is
            // started with --restarted, so it does not restart again.
            if (open == "restart" && !Environment.GetCommandLineArgs().Contains(RestartedArg))
            {
                await Task.Delay(2000);
                await Restart();
                return;
            }
            if (open != "quit") return;
            // For screenshots: the Quit question, once the helper's state is known.
            for (var i = 0; i < 50 && model.Status is null; i++) await Task.Delay(100);
            await Quit();
        };
    }

    [System.Runtime.InteropServices.DllImport("user32.dll")]
    private static extern bool PostMessageW(IntPtr hwnd, uint msg, IntPtr wParam, IntPtr lParam);

    private bool asking, quitting;
    private TrayIcon? tray;
    private string? trayShown;

    /// Whether Quit asks first (on unless turned off). Off: Quit stops
    /// routing and closes, unless other devices use this computer.
    public static bool AsksBeforeQuitting
    {
        get => Prefs.Get("askBeforeQuitting", true);
        set => Prefs.Set("askBeforeQuitting", value);
    }

    /// Whether the person wants the notification area icon (on unless turned off).
    public static bool TrayWanted
    {
        get => Prefs.Get("trayIcon", true);
        set => Prefs.Set("trayIcon", value);
    }

    /// The notification area icon: a picture and tooltip for Snake's state,
    /// a click opens the window, a right click gives the menu. While it is
    /// shown, closing the window only hides it (AppWindow.Closing cancelled,
    /// learn.microsoft.com/windows/windows-app-sdk/api/winrt/microsoft.ui.windowing.appwindowclosingeventargs.cancel).
    private void SetUpTray()
    {
        void Apply()
        {
            if (TrayWanted && tray is null) AddTray();
            else if (!TrayWanted && tray is not null)
            {
                tray.Dispose();
                tray = null;
                // Nothing left to bring a hidden window back.
                if (!AppWindow.IsVisible) Bring();
            }
        }
        Apply();
        Prefs.Changed += key => { if (key == "trayIcon") Apply(); };
        model.Changed += ShowState;
        AppWindow.Closing += (sender, e) =>
        {
            if (quitting) return;
            if (tray is not null)
            {
                e.Cancel = true;
                AppWindow.Hide();
            }
            else if (model.Holds || model.Pairing)
            {
                // Closing ends the app here: not before the helper has it all.
                e.Cancel = true;
                _ = Leave();
            }
        };
        Closed += (_, _) => { tray?.Dispose(); tray = null; };
    }

    /// The icon and tooltip, changed only when they differ.
    private void ShowState()
    {
        if (tray is null) return;
        var sum = new TraySummary(model.Status, DateTimeOffset.Now);
        var file = sum.Now switch
        {
            TraySummary.State.Trouble => "Tray-trouble.ico",
            TraySummary.State.Connecting => "Tray-busy.ico",
            TraySummary.State.AtHome => "Tray-home.ico",
            _ when sum.Dimmed => "Tray-dim.ico",
            _ => "Snake.ico",
        };
        var shown = file + "\n" + sum.Tip;
        if (shown == trayShown) return;
        trayShown = shown;
        tray.Set(Path.Combine(AppContext.BaseDirectory, "Assets", file), sum.Tip);
    }

    /// Brings the window back to the front.
    private void Bring()
    {
        AppWindow.Show();
        Activate();
        // The activity is not read while the window is hidden.
        _ = model.Refresh();
    }

    /// The icon's menu, as Snake is now.
    private List<TrayIcon.Item> TrayMenu()
    {
        var s = model.Status;
        var sum = new TraySummary(s, DateTimeOffset.Now);
        var items = new List<TrayIcon.Item> { new(sum.Title, Enabled: false) };
        items.AddRange(sum.Tunnels.Select(t => new TrayIcon.Item(t, Enabled: false)));
        if (s is { Stopped: not true, Tunnels.Count: > 0 })
            items.Add(new(Tr.T("Restart tunnel"), Sub: s.Tunnels.Select(t =>
                new TrayIcon.Item(t.Label, () => _ = FromTray(Tr.F($"Could not restart \u201c{t.Label}\u201d"), model.RestartTunnel(t.Id)), Enabled: t.Running && !t.IsRestarting)).ToList()));
        items.Add(TrayIcon.Item.Line);
        if (s?.Stopped == true) items.Add(new(Tr.T("Start routing"), () => _ = FromTray(Tr.T("Routing could not start"), model.SetRouting(true))));
        else if (s?.Paused is not null) items.Add(new(Tr.T("Resume"), () => _ = FromTray(Tr.T("Routing could not resume"), model.SetPause(null))));
        else items.Add(new(Tr.T("Pause"), Enabled: s is not null, Sub:
            [.. new[] { (Tr.T("For 5 minutes"), 5), (Tr.T("For 30 minutes"), 30), (Tr.T("For 1 hour"), 60), (Tr.T("Until I resume"), 0) }
                .Select(m => new TrayIcon.Item(m.Item1, () => _ = FromTray(Tr.T("Routing could not pause"), model.SetPause(m.Item2))))]));
        if (model.Loaded && model.Config.Policies.Count > 0)
            items.Add(new(Tr.T("Policies"), Sub: model.Config.Policies.Select(p => new TrayIcon.Item(
                p.Name.Length > 0 ? p.Name : Tr.F($"Policy {p.Id}"),
                () => _ = FromTray(Tr.T("Could not save"), model.SetPolicy(p.Id, !model.Config.SwitchOn(p.Id, model.Config.ShownProfile(model.Status)))),
                Checked: model.Config.SwitchOn(p.Id, model.Config.ShownProfile(s)))).ToList()));
        items.Add(TrayIcon.Item.Line);
        items.Add(new(Tr.T("Open Snake"), Bring, Default: true));
        items.Add(new(Tr.T("Restart Snake"), () => _ = Restart()));
        items.Add(new(Tr.T("Quit Snake\u2026"), () => { Bring(); _ = Quit(); }));
        return items;
    }

    /// Runs a menu action; when the helper refuses, the window comes up and says why.
    private async Task FromTray(string title, Task<string?> doing)
    {
        if (await doing is not { } problem) return;
        Bring();
        await Ui.Tell(Content.XamlRoot, title, problem);
    }

    /// Whether nothing is lost when the app ends now: the server's changes
    /// and those on other computers reach their helper first, and a client's profile that exists
    /// only here is saved first. When not, the window says why.
    private async Task<bool> MayLeave()
    {
        // Its dialog is open, and offers to go without it too.
        if (model.RemindOfProfile())
        {
            Bring();
            return false;
        }
        if (await model.Settled()) return true;
        Bring();
        // A refused change has its own message.
        if (model.Holds)
        {
            Ui.AskToClose();
            await Ui.Tell(Content.XamlRoot, Tr.T("The last changes are not saved yet"), Tr.T("There is no answer yet. Try again in a moment."), () => model.Holds);
        }
        return false;
    }

    private async Task Leave()
    {
        if (asking) return;
        asking = true;
        try
        {
            if (!await MayLeave()) return;
            await model.StopPairing();
        }
        finally
        {
            asking = false;
        }
        quitting = true;
        Close();
    }

    /// Quit: stop routing and close, or only close and keep routing.
    private async Task Quit()
    {
        if (asking) return;
        asking = true;
        try
        {
            if (!await MayLeave()) return;
            // Nothing is routing: there is nothing to ask.
            if (model.Status is not (null or { Stopped: true }))
            {
                var others = await model.ServesOthers();
                // Not known: what was read last, for the words only.
                var serves = others ?? model.Server?.Config?.ServesAny == true;
                var alone = others == false;
                var answer = ContentDialogResult.Primary;
                // Asks too when it is not known.
                if (AsksBeforeQuitting || !alone)
                {
                    Ui.AskToClose();
                    // Counts only with "Stop routing and quit": that is what happens then.
                    var never = new CheckBox { Content = Tr.T("Do not ask again"), Visibility = AsksBeforeQuitting && alone ? Visibility.Visible : Visibility.Collapsed };
                    var d = new ContentDialog
                    {
                        XamlRoot = Content.XamlRoot, Title = Tr.T("Quit Snake?"),
                        Content = Ui.Stack(12, Ui.Text(Tr.T("Routing is done by the helper, which keeps working without this window. Stop routing too, and this computer's traffic goes out as if Snake were not installed, until you start it again.")
                            + (serves ? Tr.T(" Devices that use this computer as their Snake Server are then cut off.") : "")), never),
                        PrimaryButtonText = Tr.T("Stop routing and quit"), SecondaryButtonText = Tr.T("Just close"), CloseButtonText = Tr.T("Cancel"), DefaultButton = ContentDialogButton.Secondary,
                    };
                    answer = await Ui.InTurn(d);
                    if (answer == ContentDialogResult.None) return;
                    if (answer == ContentDialogResult.Primary && never.IsChecked == true) AsksBeforeQuitting = false;
                }
                // Changes made while the question waited for its turn, and
                // messages that came meanwhile: they are shown next.
                if (!await MayLeave() || Ui.InLine > 0) return;
                if (answer == ContentDialogResult.Primary && await model.SetRouting(false) is { } problem)
                {
                    await Ui.Tell(Content.XamlRoot, Tr.T("Routing could not stop"), problem);
                    return;
                }
            }
            await model.StopPairing();
        }
        finally
        {
            asking = false;
        }
        quitting = true;
        Close();
    }

    /// Given to the restarted copy of the app.
    private const string RestartedArg = "--restarted";
    private bool restarting;

    /// Restart: the helper first, then the app.
    ///
    /// The helper is asked to end (POST /v1/restart); Windows starts the
    /// service again by its recovery action (snaked install sets a restart
    /// after 5 s, also for a non-zero exit code). Routing is down until
    /// then. A helper that is not running or too old to know the call
    /// does not stop the app's restart: the new copy says why.
    ///
    /// AppInstance.Restart "enables any app, including packaged or
    /// unpackaged Win32 apps, to terminate and restart themselves on
    /// command" (learn.microsoft.com/windows/apps/windows-app-sdk/applifecycle/applifecycle-restart).
    /// It only comes back on failure: its restart agent ends this
    /// process otherwise (WindowsAppSDK dev/AppLifecycle/AppInstance.cpp),
    /// so it waits on a worker thread, not on the window's.
    private async Task Restart()
    {
        if (restarting) return;
        restarting = true;
        var may = false;
        try { may = await MayLeave(); }
        finally { restarting = may; }
        if (!may) return;
        await model.StopPairing();
        // At once: the window and the icon go; the new copy brings its own.
        // A process ended from outside leaves its icon behind otherwise.
        AppWindow.Hide();
        tray?.Dispose();
        tray = null;
        var args = RestartedArg;
        if (!model.Demo)
        {
            try { await model.Helper.RestartHelperAsync(); }
            catch (HelperException e) when (e.NotRunning) { }
            catch (Exception e)
            {
                args += " " + NotePrefix + Convert.ToBase64String(System.Text.Encoding.UTF8.GetBytes(Tr.F($"Snake restarted, but its helper did not. {Format.Sentence(e.Message)}")));
            }
        }
        var failure = await Task.Run(() =>
        {
            try { return Microsoft.Windows.AppLifecycle.AppInstance.Restart(args).ToString(); }
            catch (Exception e) { return e.Message; }
        });
        // Still here: the restart failed. Back as before, and say why.
        restarting = false;
        if (TrayWanted && tray is null) AddTray();
        Bring();
        await Ui.Tell(Content.XamlRoot, Tr.T("Snake could not restart"), failure switch
        {
            "RestartPending" => Tr.T("Another restart is already under way."),
            "InvalidUser" => Tr.T("The signed-in user could not be used to start Snake again."),
            _ => Tr.F($"Windows did not start Snake again ({failure})."),
        });
    }

    /// Downloads the newer version, puts it in this one's place and opens
    /// it. The helper runs on. When something is open by then, such as an
    /// editor, it waits for the button instead: nothing typed is lost.
    public async Task Update()
    {
        if (AppUpdater.Shared is not { } updater || !await updater.Fetch()) return;
        if (asking || restarting || quitting || Ui.InLine > 0)
        {
            updater.Wait();
            return;
        }
        // Also keeps Quit and closing out meanwhile.
        asking = restarting = true;
        try
        {
            if (!await MayLeave() || Ui.InLine > 0)
            {
                updater.Wait();
                return;
            }
            await model.StopPairing();
            // Opened meanwhile.
            if (Ui.InLine > 0)
            {
                updater.Wait();
                return;
            }
            if (updater.Install(RestartedArg) is { } problem)
            {
                updater.GiveUp(problem);
                return;
            }
        }
        finally { asking = restarting = false; }
        // At once: what this copy still loads from its folder would be the new version's.
        tray?.Dispose();
        tray = null;
        Environment.Exit(0);
    }

    /// Given to the restarted copy when its helper did not restart: why, in base64.
    private const string NotePrefix = "--note=";

    /// The restarted copy: says why the helper did not restart, if it did not.
    private async Task TellRestartNote()
    {
        var arg = Environment.GetCommandLineArgs().FirstOrDefault(a => a.StartsWith(NotePrefix));
        if (arg is null) return;
        string note;
        try { note = System.Text.Encoding.UTF8.GetString(Convert.FromBase64String(arg[NotePrefix.Length..])); }
        catch (FormatException) { return; }
        await Ui.Tell(Content.XamlRoot, Tr.T("Helper not restarted"), note);
    }

    /// Shows the notification area icon.
    private void AddTray()
    {
        tray = new TrayIcon { Menu = TrayMenu };
        tray.Activated += Bring;
        trayShown = null;
        ShowState();
    }

    /// Pages with long lists are kept: they show again where they were
    /// scrolled to, with their search. A page that is not on screen asks
    /// for nothing (LivePage).
    private readonly Dictionary<string, UIElement> kept = [];

    private UIElement Kept(string tag, Func<UIElement> make)
    {
        if (tag is not ("policies" or "tunnels" or "lists" or "profiles" or "activity" or "devices")) return make();
        if (!kept.TryGetValue(tag, out var page)) kept[tag] = page = make();
        return page;
    }

    /// Shows a router or computer, by its card's ids.
    private void ShowDevice(List<string> ids) =>
        body.Content = new DevicePage(model, ids, (there, page) => ShowComputer(there, page, ids)) { Back = () => Open("devices") };

    /// Shows a page of a computer this one manages; ids: the device whose
    /// page it was opened from.
    private void ShowComputer(AppModel there, string page, List<string> ids)
    {
        void Back() => ShowDevice(ids);
        body.Content = page switch
        {
            "policies" => new PoliciesPage(there, this) { Back = Back },
            "lists" => new RuleListsPage(there, this) { Back = Back },
            "tunnels" => new TunnelsPage(there, this) { Back = Back },
            "profiles" => new ProfilesPage(there) { Back = Back },
            "router" => new RouterPage(there) { Back = Back },
            "server" => new ServerPage(there, this) { Back = Back },
            "activity" => new ActivityPage(there) { Back = Back },
            "settings" => new SettingsPage(there) { Back = Back },
            "diagnostics" => new DiagnosticsPage(there) { Back = Back },
            _ => throw new ArgumentOutOfRangeException(nameof(page)),
        };
    }

    /// An item of the pane. With tabs, pages that belong together share it,
    /// with their names above the page; tag is the first one's.
    private NavigationViewItem Item(string text, string tag, string glyph, params (string Tag, string Name)[] shared)
    {
        if (shared.Length > 0)
        {
            tabs[tag] = [.. shared.Select(s => s.Tag)];
            foreach (var (t, name) in shared) names[t] = name;
        }
        return new() { Content = text, Tag = tag, Icon = Ui.Icon(glyph) };
    }

    /// The pages of each shared item, by the item's tag, and their names.
    private readonly Dictionary<string, List<string>> tabs = [];
    private readonly Dictionary<string, string> names = [];
    /// The page that was open last at a shared item.
    private readonly Dictionary<string, string> last = [];
    /// The page on screen, null before the first.
    private string? page;
    private readonly SelectorBar bar = new() { Margin = new Thickness(24, 12, 24, 0), Visibility = Visibility.Collapsed };
    private readonly ContentControl body = new()
    {
        HorizontalContentAlignment = HorizontalAlignment.Stretch, VerticalContentAlignment = VerticalAlignment.Stretch, IsTabStop = false,
    };

    /// The tag of the pane's item that a page belongs to.
    private string Owner(string tag) => tabs.FirstOrDefault(t => t.Value.Contains(tag)).Key ?? tag;

    /// Puts a page on screen, with the tabs of its item.
    private void Open(string tag)
    {
        page = tag;
        var item = Owner(tag);
        if (!tabs.TryGetValue(item, out var shared)) bar.Visibility = Visibility.Collapsed;
        else
        {
            last[item] = tag;
            if (!bar.Items.Any(i => (string)i.Tag == tag))
            {
                bar.Items.Clear();
                foreach (var t in shared) bar.Items.Add(new SelectorBarItem { Text = names[t], Tag = t });
            }
            bar.SelectedItem = bar.Items.First(i => (string)i.Tag == tag);
            bar.Visibility = Visibility.Visible;
        }
        body.Content = Kept(tag, pages[tag]);
    }

    /// Opens a page by its name.
    public void Show(string tag)
    {
        // The names these had before they were one page.
        if (tag is "router" or "computers") tag = "devices";
        if (!pages.ContainsKey(tag)) tag = "overview";
        Open(tag);
        nav.SelectedItem = nav.MenuItems.Concat(nav.FooterMenuItems).OfType<NavigationViewItem>().First(i => (string)i.Tag == Owner(tag));
    }
}
