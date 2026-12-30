using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// What interception does on this computer, as the helper last said. A page
/// keeps it, so that its parts can be built anew without asking again.
internal sealed class InterceptionState(AppModel model)
{
    public InterceptionStatus? Status { get; set; }
    public Authority? Authority { get; set; }
    /// Whether Windows trusts the authority (null: not asked yet).
    public bool? Trusted { get; set; }
    public string? Problem { get; private set; }
    /// Counts what the person did: an answer asked for before is dropped.
    public int Turn { get; set; }
    /// The certificate is being changed.
    public bool Busy { get; set; }
    /// The list of what is left alone is open.
    public bool ListOpen { get; set; }

    /// trust: also whether Windows trusts the certificate.
    public async Task Read(bool trust)
    {
        var mine = Turn;
        try
        {
            var s = await model.Helper.InterceptionAsync();
            if (mine != Turn) return;
            (Status, Problem) = (s, null);
            if (s.Ca is null) (Authority, Trusted) = (null, null);
            else if (Authority?.Info.Fingerprint != s.Ca.Fingerprint)
            {
                var a = await model.Helper.AuthorityAsync();
                if (mine != Turn) return;
                (Authority, Trusted) = (a, null);
            }
            if (trust && Authority is { } now && !model.Demo)
            {
                var t = await Task.Run(now.IsTrusted);
                if (mine == Turn) Trusted = t;
            }
        }
        catch (Exception e)
        {
            if (mine == Turn) Problem = model.Said(e);
        }
    }

    /// Shows an empty list at once; it comes back when the helper refuses.
    /// Returns why it did.
    public async Task<string?> AskAgain(Action redraw)
    {
        if (Status is not { } was) return null;
        Turn++;
        Status = new InterceptionStatus { On = was.On, Ca = was.Ca, Problem = was.Problem };
        redraw();
        string? why = null;
        try { Status = await model.Helper.AskAgainAsync(); }
        catch (Exception e) { (Status, why) = (was, model.Said(e)); }
        Turn++;
        redraw();
        return why;
    }
}

/// A part of a page that reads what interception does while it is on screen,
/// and is built anew only when what it shows has changed.
internal abstract class InterceptionPart : UserControl
{
    protected AppModel Model { get; }
    protected InterceptionState State { get; }
    private readonly StackPanel body = new() { Spacing = 12 };
    protected string? shown;
    /// Counts how often the part came on or left the screen; odd: on it.
    private int turns;

    protected InterceptionPart(AppModel model, InterceptionState state)
    {
        (Model, State) = (model, state);
        HorizontalAlignment = HorizontalAlignment.Stretch;
        HorizontalContentAlignment = HorizontalAlignment.Stretch;
        Content = body;
        Loaded += (_, _) =>
        {
            if (turns % 2 == 1) return;
            Model.Changed += Redraw;
            _ = Follow(++turns);
        };
        Unloaded += (_, _) =>
        {
            if (turns % 2 == 0) return;
            Model.Changed -= Redraw;
            turns++;
        };
    }

    /// The window's: a message can come after the person went to another page.
    protected static XamlRoot Root => MainWindow.Main.Content.XamlRoot;
    protected bool Known => Model.Status?.Knows("mitm") ?? true;
    protected Interception Settings => Model.Config.Mitm ?? new();

    /// There is something to read.
    protected virtual bool Reads => Model.Problem is null && Known && Model.Status is not null;
    protected virtual bool ReadsTrust => false;
    protected abstract string Key();
    protected abstract void Build(StackPanel page);

    protected void Redraw()
    {
        var key = Key();
        if (key == shown) return;
        shown = key;
        body.Children.Clear();
        Build(body);
        // Nothing to show takes no room either.
        Visibility = body.Children.Count > 0 ? Visibility.Visible : Visibility.Collapsed;
    }

    private async Task Follow(int mine)
    {
        while (turns == mine)
        {
            // Closed to the tray, nobody looks at it.
            if (Reads && MainWindow.Main.AppWindow.IsVisible)
            {
                await State.Read(ReadsTrust);
                if (turns != mine) return;
                Redraw();
            }
            await MainWindow.Main.Round(2000);
        }
    }

    protected async Task AskAgain()
    {
        if (await State.AskAgain(Redraw) is { } why) await Ui.Tell(Root, Tr.T("Could not ask again"), why);
    }
}

