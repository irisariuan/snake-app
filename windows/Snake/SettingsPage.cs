using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Settings that are not one policy's: the defaults every policy and
/// folder falls back to, and what this computer does about encrypted
/// DNS where no policy or folder chose for itself. One form, no dialogs: a change is
/// saved 0.8 s after the last edit; when the helper refuses it, the page
/// says why and goes back to the saved settings.
public sealed class SettingsPage : LivePage
{
    private readonly Microsoft.UI.Dispatching.DispatcherQueueTimer timer;
    private readonly InterceptionState interception;
    private InterceptionSettings? intercepts;
    private Func<(string? form, Action<ClientConfig>? apply, string? problem)>? read;
    private string? saved, seen;
    private DateTime seenAt;
    private bool saving;

    public SettingsPage(AppModel model) : base(model)
    {
        interception = new(model);
        timer = Microsoft.UI.Dispatching.DispatcherQueue.GetForCurrentThread().CreateTimer();
        timer.Interval = TimeSpan.FromMilliseconds(200);
        timer.Tick += (_, _) => _ = Tick();
        Loaded += (_, _) => timer.Start();
        Unloaded += (_, _) =>
        {
            timer.Stop();
            // The last edit is not lost with the page.
            if (read?.Invoke() is { form: { } form, apply: { } apply } && form != (sending ?? saved)) _ = SaveLeft(apply);
        };
    }

    /// The form whose save is under way.
    private string? sending;

    private async Task SaveLeft(Action<ClientConfig> apply)
    {
        if (await Model.Save(apply) is { } refused && refused != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Model.NotSaved, refused);
    }

    protected override string Key() => Json.Write(new
    {
        Model.Problem, Model.Config.Global, Model.Config.BlockDot, Model.Config.BlockDoh, Model.Config.DohCanary, Model.Config.DnsLists, Model.Config.OtherDns, Model.Config.SniffSni, Model.Status?.Features,
        t = Model.Config.Tunnels.Select(t => new { t.Id, t.Label }).ToList(),
    });

    /// interception: the page starts there.
    protected override void Open(string[] what)
    {
        if (what[0] == "interception") _ = ShowInterception();
    }

    private async Task ShowInterception()
    {
        await Task.Delay(1000); // read and laid out first
        intercepts?.StartBringIntoView(new BringIntoViewOptions { VerticalAlignmentRatio = 0, AnimationDesired = false });
    }

    /// Looks at the form; once it has stayed the same for 0.8 s and
    /// differs from what was saved, saves it.
    private async Task Tick()
    {
        if (read is null || saving) return;
        var (form, apply, problem) = read();
        status.Text = problem is null ? "" : Tr.T("Not saved yet: ") + problem;
        status.Visibility = problem is null ? Visibility.Collapsed : Visibility.Visible;
        if (form != seen) { seen = form; seenAt = DateTime.UtcNow; return; }
        if (form is null || apply is null || form == saved || DateTime.UtcNow - seenAt < TimeSpan.FromMilliseconds(800)) return;
        saving = true;
        // The page already shows what is being saved: no redraw, so the
        // field being typed in keeps its place.
        HoldRedraw = true;
        sending = form;
        var refused = await Model.Save(apply);
        sending = null;
        HoldRedraw = false;
        if (refused == AppModel.UndoneWithEarlier) { Rebuild(); saving = false; return; }
        if (refused is null) { saved = form; KeepAsShown(); saving = false; return; }
        await Ui.Tell(Root, Model.NotSaved, refused);
        // Back to the settings the helper has.
        Rebuild();
        saving = false;
    }

    private TextBlock status = new();

