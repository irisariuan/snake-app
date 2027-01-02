using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The MITM tab of a policy: what is opened of the connections it takes. Where
/// the policy has one text, all but the rules of this tab stands below that text.
internal sealed class SitesTab
{
    private readonly Policy opened;
    private readonly RuleEditor? sites;
    private readonly FakeForm? fakes;
    private readonly ContentForm content;
    private readonly TextBlock about = Ui.Note("");
    private readonly Func<bool> takesNothing;
    /// The text of a box that was never on the screen is not read back.
    private bool seen;
    private bool held;
    private bool auto;
    private readonly AppModel model;
    private readonly Func<Policy> typed;
    private readonly bool knowsAuto;
    /// The question whether the rules that wait may be used.
    public StackPanel? Question { get; }
    private readonly StackPanel needed = Ui.Stack(8);
    private readonly StackPanel leads = Ui.Stack(8);
    /// Counts the questions about the sites that need interception.
    private int asked;
    private readonly List<string> lists;
    private readonly List<(string Name, CheckBox Box)> listBoxes = [];
    /// What the box began with.
    private readonly string start;
    /// What is only for one version of the rules.
    private readonly List<(bool Hiss, UIElement Part)> versioned = [];

    /// The lines were checked, or are in another version now.
    public event Action? Checked;

    /// The person said yes to the rules that waited.
    public event Action? Answered;

    /// The person is no longer in the box.
    public event Action? Left;

    /// The lines as they are now.
    public string Text => sites?.Text() ?? start;

    public bool InHiss => Hiss.Is(Text);

    /// It has no rules of its own.
    public bool IsEmpty => string.IsNullOrWhiteSpace(Text) || Hiss.OnlyHeader(Hiss.Lines(Text));

    /// The box with the policy's one text, which has the MITM rules too; null: they stand here.
    private RuleEditor? one;
    /// What is only there with rules in this tab, and what only without.
    private readonly List<(bool One, UIElement Part)> parted = [];

    public void Use(RuleEditor? text)
    {
        one = text;
        if (sites is not null) fakes?.Use(text ?? sites);
        ShowVersion();
        if (seen) Shown();
    }

    private T With<T>(bool oneText, T part) where T : UIElement
    {
        parted.Add((oneText, part));
        return part;
    }

    /// It can be changed here.
    public bool CanChange => sites is not null;

    public bool Locked { set { if (sites is not null) sites.Locked = value; } }

    /// Why its lines cannot get another version now. Those that were agreed to before are used
    /// while new ones wait, but only in the version of the policy.
    public string? Holds => Writing ?? (Waits(Now()) ? Tr.T("The rules in the MITM tab of this policy wait for your yes. Say yes there or take them out, then choose again.") : null);

    /// A form is open.
    private string? Writing => fakes?.Open == true ? Tr.T("Finish or cancel the fake response first (MITM).") : null;

    /// It uses rule lists, which are in version 1.
    public bool HasLists => lists.Count > 0;

    public void SetText(string text)
    {
        if (sites is null || text == sites.Text()) return;
        sites.SetText(text);
        ShowVersion();
    }

    /// What was in the box until now cannot come back with undo.
    public void Forget() => sites?.Forget();

    /// An empty box gets the first line of version 2, or loses it.
    public void Begin(bool hiss)
    {
        if (hiss && string.IsNullOrWhiteSpace(Text)) sites?.BeginHiss();
        else if (!hiss && Hiss.OnlyHeader(Hiss.Lines(Text))) SetText("");
    }

    private void ShowVersion()
    {
        var hiss = one is not null || InHiss;
        foreach (var (two, part) in versioned) part.Visibility = Ui.Shown(two == hiss);
        foreach (var (with, part) in parted) part.Visibility = Ui.Shown(with == one is not null);
        // One that is chosen can always be switched off.
        foreach (var (name, box) in listBoxes) box.IsEnabled = listsKnown && CanChange && (!hiss || lists.Contains(name));
        fakes?.List();
    }