/// The sites whose connections are left alone since a certificate was
/// refused, for the Activity page: one row that opens.
internal sealed class LeftAlonePart : InterceptionPart
{
    public LeftAlonePart(AppModel model, InterceptionState state) : base(model, state) => Redraw();

    protected override bool Reads => base.Reads && Settings.On == true;

    protected override string Key() => Json.Write(new { Settings.On, State.Status?.List });

    protected override void Build(StackPanel page)
    {
        if (Settings.On != true || State.Status?.List is not { Count: > 0 } list) return;
        var rows = Ui.Stack(12,
            Ui.Row(Ui.Note(Tr.T("Some apps accept only their own site\u2019s certificate, so nothing can open their connections. Snake tries again after a while.")), Ui.Button(Tr.T("Ask again"), Ui.Glyph.Refresh, () => _ = AskAgain())));
        foreach (var p in list)
            rows.Children.Add(Ui.Row(Ui.Label((p.App.DisplayName.Length > 0 ? p.App.DisplayName + " \u00b7 " : "") + p.Name, Format.Sentence(p.Reason)),
                Ui.Note(p.Blocked == true ? Tr.T("Blocked") : Tr.T("Left alone"))));
        var box = new Expander
        {
            Header = $"{Tr.T("Not intercepted")} ({list.Count})", Content = rows, IsExpanded = State.ListOpen,
            HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
        };
        box.Expanding += (_, _) => State.ListOpen = true;
        box.Collapsed += (_, _) => State.ListOpen = false;
        page.Children.Add(box);
    }
}

/// HTTPS interception on this computer, a part of the settings: the switch,
/// how it works and the certificate. Which sites are opened and the content
/// rules are in the policies, and what goes through is on the Activity page.
internal sealed class InterceptionSettings : InterceptionPart
{
    public InterceptionSettings(AppModel model, InterceptionState state) : base(model, state) => Redraw();

    private bool KnowsEch => Model.Status?.Knows("mitm_ech") ?? true;
    private bool KnowsOpenEch => Model.Status?.Knows("open_ech") ?? true;
    private bool KnowsKept => Model.Status?.Knows("keep_bodies") ?? true;
    private bool KnowsUnseen => Model.Status?.Knows("mitm_requests") ?? true;
    private bool KnowsAccept => Model.Status?.Knows("mitm_accept") ?? true;
    protected override bool ReadsTrust => true;

    protected override string Key() => Json.Write(new { Known, KnowsEch, KnowsOpenEch, KnowsKept, KnowsUnseen, KnowsAccept, Model.Config.Mitm, State.Status?.Problem, f = State.Authority?.Info.Fingerprint, State.Trusted, why = State.Problem, State.Busy });

    protected override void Build(StackPanel page)
    {
        var m = Settings;
        var all = Ui.Stack(14, Ui.Heading(Tr.T("HTTPS interception")),
            Switch(Tr.T("Intercept HTTPS"), Tr.T("Snake opens the secure connections to the sites in the MITM tabs of your policies, so that you can look into them and change them."), m.On == true, on => Change(x => x.On = on ? true : null), Known));
        page.Children.Add(Ui.Card(all));
        if (!Known)
        {
            all.Children.Add(Editors.Older(false));
            return;
        }
        if ((string.IsNullOrEmpty(State.Status?.Problem) ? State.Problem : State.Status.Problem) is { } why) all.Children.Add(Ui.Info(InfoBarSeverity.Error, "", Format.Sentence(why)));
        if (m.On == true)
        {
            all.Children.Add(Ui.Note(Tr.T("Between the app and Snake the connection is secured with a certificate that only this computer has, and between Snake and the site with the site\u2019s own. Snake checks that one against the certificates Windows trusts, and does less than a browser: it does not look up whether it was revoked.")));
            all.Children.Add(Upgrade(m));
            all.Children.Add(OpenHidden(m));
            all.Children.Add(Switch(Tr.T("Block apps that refuse the certificate"), Tr.T("Off: their connections to the site go on unopened."), m.BlockRefused == true, on => Change(x => x.BlockRefused = on ? true : null)));
            all.Children.Add(Switch(Tr.T("Capture in background"), Tr.T("Snake notes the newest requests to these sites also while Activity is closed. It keeps their full address, which can hold private codes, the app and the result in memory only. Off: requests are noted only while Activity is open."), m.OnlyWatched != true, on => Change(x => x.OnlyWatched = !on), KnowsUnseen));
            if (!KnowsUnseen) all.Children.Add(Editors.Older(false));
            Kept(all, m);
        }
        // Also while it is off: what comes in then is used once it is on.
        all.Children.Add(Switch(Tr.T("Accept incoming MITM rules"), Tr.T("On: new versions of MITM rule lists from their web address, and new redirect: rules from a router that this device follows are used at once. So whoever can change those can have Snake read and change more of your traffic without asking you. Off: they wait for your yes. What waits already needs your yes in any case. This switch counts for this device only."), m.AcceptIncoming == true, on => Change(x => x.AcceptIncoming = on), KnowsAccept));
        if (!KnowsAccept) all.Children.Add(Editors.Older(false));
        // Off, there is only something to do while Windows still trusts it.
        if (State.Authority is { } a && (m.On == true || State.Trusted == true || State.Busy)) Certificate(page, a);
    }

