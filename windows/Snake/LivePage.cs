using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;
using Tr = SnakeKit.Tr;

namespace Snake;

/// A page that redraws when what it shows has changed. The helper is
/// asked every two seconds; a page is only rebuilt when its own data is
/// different, so scrolling and typing are not disturbed.
public abstract class LivePage : UserControl
{
    protected AppModel Model { get; }
    private readonly StackPanel body = new();
    private string? shown;

    protected LivePage(AppModel model)
    {
        Model = model;
        Content = Ui.Page(body);
        ActualThemeChanged += (_, _) => { if (FollowsTheme && IsLoaded && built != ActualTheme) Rebuild(); };
        Loaded += (_, _) =>
        {
            Model.Changed += Redraw;
            // The colours were taken when it was built.
            if (FollowsTheme && shown is not null && built != ActualTheme) shown = null;
            Redraw();
            if (Model.Computer is not null) _ = Look();
            else
            {
                Model.Shown = this;
                // At once, not at the next of the regular readings.
                if (NeedsActivity) _ = Model.Refresh();
            }
        };
        Unloaded += (_, _) =>
        {
            Model.Changed -= Redraw;
            if (Model.Shown == this) Model.Shown = null;
        };
    }

    /// The page stays for long without being built again, so it is when
    /// Windows changes between light and dark.
    public bool FollowsTheme { get; init; }
    private ElementTheme built;

    /// Leaves the page (one of another computer).
    public Action? Back { get; init; }

    /// The page shows the settings, or the activity too.
    public virtual bool NeedsSettings => true;
    public virtual bool NeedsActivity => false;

    /// Another computer is only asked while a page about it is open. (This
    /// one is asked all the time.)
    private async Task Look()
    {
        if (Model.Shown == this) return;
        Model.Shown = this;
        while (Model.Shown == this)
        {
            // Closed to the tray, nobody looks at it.
            if (MainWindow.Main.AppWindow.IsVisible) await Model.Refresh();
            await Task.Delay(2000);
        }
    }

    /// The window's: a message can come after the person went to another page.
    protected static XamlRoot Root => MainWindow.Main.Content.XamlRoot;

    /// The page's title, with the computer it is about.
    protected string Titled(string title) => Model.Computer is null ? title : Tr.F($"{title} on {Model.Here}");

    /// A button that starts a change: only once the settings it is made on
    /// are on screen.
    protected Button Editing(Button b)
    {
        b.IsEnabled = Model.ConfigRead && Model.Problem is null;
        return b;
    }

    private string FullKey() => $"{Model.Computer?.Name}\n{Model.ConfigRead}\n{Model.FullAccess}\n{Key()}";

    /// Everything the page shows, as text: when it changes, the page is built again.
    protected abstract string Key();

    protected abstract void Build(StackPanel page);

    /// The page's scrolling part.
    protected ScrollViewer Scroller => (ScrollViewer)Content;

    /// Asked before the page is built again: a page that can show the new
    /// data by changing what is on screen does so and answers true.
    protected virtual bool Update() => false;

    /// While true the page is not redrawn (a page saving its own form).
    protected bool HoldRedraw { get; set; }

    /// Takes what the page shows now as up to date, without building it again.
    protected void KeepAsShown() => shown = FullKey();

    protected void Redraw()
    {
        if (HoldRedraw) return;
        var key = FullKey();
        if (key == shown) return;
        var first = shown is null;
        shown = key;
        if (!first && Update()) return;
        built = ActualTheme;
        var keepFocus = Focused(body, Scroller);
        body.Children.Clear();
        if (Back is { } back) body.Children.Add(Ui.Button(Tr.T("Back"), "\uE72B", back));
        Build(body);
        keepFocus?.Invoke();
        // SNAKE_OPEN opens one of the page's dialogs once its data is there (used for screenshots).
        if (!opened && Model.Loaded && Environment.GetEnvironmentVariable("SNAKE_OPEN") is { Length: > 0 } what)
        {
            opened = true;
            DispatcherQueue.TryEnqueue(() => Open(what.Split(':')));
        }
    }

    /// Puts the keyboard back on the same control of the page after it was
    /// built again; null when it is not on the page. Not when the page got
    /// more or fewer controls: it would be another one's.
    internal static Action? Focused(Panel body, ScrollViewer scroller)
    {
        if (body.XamlRoot is null || Microsoft.UI.Xaml.Input.FocusManager.GetFocusedElement(body.XamlRoot) is not Control on) return null;
        var before = Ui.Inside(body).OfType<Control>().ToList();
        var at = before.IndexOf(on);
        // Out of sight, the page would jump back to it.
        if (at < 0 || on.TransformToVisual(scroller).TransformPoint(default).Y is var top && (top < 0 || top + on.ActualHeight > scroller.ViewportHeight)) return null;
        var (how, count) = (on.FocusState, before.Count);
        return () =>
        {
            var now = Ui.Inside(body).OfType<Control>().ToList();
            if (now.Count != count || now[at].GetType() != on.GetType()) return;
            body.UpdateLayout();
            now[at].Focus(how == FocusState.Unfocused ? FocusState.Programmatic : how);
        };
    }

    private static bool opened;

    /// Opens the dialog SNAKE_OPEN names, for the pages that have one.
    protected virtual void Open(string[] what) { }

    /// Builds the page again even if the data is the same.
    protected void Rebuild()
    {
        shown = null;
        Redraw();
    }

    /// The line every page shows instead of its content while the helper cannot be asked.
    protected bool HelperProblem(StackPanel page, Action<string>? show = null)
    {
        if (Model.Problem is null)
        {
            if (Model.Computer is null || !NeedsSettings || Model.ConfigRead) return false;
            page.Children.Add(Model.Status is not null && !Model.FullAccess
                ? Ui.Info(InfoBarSeverity.Warning, Tr.F($"{Model.Here} has an older Snake"), Tr.T("Update Snake there to change its settings from this computer."))
                : Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.F($"Connecting to {Model.Here}…"))));
            return true;
        }
        if (Model.Computer is not null)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.F($"{Model.Here} cannot be reached"), Model.Problem));
            return true;
        }
        var title = Model.HelperMissing ? Tr.T("The helper is not running") : Tr.T("The helper cannot be asked");
        var message = Model.HelperMissing ? Tr.T("Snake routes through a small background service. Install or start it on the Helper page.") : Model.Problem;
        page.Children.Add(Ui.Info(InfoBarSeverity.Warning, title, message, show is null ? null : Ui.Button(Tr.T("Open Helper"), null, () => show("helper"))));
        return true;
    }

    /// Restarts a tunnel: closes its connection and opens it again (after
    /// a network change, or when the server stopped answering).
    protected Button RestartButton(string id, bool can)
    {
        var b = Ui.Button("", null, () => _ = DoRestart(id));
        b.Content = Ui.Icon(Ui.Glyph.Refresh, 14);
        b.IsEnabled = can;
        ToolTipService.SetToolTip(b, can ? Tr.T("Restart this tunnel") : Tr.T("Only a running tunnel can be restarted (one a policy uses)"));
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(b, Tr.T("Restart tunnel"));
        return b;
    }

    private async Task DoRestart(string id)
    {
        var label = Model.Config.TunnelLabel(id);
        if (await Model.RestartTunnel(id) is { } problem) await Ui.Tell(Root, Tr.F($"Could not restart \u201c{label}\u201d"), problem);
        Rebuild();
    }
}