    private T For<T>(bool hiss, T part) where T : UIElement
    {
        versioned.Add((hiss, part));
        return part;
    }

    public StackPanel View { get; }

    /// takesNothing: the policy's other tabs name no traffic. typed: the
    /// policy with the rules as they are in those now.
    public SitesTab(AppModel model, Policy p, Func<bool> takesNothing, Func<Policy> typed)
    {
        (this.model, this.takesNothing, this.typed) = (model, takesNothing, typed);
        opened = p.Copy();
        held = p.MitmHeld == true;
        auto = p.MitmAuto;
        knowsAuto = model.Status?.Knows("mitm_auto") ?? true;
        var known = model.Status?.Knows("policy_mitm") ?? true;
        start = p.Mitm.Count == 0 && p.InHiss() ? Hiss.Header + "\n" : string.Join("\n", p.Mitm);
        // Another computer takes this only from itself.
        var here = model.Computer is null;
        if (known && here) sites = new RuleEditor(model.Helper, RulesText.ModeIntercept, Tr.T("Sites to intercept"), start, "example.com");
        lists = [.. p.MitmLists];
        View = Ui.Stack(12);
        View.Tag = new Editors.Holds(() => Edited ? "edited" : null);
        if (held)
        {
            Question = Ui.Stack(8, Ui.Info(InfoBarSeverity.Warning, "", Tr.T("These rules came from elsewhere, such as another of your devices. They are not used here until you say so.")));
            var use = Ui.Button(Tr.T("Use these rules here"), null, () =>
            {
                held = false;
                Ask();
                Answered?.Invoke();
            });
            use.IsEnabled = here;
            if (lists.Count > 0 || p.IsInHiss() && p.Lists.Exists(n => model.Config.FindList(n) is { } l && Hiss.MayHaveMitm(l.Domains))) Question.Children.Add(Ui.Note(Tr.T("The rule lists chosen below count too. Read them on the Rule Lists page.")));
            Question.Children.Add(use);
        }
        if (model.Config.Redirects(p) is { Count: > 0 } led)
        {
            leads.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", Tr.T("This policy also leads sites elsewhere. Where the rules here open the old site, Snake shows the other one under its name, with Snake’s own certificate.")));
            // Short: another device may have written them.
            leads.Children.Add(Ui.Note(string.Join("\n", led.Take(20).Select(l => (l.Length > 200 ? l[..200] : l).ControlsShown()))));
            if (led.Count > 20) leads.Children.Add(Ui.Note(Tr.F($"and {led.Count - 20} more")));
        }
        // With the rules that wait they are always told; else only where the
        // helper cannot say which sites need interception.
        if (!held && knowsAuto) leads.Visibility = Visibility.Collapsed;
        View.Children.Add(leads);
        View.Children.Add(Ui.Heading(Tr.T("Sites that need interception")));
        var itself = new CheckBox { Content = Tr.T("Intercept sites that need it"), IsChecked = auto, IsEnabled = knowsAuto && here };
        itself.Checked += (_, _) => { auto = true; Ask(); };
        itself.Unchecked += (_, _) => { auto = false; Ask(); };
        View.Children.Add(itself);
        if (!knowsAuto) View.Children.Add(Editors.Older(false));
        View.Children.Add(Ui.Note(Tr.T("A rule with redirect shows another site under the old name. The browser warns that such a page is not secure, unless Snake intercepts the old site and gives its own certificate.")));
        View.Children.Add(Ui.Note(Tr.T("With the switch on, Snake does that by itself for the sites of this policy that need it, while HTTPS interception is on. It can read everything sent to them. !name in the rules below still leaves a site alone.")));
        View.Children.Add(needed);
        if (sites is not null) sites.Left += () => Left?.Invoke();
        if (sites is not null) sites.Checked += () =>
        {
            ShowVersion();
            Checked?.Invoke();
            if (seen) Ask();
        };
        if (!known) View.Children.Add(Editors.Older(false));
        else if (!here) View.Children.Add(Ui.Note(Tr.F($"These rules can be changed only on {model.Computer!.Name} itself.")));
        else if (model.Config.Mitm?.On != true) View.Children.Add(Ui.Note(Tr.T("HTTPS interception is off, so these rules are not used yet. Switch it on in Default.")));
        View.Children.Add(With(false, Ui.Heading(Tr.T("Sites to intercept"))));
        var toRead = sites is null ? Editors.RulesToRead(start) : null;
        if (toRead is not null) AutomationProperties.SetName(toRead, Tr.T("Sites to intercept"));
        View.Children.Add(With(false, sites?.View ?? toRead!));
        if (sites is not null) View.Children.Add(With(false, Ui.Stack(0, For(true, VersionChoice.FormatButton(sites)))));
        if (sites is not null) View.Children.Add((fakes = new FakeForm(model, sites)).View);
        content = new ContentForm(model, p, here);
        View.Children.Add(content.View);
        View.Children.Add(With(false, AddLists(model, here)));
        // Kept requests are this computer's own.
        if (sites is not null)
            View.Children.Add(new RuleTester(model, model.Status?.Knows(RuleMaking.Feature) ?? true, () => [.. (one ?? sites).Text().Split('\n'), .. one is not null || InHiss ? [] : model.Config.MitmListLines(lists)], () => Json.Read<List<ContentRule>>(Json.Write(content.Rules)), typed).View);
        View.Children.Add(about);
        View.Children.Add(With(true, Ui.Note(Tr.T("The rules in @place mitm { } say which sites Snake opens and what happens there. They can stand anywhere in the text above, as often as you like. All other rules say which connections the policy takes."))));
        View.Children.Add(Ui.Note(Tr.T("One site per line. A name covers its subdomains too, and !name leaves a site alone whatever else is listed. List only the sites you want to look into: Snake can read everything sent to them, passwords too.")));
        var knowsStars = model.Status?.Knows(RuleMaking.Stars) ?? true;
        View.Children.Add(Ui.Note(knowsStars ? Tr.T("(a.com|b.com) stands for both names. * alone on a line is every site that the other rules of this policy name, and ** is every site there is.") : Tr.T("* alone on a line is every site.")));
        var commands = Ui.Stack(6);
        commands.Children.Add(Ui.Note(Tr.T("A command in front says what to do with a site\u2019s traffic: drop:example.com/ads blocks what is below a path, drop:example.com;text:secret what contains a text, record: marks it in the live traffic, replace:example.com;text:old;to:new changes what the site sends, remove: takes a text out, and fake: has Snake answer instead of the site. * behind a command is every site that other lines open.")));
        if (known && knowsStars) commands.Children.Add(Ui.Note(Tr.T("In a path, * is any text up to the next / and ** is any text: drop:example.com/a/*/b. ** behind a command is every site there is.")));
        if (known && (model.Status?.Knows("mitm_edit") ?? true)) commands.Children.Add(Ui.Note(Tr.T("Such lines can also change more: append:example.com;body:text adds to the end of what the site sends, header:example.com;set:\"User-Agent: Test\" changes a header of what you send (add: and delete: work too), and slow[delay=2s;speed=50KB]:example.com slows a site down. In JSON, replace:example.com;field:user.name;to:Bob changes one field. method=POST or status=404 in the brackets limits a line to such requests or answers.")));
        if (known && (model.Status?.Knows("mitm_where") ?? true)) commands.Children.Add(Ui.Note(Tr.T("The brackets also limit a line to some requests: param=\"id=1\" to those with this in the address, reqheader=\"X-Test: 1\" to those with this header, and respheader=\"Content-Type: text/html*\" to answers with this header. * is any text.")));
        if (known && (model.Status?.Knows("mitm_rewrite") ?? true)) commands.Children.Add(Ui.Note(Tr.T("rewrite:example.com/v1;to:/v2 asks the same site for another path: /v1/a becomes /v2/a, and the app keeps the old address.")));
        if (known && (model.Status?.Knows("mitm_rewrite_site") ?? true)) commands.Children.Add(Ui.Note(Tr.T("rewrite:example.com/v1;to:example.net/v2 asks another site instead, by the same tunnel. Cookies and sign-in headers of the first site are left out. Lead only to sites you trust: to the app, the answer comes from the first site.")));
        commands.Children.Add(Ui.Note(Tr.T("A value with a space, a colon, a semicolon or a quotation mark in it goes in quotation marks, as in replace:example.com;text:old;to:\"new text\". A backslash takes away the meaning of the character behind it: write \\\" for a quotation mark and \\\\ for a backslash.")));
        View.Children.Add(new Expander
        {
            Header = Tr.T("How to write commands"), HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
            Content = Ui.Stack(0, For(false, commands), For(true, HissCommands())),
        });
        ShowVersion();
    }

