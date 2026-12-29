using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Keeping this computer's policies the same as those of the person's other
/// Windows and Android devices, through a home device (SyncModel.cs), which
/// can be this computer (SyncHomeModel.cs).
public sealed partial class SyncPage : LivePage
{
    /// Counts the times it came on screen: the loop of an earlier one ends.
    private int round;

    public SyncPage(AppModel model) : base(model)
    {
        Loaded += async (_, _) =>
        {
            var mine = ++round;
            while (mine == round)
            {
                // Closed to the tray, nobody looks at it.
                if (MainWindow.Main.AppWindow.IsVisible)
                {
                    await Model.RefreshSyncHome();
                    await Model.RefreshKept();
                }
                await Task.Delay(2000);
            }
        };
        Unloaded += (_, _) => round++;
    }

    public override bool NeedsSettings => false;

    /// Without what is not shown: the settings' revision changes with every save.
    protected override string Key() => Json.Write(new
    {
        Model.Problem, Known = Model.Status is not null, Model.SyncProblem, Unread = Model.Sync is null,
        Model.Sync?.Home, Model.Sync?.Here, Model.Sync?.Addr, Model.Sync?.On, Model.Sync?.Busy, Model.Sync?.HasKey, Model.Sync?.Last, Model.Sync?.Needs, Model.Sync?.KeyFrom, Model.Sync?.LinkName, Model.Sync?.Notes, Model.Sync?.FileError,
        Trouble = Model.Sync?.Problem, Model.Sync?.OwnSwitches, Model.Sync?.OwnDns, Model.Sync?.Tunnels, OwnTunnels = Model.Config.Tunnels.Select(t => new { t.Id, t.Label }), Lacks = Lacks.Select(m => new { Id = m.Id(), m.Name }), Model.Kept, Model.KeptProblem, Model.SyncHome, Model.SyncHomeProblem, Stopped,
    });

