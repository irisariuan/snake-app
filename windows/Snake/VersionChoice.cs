using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Which version of the rule language a box of rules is in, and the way from
/// one to the other. The text itself says its version (Hiss.Is), so this only
/// shows it and changes the text. Rules of version 1 are converted by the
/// helper, and the person sees the result before it takes their place. It all
/// stands in the editor: only one dialog can be open.
internal sealed class VersionChoice
{
    private readonly AppModel model;
    private readonly RuleEditor sites;
    private readonly RuleEditor? apps;
    private readonly RadioButtons versions = new() { Header = Tr.T("Rule language"), MaxColumns = 2 };
    private readonly TextBlock two = new();
    private readonly TextBlock said = Ui.Note("");
    private readonly StackPanel preview = Ui.Stack(8);
    /// From version 2 to version 2.1, for who wants it.
    private readonly StackPanel newer;
    private readonly bool known, offers;
    /// The texts that the other version had, while they can still come back.
    private (bool Hiss, string? Apps, string Sites, string Tab)? other;
    /// What was converted: while it is unchanged, what was made of it comes back too.
    private (string Apps, string Sites, string Tab, (bool All, bool Lists) Uses)? kept;
    /// The lines that the conversion left in the Apps box, where it changed them.
    private string appsMade = "";
    /// The boxes get their texts just now.
    private bool putting;
    /// Counts the conversions: an answer to an earlier one is not shown.
    private int turn;

    /// What the text was in when it was last looked at.
    public bool InHiss { get; private set; }

    /// A conversion waits for its answer or for the person's.
    public bool Asking { get; private set; }

    public StackPanel View { get; }

    /// The rules and the MITM rules are one text, in version 2.1, and the MITM tab has none.
    public bool One { get; private set; }

    private bool OneIn(string text) => Hiss.IsNewer(text) && Tab?.IsEmpty != false;

    /// The version changed.
    public event Action? Changed;

    /// Whether the policy takes all traffic and whether it uses rule lists.
    public Func<(bool All, bool Lists)> Uses { get; init; } = () => (false, false);

    /// Why the rules have to stay in version 1.
    public Func<string?> Refuses { get; init; } = () => null;

    /// The policy's MITM tab: it has the same version, and changes with the rules.
    public SitesTab? Tab
    {
        get;
        set
        {
            field = value;
            if (value is null) return;
            One = OneIn(sites.Text());
            value.Checked += Follow;
            value.Left += Refill;
        }
    }

    /// Puts the box in order. The form has it next to the box.
    public Button Tidy { get; }

    /// text: what the box starts with. It is not read back before it is on the screen.
    public VersionChoice(AppModel model, RuleEditor sites, RuleEditor? apps, string text)
    {
        (this.model, this.sites, this.apps) = (model, sites, apps);
        InHiss = Hiss.Is(text);
        One = OneIn(text);
        known = model.Status?.Knows(Hiss.Feature) ?? true;
        offers = model.Status?.Knows(Hiss.OneText) == true;
        versions.Items.Add(Tr.T("Version 1"));
        versions.Items.Add(two);
        versions.SelectedIndex = InHiss ? 1 : 0;
        versions.IsEnabled = known || InHiss;
        // The text says it all: the choice by itself is no change.
        versions.Tag = preview.Tag = Editors.Holds.Nothing;
        // Not at once: within its event the buttons do not take another choice.
        versions.SelectionChanged += (_, _) => versions.DispatcherQueue.TryEnqueue(Choose);
        Tidy = FormatButton(sites);
        newer = Ui.Stack(8, Ui.Button(Tr.T("Use version 2.1…"), null, Upgrade),
            Ui.Note(Tr.T("In version 2.1 all rules are one text, and the order of the lines counts only where you write it. You see the result first.")));
        View = Ui.Stack(8, versions, Editors.Older(known || InHiss), Guide(), said, newer, preview);
        sites.Checked += Follow;
        sites.Left += Refill;
        Draw();
    }

    internal static Button FormatButton(RuleEditor box)
    {
        var format = Ui.Button(Tr.T("Format"), null, () => _ = box.Tidy());
        ToolTipService.SetToolTip(format, Tr.T("Puts spaces and indents in order (Ctrl+Shift+I)"));
        return format;
    }

    internal static HyperlinkButton Guide() => new() { Content = Tr.T("How to write version 2"), NavigateUri = new Uri(Hiss.Guide) };

