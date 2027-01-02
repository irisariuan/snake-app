using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;

namespace Snake;

/// The rule lists: sets of site rules that several policies can use, typed
/// here, read from a file or downloaded from the web.
public sealed partial class RuleListsPage : LivePage
{
    private readonly MainWindow window;
    private RuleListWork Work => Model.Lists;
    private bool onScreen, showing;

    public RuleListsPage(AppModel model, MainWindow window) : base(model)
    {
        this.window = window;
        Loaded += (_, _) =>
        {
            if (!onScreen) Work.Finished += ShowRead;
            onScreen = true;
            ShowRead();
        };
        Unloaded += (_, _) =>
        {
            Work.Finished -= ShowRead;
            onScreen = false;
        };
    }

    /// Opens the lists that were read, one after another.
    private async void ShowRead()
    {
        if (showing) return;
        showing = true;
        try
        {
            while (onScreen && Work.Done.TryDequeue(out var read))
            {
                if (read.Problem is { } p) await Ui.Tell(Root, p.Title, p.Text);
                else await EditNew(read.List);
            }
        }
        finally { showing = false; }
    }

    /// The list of that name as it is now, not as it was when the page was
    /// built: a change elsewhere does not always build it again.
    private void With(string name, Func<RuleList, Task> what)
    {
        if (Model.Config.FindList(name) is { } l) _ = what(l);
    }

    protected override string Key() => Json.Write(new
    {
        mitm = MitmKey(), Model.Problem, Work.Reading, Work.Refreshing, Work.Said,
        l = Model.Config.RuleLists.Select(l => new { l.Name, l.Source, n = l.Count(), mitm = Hiss.MayHaveMitm(l.Domains), from = l.From?.Router }).ToList(), r = Model.Config.Routers.Select(r => r.Shown).ToList(),
        p = Model.Config.Policies.Where(p => p.Lists.Count > 0).Select(p => new { p.Name, p.Lists }).ToList(),
    });

    /// For screenshots (SNAKE_OPEN): list:<name>, web.
    protected override void Open(string[] what)
    {
        if (what[0] == "list" && what.Length > 1 && Model.Config.FindList(what[1]) is { } l) _ = l.From is null ? Edit(l, l.Name) : Show(l);
        if (what[0] == "web") _ = FromWeb();
        if (what[0] == "update" && Model.Config.MitmLists.Find(x => x.Waiting is not null) is { } u) _ = Review(u);
    }