    /// sync-pair, sync-take, sync-give, sync-home-pair, sync-kept, sync-keep, sync-switches.
    protected override void Open(string[] what)
    {
        _ = what[0] switch
        {
            "sync-pair" => SyncDialogs.Pair(Model, Root),
            "sync-take" => SyncDialogs.TakeKey(Model, Root),
            "sync-give" => SyncDialogs.GiveKey(Model, Root),
            "sync-home-pair" => SyncDialogs.PairHere(Model, Root),
            "sync-kept" => ShowKept(),
            "sync-keep" => KeepHere(new() { Kind = "policy", Id = "1", Name = "Work" }, true),
            "sync-switches" => OffAndOn(),
            _ => Task.CompletedTask,
        };
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Title(Tr.T("Sync")));
        if (HelperProblem(page)) return;
        if (Model.Sync is not { } v)
        {
            page.Children.Add(Model.SyncProblem is { } why ? Ui.Info(InfoBarSeverity.Warning, Tr.T("Not available"), why) : Ui.Note(Tr.T("Asking the helper…")));
            return;
        }
        if (v.FileError.Length > 0)
        {
            page.Children.Add(Ui.Info(InfoBarSeverity.Error, Tr.T("Needs attention"), Shown(v.FileError)));
            page.Children.Add(Ui.Note(Tr.T("Nothing is synced until this device is disconnected and paired again. Its policies stay.")));
            page.Children.Add(Disconnect());
        }
        else if (v.Home.Length == 0)
        {
            page.Children.Add(Ui.Card(Ui.Stack(12,
                Ui.Text(Tr.T("Keeps your policies the same on this device and your other Windows and Android devices. A home device, such as a computer that is always on, keeps them for all of them. They are locked with a key that only your syncing devices have.")),
                Ui.Button(Tr.T("Pair with a home device…"), Ui.Glyph.Link, () => _ = SyncDialogs.Pair(Model, Root), accent: true))));
            page.Children.Add(What());
        }
        else Synced(page, v);
        // Each device has one home device: one that syncs through another is seldom one too.
        if ((v.Home.Length == 0 && v.FileError.Length == 0) || v.Here || Model.SyncHome is { On: true } or { Devices.Count: > 0 }) HomeOfOthers(page, v);
    }

    /// This computer syncs, or would if nothing were in the way.
    private void Synced(StackPanel page, SyncView v)
    {
        var home = v.Home.ControlsShown();
        var toggle = new ToggleSwitch { IsOn = v.On, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(toggle, Tr.T("Sync policies"));
        toggle.Toggled += (_, _) =>
        {
            if (toggle.IsOn != Model.Sync?.On) _ = Change(Model.SwitchSync(toggle.IsOn));
        };
        var card = Ui.Card(Ui.Row(Ui.Label(Tr.T("Sync policies"), v.Here ? Tr.T("Through this computer itself") : Tr.F($"Through \u201c{home}\u201d")), toggle));
        var rows = (StackPanel)card.Child;
        page.Children.Add(card);
        if (v.On)
        {
            var now = Ui.Button(v.Busy ? Tr.T("Syncing…") : Tr.T("Sync now"), Ui.Glyph.Refresh, () => _ = Change(Model.SyncNow()));
            now.IsEnabled = !v.Busy;
            rows.Children.Add(Ui.Row(Ui.Note(v.Last is { } last ? Tr.F($"Last synced: {When(last)}") : Tr.T("Not synced yet")), now));
            if (v.Problem.Length > 0) rows.Children.Add(Ui.Info(InfoBarSeverity.Warning, Tr.T("Needs attention"), Shown(v.Problem)));
            Needs(rows, v, home);
        }
        if (v.On && v.HasKey)
        {
            page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Your other devices")), Ui.Button(Tr.T("Add a device…"), Ui.Glyph.Add, () => _ = SyncDialogs.GiveKey(Model, Root))));
            page.Children.Add(Ui.Note(Tr.F($"First pair the other device with \u201c{home}\u201d. Then this device hands it the key, with which it can read your policies and the tunnels that are saved for all devices.")));
        }
        if (v.On)
        {
            ThisDevice(page, v);
            Tunnels(page, v);
        }
        if (v.LinkName.Length > 0) page.Children.Add(Ui.Note(Tr.F($"\u201c{v.LinkName.ControlsShown()}\u201d keeps these devices and iCloud the same.")));
        if (v.Notes.Count > 0)
        {
            page.Children.Add(Ui.Row(Ui.Heading(Tr.T("Notes")), Ui.Button(Tr.T("Clear"), null, () => _ = Change(Model.ClearSyncNotes()))));
            foreach (var n in v.Notes)
                page.Children.Add(Ui.Card(Ui.Label(n.Text ?? Tr.T("Something changed on two devices at the same time. Update Snake to see what."), n.At is { } at ? When(at) : null)));
        }
        page.Children.Add(Ui.Heading(Tr.T("Home device")));
        if (v.Here) page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Computer, 20), Ui.Label(home, Tr.T("This computer"))), Disconnect())));
        else page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.Computer, 20), Ui.Label(home, v.Addr.ControlsShown())),
            Ui.Across(8, Ui.Button(Tr.T("Change address…"), null, () => _ = SyncDialogs.Move(Model, Root)), Disconnect()))));
        if (!v.Here) page.Children.Add(Ui.Note(Tr.F($"While \u201c{home}\u201d sleeps or its routing is off, nothing is synced. Changes wait on each device. Away from home, this device reaches it only while Snake is on, through a Snakey or WireGuard tunnel to it that a policy uses.")));
        page.Children.Add(What());
    }

    /// What the person can do about a problem.
    private void Needs(StackPanel rows, SyncView v, string home)
    {
        var anew = Ui.Button(Tr.T("Begin anew…"), null, () => _ = BeginAnew());
        anew.IsEnabled = !v.Busy;
        switch (v.Needs)
        {
            case SyncView.NeedsKey:
                rows.Children.Add(Ui.Note(Tr.T("Your devices share their policies locked, and this one does not have the key yet. On a device that syncs already, open Sync and choose \u201cAdd a device\u201d. It then shows icons to enter here.")));
                if (v.KeyFrom.Length > 0)
                    rows.Children.Add(Ui.Row(Ui.Text(Tr.F($"\u201c{v.KeyFrom.ControlsShown()}\u201d waits to hand over the key.")),
                        Ui.Button(Tr.T("Enter its icons…"), null, () => _ = SyncDialogs.TakeKey(Model, Root), accent: true)));
                rows.Children.Add(anew);
                break;
            case SyncView.NeedsNew:
                rows.Children.Add(anew);
                break;
            case SyncView.NeedsPairing when v.Here:
                rows.Children.Add(Ui.Note(Tr.T("This computer is not on the list of devices that sync through it any more.")));
                rows.Children.Add(Ui.Button(Tr.T("Sync this computer too"), null, () => _ = Change(Model.SyncHere()), accent: true));
                break;
            case SyncView.NeedsPairing:
                rows.Children.Add(Ui.Note(Tr.F($"\u201c{home}\u201d does not let this device in any more. Pair with it again to go on. For another home device, disconnect first.")));
                rows.Children.Add(Ui.Button(Tr.T("Pair with a home device…"), Ui.Glyph.Link, () => _ = SyncDialogs.Pair(Model, Root), accent: true));
                break;
        }
    }

    /// The page is built again after a sync: it stays open.
    private bool showsWhat;

    /// What goes along, and what does not.
    private Expander What()
    {
        var what = new Expander
        {
            Header = Tr.T("What is synced"), IsExpanded = showsWhat, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Left,
            Content = Ui.Stack(8,
                Ui.Text(Tr.T("Policies, exits, folders, rule lists, extensions, profiles, which policies are on, and the settings for encrypted DNS. Each device asks before it runs an extension that came from another one. Which profile runs, and which one is the default, is up to each device.")),
                Ui.Text(Tr.T("Saved routers stay on the device that has them, and so do tunnels, unless you save them for all devices. An exit from another device blocks its traffic here until this device has one of its tunnels, or you choose one for it. It never goes out directly instead."))),
        };
        what.Expanding += (_, _) => showsWhat = true;
        what.Collapsed += (_, _) => showsWhat = false;
        return what;
    }

    private Button Disconnect() => Ui.Button(Tr.T("Disconnect…"), null, () => _ = End());

    private async Task End()
    {
        var says = Tr.T("Its policies stay as they are.");
        if (Model.Sync is { HasKey: true } or { FileError.Length: > 0 }) says += " " + Tr.T("It forgets the key, though. If no other device has the key, what your devices share cannot be read any more.");
        if (await Ui.Confirm(Root, Tr.T("Stop syncing this device?"), says, Tr.T("Disconnect"))) await Change(Model.EndSync());
    }

    private async Task BeginAnew()
    {
        if (await Ui.Confirm(Root, Tr.T("Replace what your devices share?"), Tr.T("What this device has takes its place. Your other devices keep their policies, but they need the key of this device before they sync again."), Tr.T("Begin Anew")))
            await Change(Model.SyncAnew());
    }

    private async Task Change(Task<string?> change)
    {
        if (await change is not { } problem) return;
        // The helper may have what was shown before: the page is then not redrawn by itself.
        Rebuild();
        await Ui.Tell(Root, Tr.T("That did not work"), problem);
    }

    /// The helper's words, which can hold a name from another device.
    private static string Shown(string said) => Format.Sentence(said).ControlsShown();

    private static string When(DateTimeOffset t) => t.ToLocalTime().ToString("g", System.Globalization.CultureInfo.CurrentCulture);
}