    /// "@rules 2" was typed or taken out: the first line decides, of the MITM tab too.
    /// While only one of them is in version 2, the choice is on version 1, so that the
    /// other one can be converted.
    private void Follow()
    {
        if (Asking || putting) return;
        var text = sites.Text();
        // Emptied: see Refill.
        if (One && Tab is not null && string.IsNullOrWhiteSpace(text)) return;
        var hiss = (Hiss.Is(text) || Tab?.InHiss == true) && !Mixed(text, Tab);
        if (hiss != InHiss || OneIn(text) != One) Now(hiss);
        else Draw();
    }

    /// A box of a policy in version 2 that was emptied gets its first line again, but not
    /// before the person leaves it: they may be about to paste or to undo.
    private void Refill()
    {
        if (InHiss && !Asking && !putting && Tab is not null) Begin();
    }

    /// What is typed next in an empty box is in version 2 too.
    private void Begin()
    {
        // With rules in the MITM tab it is their version.
        if (string.IsNullOrWhiteSpace(sites.Text())) sites.BeginHiss(One || offers && Tab?.IsEmpty != false ? Hiss.Newest : Hiss.Header);
        if (!Hiss.IsNewer(sites.Text())) Tab?.Begin(true);
    }

    private void Draw()
    {
        Tidy.Visibility = Ui.Shown(InHiss && !Asking);
        two.Text = Hiss.IsNewer(sites.Text()) || !InHiss && offers ? Tr.T("Version 2.1 (Hiss)") : Tr.T("Version 2 (Hiss)");
        newer.Visibility = Ui.Shown(offers && InHiss && !Asking && !Hiss.IsNewer(sites.Text()));
        said.Visibility = Ui.Shown(said.Text.Length > 0);
        preview.Visibility = Ui.Shown(preview.Children.Count > 0);
    }

    private void Say(string? why)
    {
        said.Text = why ?? "";
        Draw();
    }

    private void Now(bool hiss)
    {
        InHiss = hiss;
        versions.SelectedIndex = hiss ? 1 : 0;
        if (hiss) Begin();
        else Tab?.Begin(false);
        One = OneIn(sites.Text());
        Draw();
        Changed?.Invoke();
    }

    /// The choice goes back to what the text is in.
    private void Stay(string? why)
    {
        turn++;
        Asking = false;
        sites.Locked = false;
        if (apps is not null) apps.Locked = false;
        if (Tab is not null) Tab.Locked = false;
        preview.Children.Clear();
        versions.SelectedIndex = InHiss ? 1 : 0;
        Say(why);
    }

    private void Put(bool hiss, string? appsText, string sitesText, string tabText)
    {
        // One after the other: in between they do not fit together.
        putting = true;
        if (appsText is not null) apps?.SetText(appsText);
        sites.SetText(sitesText);
        Tab?.SetText(tabText);
        putting = false;
        // Undone in one box only, the rules could take other apps than before.
        if (appsText is not null) apps?.Forget();
        sites.Forget();
        Tab?.Forget();
        Stay(null);
        Now(hiss);
    }

    private void Choose()
    {
        if (versions.SelectedIndex < 0) return;
        if ((versions.SelectedIndex == 1) == InHiss)
        {
            if (Asking) Stay(null);
            return;
        }
        if (Asking) return;
        var text = sites.Text();
        var tab = Tab?.Text ?? "";
        if (Tab?.Holds is { } first)
        {
            Stay(first);
            return;
        }
        if (InHiss)
        {
            if (other is { Hiss: false } was)
            {
                var now = apps?.Text() ?? "";
                other = (true, was.Apps is null ? null : now, text, tab);
                // An app that was added since stays.
                var added = now.Split('\n').Except(appsMade.Split('\n')).Where(l => l.Trim().Length > 0);
                Put(false, was.Apps is null ? null : string.Join("\n", added.Prepend(was.Apps).Where(l => l.Length > 0)), was.Sites, was.Tab);
                // What was written in version 2 belongs to version 1 as it is now.
                kept = Typed();
            }
            else if (Hiss.Count(text.Split('\n')) + (Hiss.Is(tab) ? Hiss.Count(tab.Split('\n')) : 0) == 0) Put(false, null, Hiss.WithoutHeader(text), Hiss.WithoutHeader(tab));
            else Stay(Hiss.Is(tab) && Hiss.Count(tab.Split('\n')) > 0 ? Tr.T("Rules in version 2 cannot be turned into version 1. To use version 1, take the rules out first, here and in the MITM tab.")
                : Tr.T("Rules in version 2 cannot be turned into version 1. To use version 1, take these rules out first."));
            return;
        }
        if (Refuses() is { } no) Stay(no);
        else if (other is { Hiss: true } wrote && kept == Typed())
        {
            other = (false, wrote.Apps is null ? null : apps?.Text(), text, tab);
            appsMade = wrote.Apps ?? "";
            Put(true, wrote.Apps, wrote.Sites, wrote.Tab);
        }
        else if (string.IsNullOrWhiteSpace(text + tab))
        {
            other = null;
            Put(true, null, "", "");
        }
        else _ = Convert();
    }

