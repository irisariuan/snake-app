using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;
using Tr = SnakeKit.Tr;

namespace Snake;

/// A part of a page that follows the updater by itself, so the page is not built again for it.
public abstract class UpdatePart : UserControl
{
    protected AppUpdater? Updater { get; } = AppUpdater.Shared;
    private string? shown;

    protected UpdatePart()
    {
        // At once: a page that is built again finds its focus by counting its controls.
        Show();
        Loaded += (_, _) => { if (Updater is not null) Updater.Changed += Show; Show(); };
        Unloaded += (_, _) => { if (Updater is not null) Updater.Changed -= Show; };
    }

    private void Show()
    {
        if (Updater is not { } u) { Visibility = Visibility.Collapsed; return; }
        // The bar alone moves while it downloads.
        var now = $"{u.Now} {u.Problem} {u.Newest} {u.Checked} {AppUpdater.Looks} {u.IsReady}";
        if (now != shown) Content = Make(u);
        shown = now;
        if (Bar is { } bar) bar.Value = u.Done;
    }

    protected ProgressBar? Bar { get; private set; }
    protected abstract UIElement? Make(AppUpdater u);

    /// The version, and the button or how far it is.
    protected StackPanel Offer(AppUpdater u, AppRelease release)
    {
        Bar = null;
        var size = Format.Bytes((ulong)release.Size);
        var part = Ui.Stack(8, Ui.Note(Tr.F($"Version {release.Number}, {size}")));
        if (u.Now == AppUpdater.Doing.Downloading)
        {
            part.Children.Add(Ui.Text(Tr.T("Downloading…")));
            part.Children.Add(Bar = new ProgressBar { Maximum = 100 });
        }
        else if (u.Now == AppUpdater.Doing.Installing) part.Children.Add(Ui.Text(Tr.T("Installing…")));
        else
        {
            if (u.Problem is { } problem) part.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("Not updated"), problem));
            if (u.IsReady) part.Children.Add(Ui.Text(Tr.T("It is downloaded and waits until you install it.")));
            part.Children.Add(Ui.Note(Tr.T("Snake closes for a moment and opens again. Routing goes on meanwhile: the helper does it. When the helper changed too, the Helper page offers the new one.")));
            var update = Ui.Button(u.IsReady ? Tr.T("Install") : Tr.T("Update"), null, () => _ = MainWindow.Main.Update(), accent: true);
            update.IsEnabled = u.Now == AppUpdater.Doing.Nothing;
            update.HorizontalAlignment = HorizontalAlignment.Left;
            part.Children.Add(update);
        }
        return part;
    }
}

/// On the Overview: there is a newer Snake. Nothing with the daily look off, unless it is being installed.
public sealed class UpdateCard : UpdatePart
{
    protected override UIElement? Make(AppUpdater u)
    {
        var busy = u.Now is AppUpdater.Doing.Downloading or AppUpdater.Doing.Installing;
        var release = busy || AppUpdater.Looks ? u.Offered : null;
        Visibility = Ui.Shown(release is not null);
        return release is null ? null : Ui.Card(Ui.Heading(Tr.T("A newer Snake is available")), Offer(u, release));
    }
}

/// In the settings: the daily look, and looking now.
public sealed class UpdateSettings : UpdatePart
{
    protected override UIElement? Make(AppUpdater u)
    {
        var looks = new ToggleSwitch { Header = Tr.T("Look for a newer Snake every day"), IsOn = AppUpdater.Looks, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        looks.Toggled += (_, _) => AppUpdater.Looks = looks.IsOn;
        var all = Ui.Stack(14, Ui.Heading(Tr.T("Updates")), looks,
            Ui.Note(Tr.T("While the app is open, Snake asks GitHub once a day, which sees your address. It downloads nothing until you press Update.")));
        if (u.Offered is { } release) all.Children.Add(Ui.Stack(8, Ui.Text(Tr.T("A newer Snake is available")), Offer(u, release)));
        else
        {
            var look = Ui.Button(u.Now == AppUpdater.Doing.Nothing ? Tr.T("Check now") : Tr.T("Checking…"), null, () => _ = u.Look());
            look.IsEnabled = u.Now == AppUpdater.Doing.Nothing;
            all.Children.Add(Ui.Row(Ui.Text(u.Problem ?? (u.Checked is null ? Tr.T("Not checked yet.") : Tr.T("This app is up to date."))), look));
        }
        all.Children.Add(Ui.Note(Tr.F($"Version {u.Mine}") + (u.Checked is { } at ? "\n" + Tr.F($"Last checked {at.LocalDateTime.ToString("g")}") : "")));
        return Ui.Card(all);
    }
}