    private static StackPanel HissCommands() => Ui.Stack(6,
        Ui.Note(Tr.T("What stands behind -> says what to do with a site\u2019s traffic: example.com/ads -> drop blocks what is below a path, example.com and anywhere contains 'secret' -> drop what contains a text, example.com -> record marks it in the live traffic, example.com -> replace('old', 'new') changes what the site sends, remove('old') takes a text out, and example.com/api -> fake('not here', status: 404) has Snake answer instead of the site.")),
        Ui.Note(Tr.T("Rules can also change more: append('<p>hi</p>') adds to the end of what the site sends, set_header('User-Agent', 'Test') changes a header of what you send, slow(delay: 2s, speed: 50KB) slows a site down, and set_field('user.name', 'Bob') changes one field in JSON.")),
        Ui.Note(Tr.T("A condition limits a rule to some requests or answers: example.com and method == POST -> drop. In its place there can be status == 404, param('id') == '1', request_header('X-Test') == '1' or response_header('Content-Type') matches 'text/html*'.")),
        Ui.Note(Tr.T("example.com/v1 -> rewrite('/v2') asks the same site for another path: /v1/a becomes /v2/a, and the app keeps the old address.")),
        Ui.Note(Tr.T("example.com/v1 -> rewrite('example.net/v2') asks another site instead, by the same tunnel. Cookies and sign-in headers of the first site are left out. Lead only to sites you trust: to the app, the answer comes from the first site.")),
        VersionChoice.Guide());

