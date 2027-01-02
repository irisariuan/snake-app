using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The MITM rule lists on the Rule lists page.
public sealed partial class RuleListsPage
{
    private bool KnowsMitm => Model.Status?.Knows("mitm_lists") ?? true;
    /// Another computer takes these only from itself.
    private bool MayMitm => KnowsMitm && Model.Computer is null;

    private object MitmKey() => new
    {
        KnowsMitm, Model.MitmLists.Working, Model.MitmLists.Said,
        all = Model.Config.MitmLists.Select(l => new { l.Name, l.Source, n = l.Count, l.Waiting?.Mark }).ToList(),
        users = Model.Config.Policies.Where(p => p.MitmLists.Count > 0).Select(p => new { p.Name, p.MitmLists }).ToList(),
    };

    private Button ForMitm(Button b)
    {
        Editing(b);
        b.IsEnabled &= MayMitm;
        return b;
    }

    /// The list of that name as it is now, not as it was when the page was built.
    private void WithMitm(string name, Func<MitmList, Task> what)
    {
        if (Model.Config.FindMitmList(name) is { } l) _ = what(l);
    }

    private void BuildMitm(StackPanel page)
    {
        page.Children.Add(Ui.Row(Ui.Heading(Tr.T("MITM rule lists")), Ui.Across(8,
            ForMitm(Ui.Button(Tr.T("Add from the web…"), Ui.Glyph.Globe, () => _ = MitmFromWeb())),
            ForMitm(Ui.Button(Tr.T("New MITM rule list"), Ui.Glyph.Add, () => _ = EditMitm(new MitmList(), null))))));
        if (!KnowsMitm) page.Children.Add(Editors.Older(false));
        else if (Model.Computer is not null) page.Children.Add(Ui.Note(Tr.F($"These rules can be changed only on {Model.Computer.Name} itself.")));
        page.Children.Add(Ui.Note(Tr.T("Rules for the MITM tab that several policies can use. Choose them in that tab. A list with a web address is looked at about once a day while this app is open. A new version waits for your yes, unless you accept incoming MITM rules in the settings.")));
        foreach (var l in Model.Config.MitmLists)
        {
            var name = l.Name;
            var working = Model.MitmLists.Working.Contains(name);
            var users = Model.Config.PoliciesWithMitmList(name);
            var buttons = Ui.Across(8, ForMitm(Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => WithMitm(name, now => EditMitm(now, now.Name)))));
            void Add(string glyph, string tip, bool enabled, Action click)
            {
                var b = Editors.Small(glyph, tip, click);
                AutomationProperties.SetName(b, tip);
                b.IsEnabled = enabled && MayMitm;
                buttons.Children.Add(b);
            }
            if (l.Site is not null) Add(Ui.Glyph.Refresh, Tr.T("Refresh"), !working, () => WithMitm(name, async now => await Report(await Model.MitmLists.Look(now))));
            Add(Ui.Glyph.Delete, Tr.T("Delete"), users.Count == 0, () => _ = DeleteMitm(name));
            var row = Ui.Row(Ui.Lead(Ui.Icon(Ui.Glyph.List, 20), Ui.Label(l.ShownName, MitmDetails(l, users),
                more: working ? Tr.T("Refreshing…") : Model.MitmLists.Said.GetValueOrDefault(name))), buttons);
            page.Children.Add(l.Waiting is null ? Ui.Card(row)
                : Ui.Card(row, Ui.Info(InfoBarSeverity.Warning, "", Tr.T("A new version waits for your yes."), ForMitm(Ui.Button(Tr.T("Review…"), null, () => WithMitm(name, Review))))));
        }
    }

    private static string MitmDetails(MitmList l, List<Policy> users)
    {
        var parts = new List<string>
        {
            l.Count == 1 ? Tr.T("1 rule") : Tr.F($"{l.Count} rules"),
            users.Count switch
            {
                0 => Tr.T("no policy uses it"),
                1 => Tr.F($"used by \u201c{users[0].Name}\u201d"),
                _ => Tr.F($"used by {users.Count} policies"),
            },
        };
        if (l.Site is { } site) parts.Add(Tr.F($"from {site}"));
        return string.Join(" · ", parts);
    }

    private async Task MitmFromWeb()
    {
        if (await AskAddress(Tr.T("The address of a text with one MITM rule per line. You see the rules before they are saved.")) is not { } url) return;
        await Read(url.Host, async () =>
        {
            var got = await Model.Helper.ReadMitmListAsync(await RuleListDownload.From(url));
            return new(new RuleList(), got.Note, Mitm: got.ToList(RuleListDownload.NameOf(url), url.ToString()));
        });
    }

    private async Task DeleteMitm(string name)
    {
        if (!await Ui.Confirm(Root, Tr.F($"Delete the rule list \u201c{MitmLists.Shown(name)}\u201d?"), "", Tr.T("Delete"))) return;
        if (Model.Config.PoliciesWithMitmList(name).Count > 0)
        {
            await Ui.Tell(Root, Tr.T("Could not save"), Tr.F($"A policy uses the rule list \u201c{MitmLists.Shown(name)}\u201d now, so it stays."));
            return;
        }
        Model.MitmLists.Said.Remove(name);
        await Report(await Model.Save(c => c.RemoveMitmList(name)));
    }

    /// The lines whole, however long: this is what the person says yes to.
    private static string LinesShown(IEnumerable<string> lines) => string.Join("\n", lines.Select(l => l.ControlsShown()));

    private Task Review(MitmList list) => Review(Model, Root, list, Report);

    /// What a new version of a list changes, for the person's yes. The Policies page shows it too.
    internal static async Task Review(AppModel model, XamlRoot root, MitmList list, Func<string?, Task> report)
    {
        if (list.Waiting is not { } found) return;
        var (name, mark) = (list.Name, found.Mark);
        var changes = new MitmChanges(list.Lines, found.Lines);
        var form = Ui.Stack(12, Ui.Note(Tr.T("Snake uses the version you have until you choose. The rules decide whose secure traffic Snake can read and change.")));
        if (changes.Opened > 0) form.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", Tr.T("It no longer leaves everything alone that your version does: see the removed lines with !.")));
        if (changes.Reordered) form.Children.Add(Ui.Text(Tr.T("The order of the rules is different, or how often one is there: see the whole new version below.")));
        void Lines(string title, List<string> lines)
        {
            if (lines.Count == 0) return;
            form.Children.Add(Ui.Heading($"{title} ({lines.Count})"));
            var box = Editors.RulesToRead(LinesShown(lines));
            AutomationProperties.SetName(box, title);
            form.Children.Add(box);
        }
        Lines(Tr.T("Added lines"), changes.Added);
        Lines(Tr.T("Removed lines"), changes.Removed);
        if (changes.Reordered) Lines(Tr.T("Rules"), found.Lines);
        var dialog = Editors.Dialog(root, list.ShownName, form);
        dialog.PrimaryButtonText = Tr.T("Use new version");
        dialog.SecondaryButtonText = Tr.T("Keep mine");
        // Enter alone is no yes.
        dialog.DefaultButton = ContentDialogButton.None;
        var said = await Ui.InTurn(dialog);
        if (said == ContentDialogResult.None) return;
        var yes = said == ContentDialogResult.Primary;
        // Only to what was on the screen: another version may wait by now.
        if (!model.Config.Copy().AnswerMitmList(name, mark, yes))
        {
            await Ui.Tell(root, Tr.T("Could not save"), Tr.T("The list was changed meanwhile. Look at it again."));
            return;
        }
        model.MitmLists.Said.Remove(name);
        await report(await model.Save(c => c.AnswerMitmList(name, mark, yes)));
    }

    /// A list's name, address and rules; old null: a new one. note: what was
    /// left out when it was read.
    private async Task EditMitm(MitmList list, string? old, string? note = null)
    {
        // What waits is not edited here, and may come meanwhile.
        var changed = old is null ? null : Model.Watch(c => c.FindMitmList(old) is { } l ? new { l.Name, l.Source, l.Lines, l.Description } : null);
        var name = new TextBox { Header = Tr.T("Name"), Text = list.Name };
        var address = new TextBox { Header = Tr.T("Web address (optional)"), Text = list.Source ?? "", IsSpellCheckEnabled = false };
        var problem = Editors.Problem();
        var form = Ui.Stack(12, problem, name, address,
            Ui.Note(Tr.T("With a web address, Snake looks for a new version about once a day. It waits for your yes, unless you accept incoming MITM rules in the settings.")),
            Ui.Heading(Tr.T("Rules")));
        // Too many rules to edit here stay as they are, but can be seen before the yes.
        var rules = list.TooLongToEdit ? null : new RuleEditor(Model.Helper, RulesText.ModeIntercept, Tr.T("Rules"), list.Text, "example.com");
        if (rules is not null) form.Children.Add(rules.View);
        else
        {
            form.Children.Add(Ui.Note(Tr.F($"This list has {list.Count} rules, too many to edit here.")));
            var all = Editors.RulesToRead(LinesShown(list.Lines));
            AutomationProperties.SetName(all, Tr.T("Rules"));
            form.Children.Add(all);
        }
        if (note is not null) form.Children.Add(Ui.Note(note));
        form.Children.Add(Ui.Note(Tr.T("One rule per line, as in the MITM tab of a policy. !name leaves a site alone in every policy that uses this list. Read a list from the web before you save it: its rules decide whose secure traffic Snake can read and change.")));

        var dialog = Editors.Dialog(Root, old is null ? Tr.T("New MITM rule list") : Tr.T("MITM rule list"), form);
        Editors.OnSave(dialog, problem, async () =>
        {
            MitmList Typed()
            {
                var l = Json.Read<MitmList>(Json.Write(list));
                (l.Name, l.Source) = (name.Text, address.Text);
                if (rules is not null) l.Lines = Interception.Lines(rules.Text());
                return l;
            }
            if (rules is not null && await rules.Problem() is { } bad) return bad;
            if (changed?.Invoke() is { } elsewhere) return elsewhere;
            var typed = Typed();
            if (Model.Config.Copy().SaveMitmList(typed, old) is { } no) return no;
            if (old is not null) Model.MitmLists.Said.Remove(old); // of its old name or address
            // Made anew each time: the save may run again on newer settings.
            var kept = Json.Write(Typed());
            return await Model.Save(c => c.SaveMitmList(Json.Read<MitmList>(kept), old));
        });
        await Ui.InTurn(dialog);
        Rebuild();
    }
}
