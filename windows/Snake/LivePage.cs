using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;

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
        Loaded += (_, _) =>
        {
            Model.Changed += Redraw;
            Redraw();
        };
        Unloaded += (_, _) => Model.Changed -= Redraw;
    }

    /// Everything the page shows, as text: when it changes, the page is built again.
    protected abstract string Key();

    protected abstract void Build(StackPanel page);

    /// While true the page is not redrawn (a page saving its own form).
    protected bool HoldRedraw { get; set; }

    /// Takes what the page shows now as up to date, without building it again.
    protected void KeepAsShown() => shown = Key();

    protected void Redraw()
    {
        if (HoldRedraw) return;
        var key = Key();
        if (key == shown) return;
        shown = key;
        body.Children.Clear();
        Build(body);
        // SNAKE_OPEN opens one of the page's dialogs once its data is there (used for screenshots).
        if (!opened && Model.Loaded && Environment.GetEnvironmentVariable("SNAKE_OPEN") is { Length: > 0 } what)
        {
            opened = true;
            DispatcherQueue.TryEnqueue(() => Open(what.Split(':')));
        }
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
        if (Model.Problem is null) return false;
        if (Model.Computer is not null)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Warning, $"{Model.Here} cannot be reached", Model.Problem));
            return true;
        }
        var title = Model.HelperMissing ? "The helper is not running" : "The helper cannot be asked";
        var message = Model.HelperMissing ? "Snake routes through a small background service. Install or start it on the Helper page." : Model.Problem;
        page.Children.Add(Ui.Info(InfoBarSeverity.Warning, title, message, show is null ? null : Ui.Button("Open Helper", null, () => show("helper"))));
        return true;
    }
}