    private void Kept(StackPanel all, Interception m)
    {
        var choices = m.KeptChoices;
        var kept = new ComboBox { MinWidth = 160, IsEnabled = KnowsKept };
        AutomationProperties.SetName(kept, Tr.T("Keep of each body"));
        foreach (var (_, name) in choices) kept.Items.Add(name);
        kept.SelectedIndex = choices.FindIndex(x => x.Value == (m.KeepBodies ?? 0));
        kept.SelectionChanged += (_, _) =>
        {
            if (kept.SelectedIndex >= 0) Change(x => x.KeepBodies = choices[kept.SelectedIndex].Value);
        };
        all.Children.Add(Ui.Row(Ui.Label(Tr.T("Keep of each body"), Tr.T("How much of each request and answer is kept while live traffic is on. Small pictures are kept whole.")), kept));
        if (!KnowsKept) all.Children.Add(Editors.Older(false));
        all.Children.Add(Ui.Note(Tr.T("The requests to these sites are in Activity. Switch on Live traffic there to see their headers and bodies too.")));
        if (m.KeepBodies is not (null or 0)) all.Children.Add(Ui.Note(Tr.T("Larger bodies go to files on this device that other users and apps cannot read. Snake deletes them when you clear the requests or switch live traffic off, and when it stops. It leaves 1 GB of the storage free.")));
    }

    private void Certificate(StackPanel page, Authority a)
    {
        var state = State.Trusted switch
        {
            true => Tr.T("Windows trusts the certificate"),
            false => Tr.T("Windows does not trust the certificate yet"),
            null => Tr.T("Certificate"),
        };
        var trust = State.Trusted == true
            ? Ui.Button(Tr.T("Stop trusting"), null, () => _ = Trust(a, false))
            : Ui.Button(Tr.T("Trust\u2026"), null, () => _ = Trust(a, true), accent: true);
        var renew = Ui.Button(Tr.T("New certificate\u2026"), null, () => _ = Renew());
        trust.IsEnabled = !State.Busy && !Model.Demo && State.Trusted is not null;
        renew.IsEnabled = !State.Busy;
        page.Children.Add(Ui.Card(Ui.Heading(Tr.T("Certificate for HTTPS interception")),
            Ui.Row(Ui.Lead(Ui.Icon(State.Trusted == true ? Ui.Glyph.Completed : Ui.Glyph.Lock, 20), Ui.Label(state, $"{a.Info.Subject} \u00b7 {Tr.F($"valid until {a.Info.NotAfter.ToLocalTime().ToString("d")}")}")), Ui.Across(8, trust, renew)),
            Ui.Note(Tr.T("Apps refuse intercepted sites until Windows trusts the certificate. Windows may ask you to confirm. It is trusted for your user account only, and its key never leaves this computer. Stop trusting it when you no longer use interception. Firefox reads what Windows trusts only when it starts: close it and open it again. If it still refuses, choose \u201cAsk again\u201d under \u201cNot intercepted\u201d in Activity."))));
    }

    private static Grid Switch(string title, string note, bool on, Action<bool> change, bool enabled = true)
    {
        var toggle = new ToggleSwitch { IsOn = on, OnContent = Tr.T("On"), OffContent = Tr.T("Off"), MinWidth = 0, IsEnabled = enabled };
        AutomationProperties.SetName(toggle, title);
        toggle.Toggled += (_, _) => change(toggle.IsOn);
        return Ui.Row(Ui.Label(title, note), toggle);
    }