    protected override void Build(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Title(Titled(Tr.T("Rule lists"))), Ui.Across(8,
            Editing(Ui.Button(Tr.T("Add from the web…"), Ui.Glyph.Globe, () => _ = FromWeb())),
            Editing(Ui.Button(Tr.T("Import a file…"), Ui.Glyph.OpenFile, () => _ = FromFile())),
            Editing(Ui.Button(Tr.T("New list"), Ui.Glyph.Add, () => _ = EditNew(new()), accent: true)))));
        if (HelperProblem(page)) return;
        var lists = Model.Config.RuleLists;
        page.Children.Add(Ui.Note(lists.Count == 0 && Model.Config.MitmLists.Count == 0
            ? Tr.T("No rule lists yet. A rule list is a set of rules that several policies can use, such as a block list from the web.")
            : Tr.T("Choose the lists of a policy in its editor. Refreshing downloads a list again from its web address. The download is a connection of this app, so it follows your policies.")));
        foreach (var l in lists)
        {
            var users = Model.Config.PoliciesWithList(l.Name);
            var buttons = Ui.Across(8, l.From is not null ? Ui.Button(Tr.T("Show"), null, () => With(l.Name, Show)) : Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => With(l.Name, now => Edit(now, now.Name))));
            void Add(string glyph, string tip, bool enabled, Action click)
            {
                var b = Editors.Small(glyph, tip, click);
                AutomationProperties.SetName(b, tip);
                b.IsEnabled = enabled;
                buttons.Children.Add(b);
            }
            if (l.Site() is not null && l.From is null) Add(Ui.Glyph.Refresh, Tr.T("Refresh"), !Work.Refreshing.Contains(l.Name), () => With(l.Name, Refresh));
            Add(Ui.Glyph.Save, Tr.T("Export"), true, () => With(l.Name, Export));
            Add(Ui.Glyph.Delete, Tr.T("Delete"), users.Count == 0 && l.From is null, () => _ = Delete(l.Name));
            page.Children.Add(Ui.Card(Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.List, 20), Ui.Label(l.Name, Details(l, users),
                more: Work.Refreshing.Contains(l.Name) ? Tr.T("Refreshing…") : Work.Said.GetValueOrDefault(l.Name))), buttons)));
        }
        BuildMitm(page);
        foreach (var what in Work.Reading)
            page.Children.Add(Ui.Card(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.F($"Reading {what}…")))));
    }

    private string Details(RuleList l, List<Policy> users)
    {
        var n = l.Count();
        var parts = new List<string>
        {
            n == 1 ? Tr.T("1 rule") : Tr.F($"{n} rules"),
            users.Count switch
            {
                0 => Tr.T("no policy uses it"),
                1 => Tr.F($"used by \u201c{users[0].Name}\u201d"),
                _ => Tr.F($"used by {users.Count} policies"),
            },
        };
        if (Hiss.MayHaveMitm(l.Domains)) parts.Add(Tr.T("has MITM rules"));
        if (l.From is { } from) parts.Add(Tr.F($"from the router \u201c{Model.Config.RouterName(from.Router)}\u201d"));
        else if (l.Site() is { } site) parts.Add(Tr.F($"from {site}"));
        return string.Join(" · ", parts);
    }

    private async Task FromFile()
    {
        var picker = new FileOpenPicker(window.AppWindow.Id);
        // Lists have many endings, so any file can be picked.
        picker.FileTypeFilter.Add("*");
        if (await picker.PickSingleFileAsync() is { } picked)
            await Read(Path.GetFileName(picked.Path), Path.GetFileNameWithoutExtension(picked.Path), null, () => RuleListDownload.FromFile(picked.Path));
    }

    private async Task FromWeb()
    {
        if (await AskAddress() is not { } url) return;
        await Read(url.Host, RuleListDownload.NameOf(url), url.ToString(), () => RuleListDownload.From(url));
    }

    /// Asks for a list's web address; null: not given.
    private static async Task<Uri?> AskAddress()
    {
        var address = new TextBox { Header = Tr.T("Web address"), PlaceholderText = "https://example.com/list.txt", IsSpellCheckEnabled = false };
        var problem = Editors.Problem();
        problem.Title = "";
        var dialog = Editors.Dialog(Root, Tr.T("Add a list from the web"), Ui.Stack(12, problem, address, Ui.Note(Tr.T("The address of a .rules file, of a block list in the AdBlock, hosts or dnsmasq format, or of a text with one MITM rule per line. You see the rules before they are saved."))), 460);
        dialog.PrimaryButtonText = Tr.T("Download");
        Editors.OnSave(dialog, problem, () => Task.FromResult<Saved>(RuleListDownload.Address(address.Text) is null ? Tr.T("The web address must start with https://.") : null));
        return await Ui.InTurn(dialog) == ContentDialogResult.Primary ? RuleListDownload.Address(address.Text) : null;
    }

    /// Reads a new list, for the editor.
    private async Task Read(string what, string name, string? source, Func<Task<string>> text)
    {
        RuleListWork.Read done;
        Work.Reading.Add(what);
        Model.Redraw();
        try
        {
            done = new(await OpenList.Read(await text(), name, source, t => Model.Helper.ReadListAsync(t), MayMitm ? t => Model.Helper.ReadMitmListAsync(t) : null));
        }
        catch (Exception e)
        {
            done = new(new(), (Tr.F($"Could not read \u201c{what}\u201d"), Model.Said(e)));
        }
        finally
        {
            Work.Reading.Remove(what);
            Model.Redraw();
        }
        Work.Finish(done);
    }

    private async Task Refresh(RuleList was)
    {
        if (RuleListDownload.Address(was.Source) is not { } url || !Work.Refreshing.Add(was.Name)) return;
        Work.Said.Remove(was.Name);
        Model.Redraw();
        string? said;
        try
        {
            var got = await Model.Helper.ReadListAsync(await RuleListDownload.From(url));
            // The settings as they are now, not as they were when it began.
            var how = Model.Config.Copy().RefreshList(was, got, out var problem);
            said = problem is not null ? Tr.F($"Not refreshed: {problem}") : how switch
            {
                RuleListRefresh.Changed => Tr.T("Refreshed"),
                RuleListRefresh.Same => Tr.T("Nothing new"),
                _ => Tr.T("Not refreshed: the list was changed meanwhile"),
            };
            // Shown at once; a refusal undoes it.
            if (problem is null && how == RuleListRefresh.Changed)
            {
                // Nobody has read its new MITM rules yet.
                var asks = false;
                var refused = await Model.Save(c =>
                {
                    if (c.RefreshList(was, got, out _) != RuleListRefresh.Changed || Model.Computer is not null) return;
                    c.HoldList(was.Name);
                    asks = c.PoliciesWithList(was.Name).Exists(p => p.MitmHeld == true);
                });
                if (refused is not null)
                {
                    said = null;
                    await Report(refused);
                }
                else if (asks) said = Tr.T("Refreshed. If its MITM rules are new, they wait for your yes in each policy that uses it.");
            }
        }
        catch (Exception e) { said = Tr.F($"Not refreshed: {Model.Said(e)}"); }
        finally { Work.Refreshing.Remove(was.Name); }
        if (said is not null) Work.Said[was.Name] = said;
        Model.Redraw();
    }

    private async Task Export(RuleList l)
    {
        try
        {
            var text = await Model.Helper.ListTextAsync(l);
            var picker = new FileSavePicker(window.AppWindow.Id) { SuggestedFileName = l.FileName(), DefaultFileExtension = ".rules" };
            picker.FileTypeChoices.Add(Tr.T("Rule list"), new List<string> { ".rules" });
            if (await picker.PickSaveFileAsync() is { } picked) await File.WriteAllTextAsync(picked.Path, text, new UTF8Encoding(false));
        }
        catch (Exception e)
        {
            await Ui.Tell(Root, Tr.T("Could not save"), Tr.F($"The list was not saved: {Model.Said(e)}"));
        }
    }

    private async Task Delete(string name)
    {
        if (!await Ui.Confirm(Root, Tr.F($"Delete the rule list \u201c{name}\u201d?"), "", Tr.T("Delete"))) return;
        if (Model.Config.PoliciesWithList(name).Count > 0)
        {
            await Ui.Tell(Root, Tr.T("Could not save"), Tr.F($"A policy uses the rule list \u201c{name}\u201d now, so it stays."));
            return;
        }
        Work.Said.Remove(name);
        await Report(await Model.Save(c => c.RemoveList(name)));
    }

    /// A router's list: only to look at.
    private async Task Show(RuleList list)
    {
        var form = Ui.Stack(12, Ui.Note(Tr.F($"From the router \u201c{Model.Config.RouterName(list.From?.Router)}\u201d: it can be changed on the router only.")),
            list.TooLongToEdit() ? Ui.Note(Tr.F($"This list has {list.Count()} rules, too many to edit here.")) : Editors.RulesToRead(list.Text()));
        var dialog = Editors.Dialog(Root, list.Name, form);
        dialog.PrimaryButtonText = "";
        dialog.CloseButtonText = Tr.T("Close");
        await Ui.InTurn(dialog);
    }

    /// The editor of a new list of either kind.
    private Task EditNew(OpenList list) => list.IsMitm ? EditMitm(list.AsMitm.List, null, list) : Edit(list.AsRules.List, null, list);

    /// In the editor of a new list: the tab of a policy that it is for. typed:
    /// what the editor holds now.
    private StackPanel Kind(OpenList list, Func<(string Name, string Source, string? Rules)> typed, Func<ContentDialog> dialog)
    {
        var tabs = new RadioButtons { Header = Tr.T("Used in"), MaxColumns = 2 };
        tabs.Items.Add(Tr.T("Rules tab"));
        tabs.Items.Add(Tr.T("MITM tab"));
        tabs.SelectedIndex = list.IsMitm ? 1 : 0;
        var refused = Ui.Note("");
        refused.Visibility = Visibility.Collapsed;
        var gone = false;
        void Choose()
        {
            if (gone || tabs.SelectedIndex < 0 || tabs.SelectedIndex == (list.IsMitm ? 1 : 0)) return;
            var (name, source, rules) = typed();
            if (list.Problem(rules, Model.Said) is { } no)
            {
                refused.Text = no;
                refused.Visibility = Visibility.Visible;
                tabs.SelectedIndex = list.IsMitm ? 1 : 0;
                return;
            }
            gone = true;
            // The other kind has an editor of its own, which shows once this one is closed.
            _ = EditNew(list.Changed(name, source, rules));
            Editors.Close(dialog());
        }
        // Not at once: within its event the buttons do not take another choice.
        tabs.SelectionChanged += (_, _) => tabs.DispatcherQueue.TryEnqueue(Choose);
        return Ui.Stack(4, tabs, refused, Ui.Note(Tr.T("The tab of a policy where you choose this list.")));
    }

    /// A list's name, address and rules; old null: a new one. fresh: that one
    /// as it was read or typed so far.
    private async Task Edit(RuleList list, string? old, OpenList? fresh = null)
    {
        var note = fresh?.AsRules.Note;
        var changed = old is null ? null : Model.Watch(c => c.FindList(old));
        var name = new TextBox { Header = Tr.T("Name"), Text = list.Name };
        var address = new TextBox { Header = Tr.T("Web address (optional)"), Text = list.Source ?? "", IsSpellCheckEnabled = false };
        var problem = Editors.Problem();
        var form = Ui.Stack(12, problem, name, address,
            Ui.Note(Tr.T("With a web address, Refresh downloads the list again and replaces the rules below.")),
            Ui.Heading(Tr.T("Rules")));
        // Too many rules to edit here stay as they are.
        var rules = list.TooLongToEdit() ? null : new RuleEditor(Model.Helper, RulesText.ModeSites, Tr.T("Rules"), list.Text(), "example.com", filesHere: Model.Computer is null);
        var version = rules is null ? null : new VersionChoice(Model, rules, null, list.Text())
        {
            Refuses = () => old is not null && Model.Config.PoliciesWithList(old).Find(p => !p.InHiss()) is { } user
                ? Tr.F($"The policy \u201c{user.Name}\u201d uses this list and its rules are in version 1. Change the policy to version 2 first.") : null,
        };
        if (version is not null) form.Children.Add(version.View);
        if (version is not null) form.Children.Add(version.Tidy);
        form.Children.Add(rules is null ? Ui.Note(Tr.F($"This list has {list.Count()} rules, too many to edit here.")) : rules.View);
        if (note is not null) form.Children.Add(Ui.Note(note));
        // Its MITM rules are only used after a yes.
        var mine = old is null || Model.Computer is not null ? [] : Model.Config.Asking(old);
        var yes = new CheckBox { Content = Tr.T("Use the changed MITM rules at once"), IsChecked = Hiss.MayHaveMitm(list.Domains) };
        var asks = Ui.Stack(8, yes, Ui.Note(Tr.F($"These policies use this list: {string.Join(", ", mine.Select(p => p.Name))}. Without the tick, its new MITM rules wait for your yes in each of them, and those from before go on.")));
        bool Asks(string text) => mine.Count > 0 && !Hiss.Same(text, list.Text()) && Hiss.MayHaveMitm(Hiss.Lines(text));
        asks.Visibility = Visibility.Collapsed;
        if (rules is not null) rules.Checked += () => asks.Visibility = Ui.Shown(Asks(rules.Text()));
        form.Children.Add(asks);
        var help1 = Ui.Note(Tr.T("One rule per line, as in a policy: example.com a site and its subdomains, asn:13335 a network, cidr:203.0.113.0/24 or a bare address a range, # a comment."));
        var help2 = Ui.Note(Tr.T("One rule per line, as in a policy in version 2: example.com a site and its subdomains, AS13335 a network, 203.0.113.0/24 a range, # a comment."));
        var help3 = Ui.Note(Tr.T("In version 2.1 a list can have MITM rules too, in @place mitm { }. Each policy asks once before it uses them."));
        form.Children.Add(help1);
        form.Children.Add(help2);
        form.Children.Add(help3);
        ContentDialog? shown = null;
        // From version 2.1 on, one list has the rules for both.
        var kind = fresh is null || !MayMitm ? null : Kind(fresh, () => (name.Text, address.Text, rules?.Text()), () => shown!);
        if (kind is not null) form.Children.Insert(1, kind);
        void ShowVersion()
        {
            (help1.Visibility, help2.Visibility, help3.Visibility) = (Ui.Shown(version?.InHiss != true), Ui.Shown(version?.InHiss == true), Ui.Shown(version?.One == true));
            if (kind is not null) kind.Visibility = Ui.Shown(!(version?.InHiss ?? Hiss.Is(list.Domains)));
        }
        if (version is not null) version.Changed += ShowVersion;
        ShowVersion();

        var dialog = shown = Editors.Dialog(Root, old is null ? Tr.T("New rule list") : Tr.T("Edit rule list"), form);
        Editors.OnSave(dialog, problem, async () =>
        {
            var typed = Json.Read<RuleList>(Json.Write(list));
            (typed.Name, typed.Source) = (name.Text, address.Text);
            if (version?.Problem is { } choose) return choose;
            if (rules is not null)
            {
                if (await rules.Problem() is { } bad) return bad;
                if (typed.SetText(rules.Text()) is { } wrong) return Format.Sentence(wrong);
            }
            if (changed?.Invoke() is { } elsewhere) return elsewhere;
            // Deleted elsewhere: the next save adds it again.
            if (Model.Config.Copy().SaveList(typed, old) is { } no) return no;
            var waits = rules is not null && yes.IsChecked != true && Asks(rules.Text());
            return await Model.Save(c =>
            {
                if (c.SaveList(typed, old) is null && waits) c.HoldList(typed.Name);
            });
        }, fresh?.Typed == true);
        await Ui.InTurn(dialog);
        Rebuild();
    }

    private async Task Report(string? problem)
    {
        // Undone with a refused change before it: that one's message already said so.
        if (problem is not null && problem != AppModel.UndoneWithEarlier) await Ui.Tell(Root, Model.NotSaved, problem);
        Rebuild();
    }
}
