using System.Security;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Win32;
using SnakeKit;

namespace Snake;

/// Which browsers' extension may ask Snake. The choice is this account's,
/// not the helper's.
public static class BrowserSettings
{
    /// The snake command (build.ps1 -Cli), which the browsers start.
    private static string Tool => Path.Combine(AppContext.BaseDirectory, "cli", "snake.exe");

    private static readonly BrowserHosts Hosts = new(
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.LocalApplicationData), "Snake"),
        key => { using var k = Registry.CurrentUser.OpenSubKey(key); return k?.GetValue(null) as string; },
        (key, value) => { using var k = Registry.CurrentUser.CreateSubKey(key); k.SetValue(null, value); },
        key => Registry.CurrentUser.DeleteSubKey(key, false));

    /// When the app starts.
    public static void Renew()
    {
        if (!File.Exists(Tool)) return;
        try { Hosts.Renew(Tool); }
        catch (Exception e) when (Expected(e)) { } // the page still shows it as allowed, and the extension says it cannot reach Snake
    }

    private static bool Expected(Exception e) => e is IOException or UnauthorizedAccessException or SecurityException;

    public static UIElement Card(bool demo)
    {
        var has = File.Exists(Tool);
        var problem = new TextBlock { Foreground = Ui.Brush("SystemFillColorCriticalBrush"), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        var card = Ui.Stack(14, Ui.Heading(Tr.T("Browser Extension")),
            Ui.Note(Tr.T("Snake's extension shows how the site you are on goes, adds it to a policy, and pauses Snake. It sees the names of your policies, tunnels and routers and the rule for a site, but no keys or activity. Two switches in the extension, off at first, let it tell Snake what pages load, for Activity.")));
        foreach (var b in HostBrowser.All)
        {
            var allow = new ToggleSwitch { Header = Tr.F($"Allow {b.Name}"), IsOn = !demo && Hosts.Allowed(b), IsEnabled = has && !demo, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
            var back = false;
            allow.Toggled += (_, _) =>
            {
                if (back) return;
                problem.Visibility = Visibility.Collapsed;
                try { if (allow.IsOn) Hosts.Allow(b, Tool); else Hosts.Forbid(b); }
                catch (Exception e) when (Expected(e))
                {
                    problem.Text = e.Message;
                    problem.Visibility = Visibility.Visible;
                    back = true;
                    allow.IsOn = !allow.IsOn;
                    back = false;
                }
            };
            card.Children.Add(allow);
        }
        if (!has) card.Children.Add(Ui.Note(Tr.T("This copy of the app was built without the command line tool.")));
        card.Children.Add(problem);
        return Ui.Card(card);
    }
}