    protected override void Build(StackPanel page)
    {
        read = null;
        page.Children.Add(Ui.Title(Titled(Tr.T("Default"))));
        if (HelperProblem(page)) return;
        page.Children.Add(Ui.Note(Tr.T("A policy's own setting wins, then its folder's, then the ones here. Changes are saved as you make them.")));
        // A new one each build: WinUI refuses an element still in the old page.
        status = new TextBlock { Foreground = Ui.Brush("SystemFillColorCriticalBrush"), TextWrapping = TextWrapping.Wrap, Visibility = Visibility.Collapsed };
        page.Children.Add(status);
        var c = Model.Config;
        var g = c.Copy().Global ?? new Settings();
        var (tunnels, readTunnels) = Editors.TunnelOrder(c, g.Tunnels ?? [], Tr.T("None ticked: each policy chooses its own tunnels."));
        var kill = new ToggleSwitch
        {
            Header = Tr.T("Kill switch: when no tunnel works"), IsOn = g.KillSwitch == true,
            OnContent = Tr.T("Refuse the connections"), OffContent = Tr.T("Let them go out directly"),
        };
        var (leak, readLeak) = Editors.LeakEditor(c, Model.Status, g.Leak, null, top: true);
        ComboBox Wide(string header, string? value)
        {
            var b = new ComboBox { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch };
            b.Items.Add(Tr.T("Set by each policy"));
            b.Items.Add(Tr.T("Block for all"));
            b.Items.Add(Tr.T("Allow for all"));
            b.SelectedIndex = value switch { Words.Always => 1, Words.Never => 2, _ => 0 };
            return b;
        }
        string? Word(ComboBox b) => b.SelectedIndex switch { 1 => Words.Always, 2 => Words.Never, _ => null };
        var dot = Wide(Tr.T("DNS over TLS (port 853)"), c.BlockDot);
        var doh = Wide(Tr.T("Well-known DNS over HTTPS servers"), c.BlockDoh);
        // The person's own names may not be those of Firefox and iCloud.
        var own = c.DnsLists?.OwnCanary;
        var ownNames = own is null ? "" : string.Join(", ", own.Take(4)) + (own.Count > 4 ? "\u2026" : "");
        var canary = new ToggleSwitch
        {
            Header = Tr.T("Ask browsers to turn their own encrypted DNS off"), IsOn = c.DohCanary != false,
            OnContent = own is null ? Tr.T("On: the names Firefox and iCloud Private Relay check are answered \"no such name\"") : Tr.T("On"), OffContent = Tr.T("Off"),
        };
        var knowsNames = Model.Status?.Knows("sniff_sni") ?? true;
        var names = new ToggleSwitch { Header = Tr.T("Recognise sites by server name"), IsOn = c.SniffSni == true, IsEnabled = knowsNames, OnContent = Tr.T("On"), OffContent = Tr.T("Off") };
        var knowsLists = Model.Status?.Knows("dns_lists") ?? true;
        var lists = new Button { Content = Tr.T("Edit the blocked DNS servers\u2026"), IsEnabled = knowsLists };
        lists.Click += async (_, _) =>
        {
            lists.IsEnabled = false; // a second click while it is read opens no second one
            try { await DnsListsDialog.Show(Root, Model); }
            finally { lists.IsEnabled = knowsLists; }
        };
        var blocked = Ui.Stack(6, lists);
        if (own is not null) blocked.Children.Insert(0, Ui.Note(own.Count == 0 ? Tr.T("The list of these names is empty, so this does nothing.") : Tr.F($"Answers {ownNames} with \"no such name\".")));
        if (!knowsLists) blocked.Children.Add(Editors.Older(false));
        var otherDns = new ComboBox { Header = Tr.T("Other lookups go"), HorizontalAlignment = HorizontalAlignment.Stretch };
        otherDns.Items.Add(Tr.T("Directly"));
        foreach (var t in c.Tunnels) otherDns.Items.Add(Tr.F($"Through {t.Label}"));
        otherDns.SelectedIndex = Math.Max(0, c.Tunnels.FindIndex(t => t.Id == c.OtherDns) + 1);
        page.Children.Add(Ui.Card(Ui.Stack(14, Ui.Heading(Tr.T("Tunnels")), Ui.Note(Tr.T("For policies that choose none.")), tunnels, kill)));
        page.Children.Add(Ui.Card(Ui.Stack(14, Ui.Heading(Tr.T("Leak protection")), leak)));
        page.Children.Add(Ui.Card(Ui.Stack(14, Ui.Heading(Tr.T("Encrypted DNS")), Ui.Note(Tr.F($"On {Model.Here}, for every app, or left to each policy's leak protection. A choice made in a policy or folder wins over these.")), dot, doh, canary, blocked, names,
            knowsNames ? Ui.Note(Tr.T("For apps that use their own encrypted DNS: Snake reads the site's name where a secure connection begins (port 443). Sites that hide their name (ECH) are not recognised.")) : Editors.Older(false))));
        var lookups = Ui.Stack(14, Ui.Heading(Tr.T("DNS lookups")), otherDns,
            Ui.Note(Tr.T("A lookup goes the way of the program that asked for it (its policy's tunnel). This choice covers lookups no policy takes, except where a saved router carries the traffic; if that tunnel can't answer, they go out directly.")));
        if (Model.Computer is null)
            lookups.Children.Add(Ui.Note(Tr.T("On Windows most programs don't ask themselves: they hand names to the system's DNS Client service, which runs as svchost.exe, so their lookups count as the system's and follow this choice. Programs that ask a DNS server directly, such as a browser with its own DNS, follow their policy.")));
        page.Children.Add(Ui.Card(lookups));
        if (Model.Computer is null)
        {
            // Saves by itself, apart from the form above.
            page.Children.Add(intercepts = new InterceptionSettings(Model, interception));
            ThisApp(page);
        }
        read = () =>
        {
            var (l, problem) = readLeak();
            if (problem is not null) return (null, null, problem);
            var next = c.Copy().Global ?? new Settings();
            next.Tunnels = readTunnels();
            next.KillSwitch = kill.IsOn ? true : null;
            next.Leak = l;
            next.Tidy();
            var global = next.SaysNothing ? null : next;
            var bdot = Word(dot);
            var bdoh = Word(doh);
            bool? can = canary.IsOn ? null : false;
            bool? sniff = names.IsOn ? true : null;
            var other = otherDns.SelectedIndex > 0 ? c.Tunnels[otherDns.SelectedIndex - 1].Id : null;
            var form = Json.Write(new { global, bdot, bdoh, can, sniff, other });
            return (form, cfg =>
            {
                cfg.Global = global;
                cfg.BlockDot = bdot;
                cfg.BlockDoh = bdoh;
                cfg.DohCanary = can;
                cfg.SniffSni = sniff;
                cfg.OtherDns = other;
            }, null);
        };
        saved = seen = read().form;
    }

    private static void ThisApp(StackPanel page)
    {
        // This app's own choice, kept on this computer (not the helper's).
        var tray = new ToggleSwitch { Header = Tr.T("Show Snake in the notification area"), IsOn = MainWindow.TrayWanted };
        tray.Toggled += (_, _) => MainWindow.TrayWanted = tray.IsOn;
        var ask = new ToggleSwitch { Header = Tr.T("Ask before quitting"), IsOn = MainWindow.AsksBeforeQuitting };
        ask.Toggled += (_, _) => MainWindow.AsksBeforeQuitting = ask.IsOn;
        page.Children.Add(Ui.Card(Ui.Stack(14, Ui.Heading(Tr.T("This app")), tray,
            Ui.Note(Tr.T("With the icon shown, closing the window leaves Snake in the notification area; click the icon to open it again. Without it, closing the window closes Snake. Routing goes on either way: the helper does it. Quit\u2026 asks whether to stop routing too.")),
            ask, Ui.Note(Tr.T("Off, Quit stops routing at once, unless other devices use this computer as their Snake Server.")))));
    }
}