    private (string Apps, string Sites, string Tab, (bool All, bool Lists) Uses) Typed() => (apps?.Text() ?? "", sites.Text(), Tab?.Text ?? "", Uses());

    private void Upgrade()
    {
        if (Asking || !InHiss || Hiss.IsNewer(sites.Text())) return;
        if (((Tab is { CanChange: false, IsEmpty: false } ? Tr.T("The rules in the MITM tab of this policy cannot be changed here, and they need the same version.") : null)
            ?? Tab?.Holds ?? Problem) is { } no) Say(no);
        else _ = Convert();
    }

    /// From version 1 to version 2, and to version 2.1 where the helper has it. Rules that
    /// are in version 2 go to version 2.1.
    private async Task Convert(string? note = null)
    {
        var from2 = InHiss;
        preview.Children.Clear();
        var mine = ++turn;
        Asking = true;
        sites.Locked = true;
        if (apps is not null) apps.Locked = true;
        if (Tab is not null) Tab.Locked = true;
        Say(Tr.T("Converting the rules…"));
        // A line that is no app would be left out silently.
        var wrong = (apps is null ? null : await apps.Problem()) ?? (from2 ? await sites.Problem() ?? (Tab is null ? null : await Tab.Problem()) : null);
        if (mine != turn) return;
        if (wrong is not null)
        {
            Stay(wrong);
            return;
        }
        var sent = Typed();
        var typed = new Policy();
        typed.SetRules(sent.Apps, "", []);
        // What is empty stays so.
        ConvertedRules got = new() { Apps = typed.Apps }, tab = new();
        UpgradedRules? one = null;
        try
        {
            if (from2) (got.Text, tab.Text) = (sent.Sites, Tab?.IsEmpty == false ? sent.Tab : "");
            else if (!string.IsNullOrWhiteSpace(sent.Sites)) got = await model.Helper.ConvertRulesAsync(new(typed.Apps, sent.Sites, sent.Uses.All, sent.Uses.Lists));
            if (!from2 && !string.IsNullOrWhiteSpace(sent.Tab)) tab = await model.Helper.ConvertRulesAsync(new([], sent.Tab, Mode: RulesText.ModeIntercept));
            if (mine != turn) return;
            if (from2 || offers) one = await model.Helper.UpgradeRulesAsync(got.Text, tab.Text);
        }
        catch (Exception e)
        {
            if (mine == turn) Stay(model.Said(e));
            return;
        }
        if (mine != turn) return;
        Say(note);
        Show(got, tab, one, sent, got.Apps.SequenceEqual(typed.Apps) ? null : RulesText.Apps(new Policy { Apps = got.Apps, ExcludeApps = typed.ExcludeApps }));
    }

    private const int NotesShown = 40;

