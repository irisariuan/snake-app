using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The part of the Sync page about this computer as the home device.
public sealed partial class SyncPage
{
    /// Nothing can be asked or changed then; what was read before is old.
    private bool Stopped => Model.Status?.Stopped == true;

    private void HomeOfOthers(StackPanel page, SyncView own)
    {
        page.Children.Add(Ui.Heading(Tr.T("This computer as the home device")));
        if (Stopped)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Informational, Tr.T("Routing is stopped"), Tr.T("Until it starts on the Overview page, no device can sync through this computer.")));
            return;
        }
        if (Model.SyncHome is not { } v)
        {
            page.Children.Add(Model.SyncHomeProblem is { } why ? Ui.Info(InfoBarSeverity.Warning, Tr.T("Not available"), why) : Ui.Note(Tr.T("Asking the helper…")));
            return;
        }
        if (v.FileError.Length > 0)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("The list of devices cannot be read, so nothing can be changed here"), Shown(v.FileError)));
            return;
        }
        var toggle = new ToggleSwitch { IsOn = v.On, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, Tr.T("Let your devices sync through this computer"));
        toggle.Toggled += (_, _) =>
        {
            if (toggle.IsOn != Model.SyncHome?.On) _ = Change(Model.SwitchSyncHome(toggle.IsOn));
        };
        var card = Ui.Card(Ui.Row(Ui.Label(Tr.T("Let your devices sync through this computer"),
            Tr.T("It keeps what they share, locked, and cannot read it unless it syncs too. Best for a computer that is always on: while it sleeps or its routing is off, nothing is synced.")), toggle));
        var rows = (StackPanel)card.Child;
        page.Children.Add(card);
        var runs = v is { On: true, Status.Running: true };
        if (v.On && v.Status is { On: true, Error: { Length: > 0 } error })
            rows.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("Not running"), Shown(error)));
        if (runs && !own.Paired)
            rows.Children.Add(Ui.Row(Ui.Note(Tr.T("This computer\u2019s own policies are not synced.")), Ui.Button(Tr.T("Sync this computer too"), null, () => _ = Change(Model.SyncHere()))));
        if (v.On || v.Devices.Count > 0) Through(page, v, runs);
        if (v.On || v.Doc.Tag.Length > 0 || v.Damaged) Kept(page, v);
    }

    /// The devices that sync through this computer.
    private void Through(StackPanel page, SyncHomeView v, bool runs)
    {
        var pair = Ui.Button(Tr.T("Pair a device…"), Ui.Glyph.Add, () => _ = SyncDialogs.PairHere(Model, Root));
        pair.IsEnabled = runs;
        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Devices that sync through it")), pair));
        if (v.Devices.Count == 0) page.Children.Add(Ui.Card(Ui.Text(Tr.T("No device yet."))));
        foreach (var d in v.Devices)
        {
            var name = d.Name.ControlsShown();
            var remove = Ui.Button(Tr.T("Remove…"), null, () => _ = Asked(Tr.F($"Remove \u201c{name}\u201d?"),
                Tr.T("It can no longer sync through this computer, until it is let in again. It keeps its policies, and the key."), Tr.T("Remove"), () => Model.RemoveSyncDevice(d)));
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(remove, Tr.F($"Remove \u201c{name}\u201d"));
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Devices, 20), Ui.Label(name)), remove)));
        }
    }

    /// The page is built again after a sync: it stays open.
    private bool showsCopies;

    /// What the devices keep here, and its earlier versions.
    private void Kept(StackPanel page, SyncHomeView v)
    {
        page.Children.Add(Ui.Heading(Tr.T("What they keep here")));
        if (v.Trouble.Length > 0) page.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("Needs attention"), Shown(v.Trouble)));
        if (v.Damaged)
        {
            page.Children.Add(Ui.Note(v.Copies.Count > 0
                ? Tr.T("Nothing is synced until you put back an earlier version or begin anew. Your devices keep their policies.")
                : Tr.T("Nothing is synced until you begin anew. Your devices keep their policies.")));
            page.Children.Add(Ui.Button(Tr.T("Begin anew…"), null, () => _ = Asked(Tr.T("Forget what is kept here?"),
                Tr.T("The earlier versions go too. Your devices keep their policies and share them again the next time they sync."), Tr.T("Begin Anew"), Model.ClearSyncHome)));
        }
        else if (v.Doc.Tag.Length > 0 || v.Trouble.Length == 0) page.Children.Add(Ui.Note(v.Doc.Tag.Length > 0 ? Changed(v.Doc) : Tr.T("Nothing yet.")));
        if (v.Copies.Count == 0) return;
        var copies = Ui.Stack(8, Ui.Note(Tr.T("If something went wrong on all your devices, put back a version from before it.")));
        foreach (var c in v.Copies)
            copies.Children.Add(Ui.Row(Ui.Text(Changed(c)), Ui.Button(Tr.T("Put back…"), null, () => _ = Asked(Tr.T("Put back this version?"),
                Tr.F($"It is from {When(c.At)}. Your devices use its policies again. What was changed since then is kept as a copy, switched off, and what was deleted can come back."), Tr.T("Put Back"), () => Model.RestoreSync(c)))));
        var all = new Expander { Header = Tr.T("Earlier versions"), IsExpanded = showsCopies || v.Damaged, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch, Content = copies };
        all.Expanding += (_, _) => showsCopies = true;
        all.Collapsed += (_, _) => showsCopies = false;
        page.Children.Add(all);
    }

    private static string Changed(SyncCopy c) => c.By.Length > 0 ? Tr.F($"Changed {When(c.At)} by \u201c{c.By.ControlsShown()}\u201d") : Tr.F($"Changed {When(c.At)}");

    private async Task Asked(string title, string message, string yes, Func<Task<string?>> change)
    {
        if (await Ui.Confirm(Root, title, message, yes)) await Change(change());
    }
}
