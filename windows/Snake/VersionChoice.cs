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
    private readonly Button format;
    private readonly TextBlock said = Ui.Note("");
    private readonly StackPanel preview = Ui.Stack(8);
    private readonly bool known;
    /// The texts that the other version had, while they can still come back.
    private (bool Hiss, string? Apps, string Sites)? other;
    /// What was converted: while it is unchanged, what was made of it comes back too.
    private (string Apps, string Sites, (bool All, bool Lists) Uses)? kept;
    /// The lines that the conversion left in the Apps box, where it changed them.
    private string appsMade = "";
    /// Counts the conversions: an answer to an earlier one is not shown.
    private int turn;

    /// What the text was in when it was last looked at.
    public bool InHiss { get; private set; }

    /// A conversion waits for its answer or for the person's.
    public bool Asking { get; private set; }

    public StackPanel View { get; }

    /// The version changed.
    public event Action? Changed;

    /// Whether the policy takes all traffic and whether it uses rule lists.
    public Func<(bool All, bool Lists)> Uses { get; init; } = () => (false, false);

    /// Why the rules have to stay in version 1.
    public Func<string?> Refuses { get; init; } = () => null;

    /// text: what the box starts with. It is not read back before it is on the screen.
    public VersionChoice(AppModel model, RuleEditor sites, RuleEditor? apps, string text)
    {
        (this.model, this.sites, this.apps) = (model, sites, apps);
        InHiss = Hiss.Is(text);
        known = model.Status?.Knows(Hiss.Feature) ?? true;
        versions.Items.Add(Tr.T("Version 1"));
        versions.Items.Add(Tr.T("Version 2 (Hiss)"));
        versions.SelectedIndex = InHiss ? 1 : 0;
        versions.IsEnabled = known || InHiss;
        // The text says it all: the choice by itself is no change.
        versions.Tag = preview.Tag = Editors.Holds.Nothing;
        // Not at once: within its event the buttons do not take another choice.
        versions.SelectionChanged += (_, _) => versions.DispatcherQueue.TryEnqueue(Choose);
        format = Ui.Button(Tr.T("Format"), null, () => _ = sites.Tidy());
        ToolTipService.SetToolTip(format, Tr.T("Puts spaces and indents in order (Ctrl+Shift+I)"));
        View = Ui.Stack(8, versions, Editors.Older(known || InHiss),
            Ui.Across(8, new HyperlinkButton { Content = Tr.T("How to write version 2"), NavigateUri = new Uri(Hiss.Guide) }, format), said, preview);
        sites.Checked += () =>
        {
            // Typed or taken out: the first line decides.
            if (!Asking && Hiss.Is(sites.Text()) != InHiss) Now(!InHiss);
        };
        Draw();
    }

    private void Draw()
    {
        format.Visibility = Ui.Shown(InHiss && !Asking);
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
        preview.Children.Clear();
        versions.SelectedIndex = InHiss ? 1 : 0;
        Say(why);
    }

    private void Put(bool hiss, string? appsText, string sitesText)
    {
        if (appsText is not null) apps?.SetText(appsText);
        sites.SetText(sitesText);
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
        if (InHiss)
        {
            if (other is { Hiss: false } was)
            {
                var now = apps?.Text() ?? "";
                other = (true, was.Apps is null ? null : now, text);
                // An app that was added since stays.
                var added = now.Split('\n').Except(appsMade.Split('\n')).Where(l => l.Trim().Length > 0);
                Put(false, was.Apps is null ? null : string.Join("\n", added.Prepend(was.Apps).Where(l => l.Length > 0)), was.Sites);
                // What was written in version 2 belongs to version 1 as it is now.
                kept = Typed();
            }
            else if (Hiss.Count(text.Split('\n')) == 0) Put(false, null, Hiss.WithoutHeader(text));
            else Stay(Tr.T("Rules in version 2 cannot be turned into version 1. To use version 1, take these rules out first."));
            return;
        }
        if (Refuses() is { } no) Stay(no);
        else if (other is { Hiss: true } wrote && kept == Typed())
        {
            other = (false, wrote.Apps is null ? null : apps?.Text(), text);
            appsMade = wrote.Apps ?? "";
            Put(true, wrote.Apps, wrote.Sites);
        }
        else if (string.IsNullOrWhiteSpace(text))
        {
            other = null;
            Put(true, null, Hiss.Header + "\n");
        }
        else _ = Convert();
    }

    private (string Apps, string Sites, (bool All, bool Lists) Uses) Typed() => (apps?.Text() ?? "", sites.Text(), Uses());

    private async Task Convert(string? note = null)
    {
        preview.Children.Clear();
        var mine = ++turn;
        Asking = true;
        sites.Locked = true;
        if (apps is not null) apps.Locked = true;
        Say(Tr.T("Converting the rules…"));
        // A line that is no app would be left out silently.
        var wrong = apps is null ? null : await apps.Problem();
        if (mine != turn) return;
        if (wrong is not null)
        {
            Stay(wrong);
            return;
        }
        var sent = Typed();
        var typed = new Policy();
        typed.SetRules(sent.Apps, "", []);
        ConvertedRules got;
        try
        {
            got = await model.Helper.ConvertRulesAsync(new(typed.Apps, sent.Sites, sent.Uses.All, sent.Uses.Lists));
        }
        catch (Exception e)
        {
            if (mine == turn) Stay(model.Said(e));
            return;
        }
        if (mine != turn) return;
        Say(note);
        Show(got, sent, got.Apps.SequenceEqual(typed.Apps) ? null : RulesText.Apps(new Policy { Apps = got.Apps, ExcludeApps = typed.ExcludeApps }));
    }

    private const int NotesShown = 40;

    private void Show(ConvertedRules got, (string Apps, string Sites, (bool All, bool Lists) Uses) sent, string? newApps)
    {
        preview.Children.Clear();
        preview.Children.Add(Ui.Heading(Tr.T("Your rules in version 2")));
        preview.Children.Add(Ui.Note(Tr.T("Nothing is changed yet. Read the rules, then choose below.")));
        var rules = Editors.RulesToRead(Hiss.Boxed(got.Text));
        AutomationProperties.SetName(rules, Tr.T("Your rules in version 2"));
        preview.Children.Add(rules);
        var use = Ui.Button(Tr.T("Use version 2"), null, () =>
        {
            if (Refuses() is { } no)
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
            (other, kept, appsMade) = ((false, newApps is null ? null : sent.Apps, sent.Sites), sent, newApps ?? "");
            Put(true, newApps, Hiss.Boxed(got.Text));
        }, accent: true);
        LabUse = () => new Microsoft.UI.Xaml.Automation.Peers.ButtonAutomationPeer(use).Invoke();
        if (got.Lost > 0)
        {
            preview.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", got.Lost == 1
                ? Tr.T("1 rule has no form in version 2. It would only be a comment and do nothing: a site that it blocks opens again, and one that it leads through a tunnel no longer goes there.")
                : Tr.F($"{got.Lost} rules have no form in version 2. They would only be comments and do nothing: sites that they block open again, and those that they lead through a tunnel no longer go there.")));
            var sure = new CheckBox { Content = Tr.T("Go on without these rules") };
            sure.Checked += (_, _) => use.IsEnabled = true;
            sure.Unchecked += (_, _) => use.IsEnabled = false;
            use.IsEnabled = false;
            preview.Children.Add(sure);
        }
        // What is lost comes first.
        var notes = got.Notes.OrderBy(n => !n.Lost).ToList();
        bool? lost = null;
        foreach (var n in notes.Take(NotesShown))
        {
            if (n.Lost != lost) preview.Children.Add(Ui.Heading((lost = n.Lost) == true ? Tr.T("These rules would do nothing") : Tr.T("What is different")));
            var why = Format.Sentence(n.Text);
            preview.Children.Add(n.Rule.Length == 0 ? Ui.Note(why) : Ui.Label((n.Rule.Length > 200 ? n.Rule[..200] + "…" : n.Rule).ControlsShown(), more: why, bad: n.Lost));
        }
        if (notes.Count > NotesShown) preview.Children.Add(Ui.Note(Tr.F($"and {notes.Count - NotesShown} more")));
        preview.Children.Add(Ui.Across(8, use, Ui.Button(Tr.T("Keep version 1"), null, () => Stay(null))));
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
    public string? Problem => Asking ? Tr.T("Choose first whether to use version 2 of the rules.") : InHiss ? Refuses() : null;

    /// For screenshots: asks for version 2.
    public void ChooseForPicture() => _ = Lab();
    private async Task Lab()
    {
        var what = Environment.GetEnvironmentVariable("SNAKE_LAB");
        var log = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "snake-lab.txt");
        void Log(string s) => System.IO.File.AppendAllText(log, what + ": " + s + "\n");
        try
        {
            versions.SelectedIndex = 1;
            await Task.Delay(1000);
            Log($"asking={Asking} hiss={InHiss} index={versions.SelectedIndex} said={said.Text}");
            if (what is null or "lost" or "") return;
            if (what == "meanwhile")
            {
                apps!.AddLine("app:name:curl");
                LabUse!();
                await Task.Delay(1000);
                Log($"changed meanwhile: asking={Asking} hiss={InHiss} said={said.Text}");
                return;
            }
            LabUse!();
            await Task.Delay(1000);
            Log($"used: hiss={InHiss} index={versions.SelectedIndex} text={Json.Write(sites.Text())}");
            if (what == "back")
            {
                versions.SelectedIndex = 0;
                await Task.Delay(700);
                Log($"back: hiss={InHiss} index={versions.SelectedIndex} text={Json.Write(sites.Text())}");
                versions.SelectedIndex = 1;
                await Task.Delay(700);
                Log($"again: asking={Asking} hiss={InHiss} index={versions.SelectedIndex} text={Json.Write(sites.Text())}");
                sites.SetText("example.org");
                await Task.Delay(1500);
                Log($"header gone: hiss={InHiss} index={versions.SelectedIndex}");
                sites.SetText("@rules 2\na.example");
                await Task.Delay(1500);
                other = null;
                versions.SelectedIndex = 0;
                await Task.Delay(700);
                Log($"no way back: hiss={InHiss} index={versions.SelectedIndex} said={said.Text}");
                BringIntoView();
            }
            if (what == "use") BringIntoView();
            if (what == "apps")
            {
                sites.SetText(sites.Text() + "\nads.example -> drop");
                apps!.AddLine("app:name:added");
                versions.SelectedIndex = 0; await Task.Delay(600);
                Log($"v1: hiss={InHiss} apps={apps.Text()}");
                versions.SelectedIndex = 1; await Task.Delay(600);
                Log($"v2 again: asking={Asking} hiss={InHiss} apps={apps.Text()} text={Json.Write(sites.Text())}");
                versions.SelectedIndex = 0; await Task.Delay(600);
                BringIntoView();
            }
            if (what == "keys")
            {
                sites.LabFocus();
                await Task.Delay(5000);
                Log($"keys: {Json.Write(sites.Text())}");
            }
        }
        catch (Exception e) { Log(e.ToString()); }
    }
    private Action? LabUse;
}