    /// The switch for ECH, and the way back from the earlier setting.
    private StackPanel Upgrade(Interception m)
    {
        var only = m.EchOnly == true;
        var row = Switch(Tr.T("Upgrade connections to ECH"), Tr.T("Snake hides the site\u2019s name from the network (ECH) where the site can do that, also when the app does not. Off: the name goes on as the app sent it. This never changes which sites are opened."), m.EchAsSent != true, on => Change(x => x.EchAsSent = on ? null : true), KnowsEch && !only);
        var all = Ui.Stack(12);
        if (only)
        {
            all.Children.Add(Ui.Note(Tr.T("Snake opens only sites whose name can be hidden, because of an earlier setting. All listed sites can be opened now.")));
            all.Children.Add(Ui.Button(Tr.T("Open all listed sites"), null, () => Change(x => x.EchOnly = null)));
        }
        all.Children.Add(row);
        if (!KnowsEch) all.Children.Add(Editors.Older(false));
        return all;
    }

    /// The switch for sites whose name programs hide themselves.
    private StackPanel OpenHidden(Interception m)
    {
        var all = Ui.Stack(12);
        all.Children.Add(Switch(Tr.T("Open sites that apps hide (experimental)"), Tr.T("Some browsers hide which site they connect to (ECH), and Snake leaves those connections alone. On: the sites in the MITM tabs of your policies are opened then too, and Snake itself hides their name from the network. Snake does not look into other sites, and their names stay hidden. Now and then a site may not load for a few minutes.") + " " + Tr.T("A browser that uses its own encrypted DNS must first have accepted Snake\u2019s certificate at another of these sites, each time Snake starts."), m.OpenEch == true, on => Change(x => x.OpenEch = on ? true : null), KnowsOpenEch));
        if (!KnowsOpenEch) all.Children.Add(Editors.Older(false));
        return all;
    }

    /// Shows a change at once and saves it; a refusal undoes it.
    private async void Change(Action<Interception> change) => await Report(await Model.Save(c => c.Intercept(change)));

    private async Task Report(string? why)
    {
        // Undone with a refused change before it: that one's message already said so.
        if (why is null) return;
        if (why != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Model.NotSaved, why);
        shown = null;
        Redraw();
    }

    /// Windows shows a window of its own when it asks.
    private async Task Trust(Authority a, bool on)
    {
        State.Busy = true;
        State.Turn++;
        Redraw();
        string? why = null;
        try
        {
            if (await Task.Run(() => a.Trust(on))) State.Trusted = await Task.Run(a.IsTrusted);
        }
        catch (Exception e) { why = Format.Sentence(e.Message); }
        State.Turn++;
        State.Busy = false;
        Redraw();
        if (why is not null) await Ui.Tell(Root, on ? Tr.T("The certificate is not trusted") : Tr.T("The certificate is still trusted"), why);
        // Apps that refused it before are left alone otherwise.
        else if (on && State.Trusted == true) await AskAgain();
    }

    private async Task Renew()
    {
        if (!await Ui.Confirm(Root, Tr.T("Make a new certificate?"), Tr.T("The one there is stops working at once. Windows has to trust the new one then."), Tr.T("Make a new certificate"))) return;
        State.Busy = true;
        State.Turn++;
        Redraw();
        string? why = null, kept = null;
        var old = State.Trusted == true && !Model.Demo ? State.Authority : null;
        try
        {
            var a = await Model.Helper.NewAuthorityAsync();
            (State.Authority, State.Trusted) = (a, null);
            if (State.Status is { } s) (s.Ca, s.List) = (a.Info, []);
        }
        catch (Exception e) { why = Model.Said(e); }
        // The old one is of no use any more, now that there is a new one.
        if (why is null && old is not null)
        {
            try { if (!await Task.Run(() => old.Trust(false))) kept = ""; }
            catch (Exception e) { kept = Format.Sentence(e.Message); }
        }
        State.Turn++;
        State.Busy = false;
        Redraw();
        if (why is not null) await Ui.Tell(Root, Tr.T("There is no new certificate"), why);
        if (kept is not null) await Ui.Tell(Root, Tr.T("The old certificate is still trusted"), kept);
    }
}