    private void Show(ConvertedRules got, ConvertedRules tab, UpgradedRules? one, (string Apps, string Sites, string Tab, (bool All, bool Lists) Uses) sent, string? newApps)
    {
        var from2 = InHiss;
        preview.Children.Clear();
        void Read(string title, string text)
        {
            if (text.Length == 0) return;
            preview.Children.Add(Ui.Heading(title));
            if (preview.Children.Count == 1) preview.Children.Add(Ui.Note(Tr.T("Nothing is changed yet. Read the rules, then choose below.")));
            var rules = Editors.RulesToRead(Hiss.Boxed(text));
            AutomationProperties.SetName(rules, title);
            preview.Children.Add(rules);
        }
        if (one is not null) Read(Tr.T("Your rules in version 2.1"), one.Text);
        else
        {
            Read(Tr.T("Your rules in version 2"), got.Text);
            Read(Tr.T("Your MITM tab in version 2"), tab.Text);
        }
        if (one is not null && Tab is not null) preview.Children.Add(Ui.Note(Tr.T("The policy then has no MITM tab. Its MITM rules stand here, in @place mitm { }.")));
        var use = Ui.Button(one is null ? Tr.T("Use version 2") : Tr.T("Use version 2.1"), null, () =>
        {
            if ((Refuses() ?? Tab?.Holds) is { } no)
            {
                Stay(no);
                return;
            }
            // The buttons for apps, the lists and "Route all traffic" still work meanwhile.
            if (Typed() != sent)
            {
                _ = Convert(Tr.T("Something else in this policy was changed, so the rules were converted again. Read them once more."));
                return;
            }
            // From version 2, the way back to version 1 stays as it is.
            if (!from2) (other, kept, appsMade) = ((false, newApps is null ? null : sent.Apps, sent.Sites, sent.Tab), sent, newApps ?? "");
            Put(true, newApps, Hiss.Boxed(one?.Text ?? got.Text), one is null ? Hiss.Boxed(tab.Text) : "");
        }, accent: true);
        if (got.Lost > 0) preview.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", got.Lost == 1
                ? Tr.T("1 rule has no form in version 2. It would only be a comment and do nothing: a site that it blocks opens again, and one that it leads through a tunnel no longer goes there.")
                : Tr.F($"{got.Lost} rules have no form in version 2. They would only be comments and do nothing: sites that they block open again, and those that they lead through a tunnel no longer go there.")));
        if (tab.Lost > 0) preview.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", tab.Lost == 1
            ? Tr.T("1 rule of the MITM tab has no form in version 2. It would only be a comment and do nothing: what it blocks or changes now would pass as it is.")
            : Tr.F($"{tab.Lost} rules of the MITM tab have no form in version 2. They would only be comments and do nothing: what they block or change now would pass as it is.")));
        if (one?.Lost > 0) preview.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", one.Lost == 1
            ? Tr.T("1 rule does not mean the same in version 2.1, or is a mistake there. Read below what is different, and correct it after the change.")
            : Tr.F($"{one.Lost} rules do not mean the same in version 2.1, or are mistakes there. Read below what is different, and correct them after the change.")));
        if (got.Lost + tab.Lost + (one?.Lost ?? 0) > 0)
        {
            var sure = new CheckBox { Content = got.Lost + tab.Lost > 0 ? Tr.T("Go on without these rules") : Tr.T("Go on and correct them") };
            sure.Checked += (_, _) => use.IsEnabled = true;
            sure.Unchecked += (_, _) => use.IsEnabled = false;
            use.IsEnabled = false;
            preview.Children.Add(sure);
        }
        // What is lost comes first.
        var notes = got.Notes.Concat(tab.Notes).Select(n => (Note: n, Part: n.Lost ? 0 : 2)).Concat((one?.Notes ?? []).Select(n => (Note: n, Part: n.Lost ? 1 : 2))).OrderBy(n => n.Part).ToList();
        var part = -1;
        foreach (var (n, now) in notes.Take(NotesShown))
        {
            if (now != part) preview.Children.Add(Ui.Heading((part = now) switch { 0 => Tr.T("These rules would do nothing"), 1 => Tr.T("These rules need a correction"), _ => Tr.T("What is different") }));
            var why = Format.Sentence(n.Text);
            preview.Children.Add(n.Rule.Length == 0 ? Ui.Note(why) : Ui.Label((n.Rule.Length > 200 ? n.Rule[..200] + "…" : n.Rule).ControlsShown(), more: why, bad: n.Lost));
        }
        if (notes.Count > NotesShown) preview.Children.Add(Ui.Note(Tr.F($"and {notes.Count - NotesShown} more")));
        preview.Children.Add(Ui.Across(8, use, Ui.Button(from2 ? Tr.T("Keep version 2") : Tr.T("Keep version 1"), null, () => Stay(null))));
        Draw();
        BringIntoView();
    }

    /// Scrolls to the choice, with what is to be read below it.
    public void BringIntoView()
    {
        // The new rows have no place before this.
        View.UpdateLayout();
        View.StartBringIntoView(new BringIntoViewOptions { VerticalAlignmentRatio = 0 });
    }

    /// Why an editor cannot save now. "@rules 2" can also be typed where it cannot be.
    public string? Problem => Asking ? Tr.T("Choose first whether to use version 2 of the rules.") : (InHiss || Hiss.Is(sites.Text()) || Tab?.InHiss == true ? Refuses() : null) ?? (Tab?.IsEmpty == false && (Hiss.IsNewer(sites.Text()) || Hiss.IsNewer(Tab.Text)) ? Tr.T("In version 2.1 a policy has no MITM tab. Take the rules out of that tab and write them under Rules, in @place mitm { }.") : Mixed(sites.Text(), Tab) ? Tr.T("The rules and the MITM tab have to be in the same version, and only one of them begins with \u201c@rules 2\u201d. To convert the other one, choose version 2 here. If it already is in version 2, write that line at its start.") : null);

    /// The rules and the MITM tab both say something, in two versions.
    internal static bool Mixed(string rules, SitesTab? tab) =>
        tab is not null && !string.IsNullOrWhiteSpace(tab.Text) && Hiss.Is(tab.Text) != Hiss.Is(rules) && (Hiss.Is(rules) || RulesText.Read("", rules).Count > 0);

    /// For screenshots: asks for version 2.
    public void ChooseForPicture() => versions.SelectedIndex = 1;
}