    /// The helper keeps the choice of lists.
    private bool listsKnown;

    /// The MITM rule lists to choose from; one that is gone still shows, to be switched off.
    private StackPanel AddLists(AppModel model, bool here)
    {
        var all = Ui.Stack(12);
        var known = listsKnown = model.Status?.Knows("mitm_lists") ?? true;
        all.Children.Add(Ui.Heading(Tr.T("MITM rule lists")));
        List<string> names = [.. model.Config.MitmLists.Select(l => l.Name).Union(lists)];
        foreach (var name in names)
        {
            var list = model.Config.FindMitmList(name);
            var box = new CheckBox { IsChecked = lists.Contains(name), IsEnabled = known && here, Content = Ui.Label(MitmLists.Shown(name),
                list is null ? Tr.T("No longer saved") : list.Waiting is not null ? Tr.T("A new version waits for your yes on the Rule Lists page.") : list.Count == 1 ? Tr.T("1 rule") : Tr.F($"{list.Count} rules")) };
            AutomationProperties.SetName(box, MitmLists.Shown(name));
            listBoxes.Add((name, box));
            box.Checked += (_, _) => { if (!lists.Contains(name)) lists.Add(name); Ask(); };
            box.Unchecked += (_, _) => { lists.Remove(name); ShowVersion(); Ask(); };
            all.Children.Add(box);
        }
        all.Children.Add(For(true, Ui.Note(Tr.T("MITM rule lists do not work in version 2 yet."))));
        all.Children.Add(!known ? Editors.Older(false)
            : names.Count > 0 ? For(false, Ui.Note(Tr.T("Their rules count here like the ones above. Edit them on the Rule Lists page.")))
            : Ui.Note(Tr.T("Rules that several policies share, or that follow a web address. Make one on the Rule Lists page.")));
        return all;
    }

    /// For screenshots: the form of the first content rule.
    public void OpenRule() => content.OpenFirst();

    /// The tab is on the screen now.
    public void Shown()
    {
        seen = true;
        ShowVersion();
        Ask();
        about.Visibility = Ui.Shown(one is null || takesNothing());
        about.Text = one is not null ? Tr.T("This policy names no traffic, so its MITM rules count for the connections that no other policy takes.") : takesNothing()
            ? Tr.T("This policy names no traffic, so these rules count for the connections that no other policy takes.")
            : Tr.T("These rules count only for connections that this policy takes. Of the sites in its other rules, only those above can be opened by themselves.");
    }

    /// Shows the sites that need interception, as the policy would be saved now.
    private async void Ask()
    {
        var p = Now();
        // Without rules, and with only the switch, there is nothing to say yes to.
        if (Question is not null) Question.Visibility = Ui.Shown(Waits(p));
        if (!knowsAuto) return;
        var mine = ++asked;
        List<NeededSite> all;
        try
        {
            all = NeededSite.Shown(await model.Helper.NeededSitesAsync(p));
        }
        catch (Exception)
        {
            // While a line is not finished the last answer stays.
            if (needed.Children.Count == 0) leads.Visibility = Visibility.Visible;
            return;
        }
        if (mine != asked) return;
        if (!held) leads.Visibility = Visibility.Collapsed;
        needed.Children.Clear();
        foreach (var s in all.Take(20)) needed.Children.Add(Ui.Label(s.Title, s.Intercepted ? s.Detail : null, more: s.Intercepted ? null : s.Detail, bad: true));
        if (all.Count > 20) needed.Children.Add(Ui.Note(Tr.F($"and {all.Count - 20} more")));
        if (all.Count == 0) needed.Children.Add(Ui.Note(Tr.T("No site of this policy needs it now.")));
    }

    public async Task<string?> Problem() =>
        Writing is { } fake ? fake
        : content.Open ? Tr.T("Finish or cancel the content rule first (MITM).")
        : one is null && sites is not null && (seen || sites.Text() != Hiss.Boxed(start)) ? await sites.Problem() : null;

    /// There is something to say yes to.
    private bool Waits(Policy p) => held && (p.Mitm.Count > 0 || model.Config.CanWait(p) || model.Config.Redirects(p).Count > 0);

    /// Its rules wait for a yes, as they were before it was opened.
    public bool Waiting => Waits(Now());

    /// The policy as it would be saved now.
    private Policy Now()
    {
        var p = typed();
        Apply(p);
        return p;
    }

    /// There are rules here, or one is being written.
    public bool HasRules
    {
        get
        {
            var p = opened.Copy();
            Apply(p);
            return content.Open || fakes?.Open == true || p.Mitm.Count + p.Content.Count + p.MitmLists.Count > 0;
        }
    }

    /// Puts what the tab says into the policy.
    public void Apply(Policy p)
    {
        (p.Mitm, p.Content, p.MitmLists, p.MitmAuto, p.MitmHeld) = ([.. opened.Mitm], Json.Read<List<ContentRule>>(Json.Write(content.Rules)), [.. lists], auto, held ? true : null);
        // Never shown and not changed, the lines stay just as they were.
        if (sites is not null && (seen || sites.Text() != Hiss.Boxed(start))) p.SetSites(sites.Text());
        // Also for rules in a rule list.
        p.MitmHeld = held ? true : null;
        if (!p.HasMitm() && !model.Config.HasPlacedMitm(p)) p.MitmHeld = null;
        p.SettleVersion();
    }

    public bool Edited
    {
        get
        {
            var p = opened.Copy();
            Apply(p);
            return content.Open || fakes?.Open == true || !p.SameSites(opened);
        }
    }
}
