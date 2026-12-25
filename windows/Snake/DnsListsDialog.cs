using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Edits the lists of encrypted DNS servers, and of the names that turn
/// encrypted DNS off (SnakeKit/DnsLists.cs).
internal static class DnsListsDialog
{
    public static async Task Show(XamlRoot root, AppModel model)
    {
        DnsListsDraft draft;
        try { draft = new(model.Config.DnsLists, await model.Helper.PresetDnsListsAsync()); }
        catch (Exception e)
        {
            await Ui.Tell(root, Tr.T("Blocked DNS servers"), model.Said(e));
            return;
        }
        var problem = Editors.Problem();
        var which = new ComboBox { Header = Tr.T("List"), HorizontalAlignment = HorizontalAlignment.Stretch, Tag = Editors.Holds.Nothing };
        which.Items.Add(Tr.T("Server names"));
        which.Items.Add(Tr.T("Server addresses"));
        which.Items.Add(Tr.T("Turn-off names"));
        which.SelectedIndex = 0;
        var note = Ui.Note("");
        var box = Ui.Typed(Tr.T("One per line"), draft[DnsLists.Kind.Names], height: 220);
        box.MaxHeight = 320;
        // All three lists, not only the one that shows.
        box.Tag = new Editors.Holds(() => draft.Changed().IsEmpty ? null : "changed");
        var state = Ui.Note("");
        var restore = new Button { Content = Tr.T("Use the built-in list") };
        DnsLists.Kind Now() => DnsLists.Kinds[Math.Max(0, which.SelectedIndex)];
        void Tell()
        {
            var k = Now();
            var n = draft.Count(k);
            state.Text = draft.IsPreset(k) ? Tr.F($"Built-in list. Entries: {n}") : Tr.F($"Your own list. Entries: {n}");
            restore.IsEnabled = !draft.IsPreset(k);
        }
        void Turn()
        {
            note.Text = Now() switch
            {
                DnsLists.Kind.Names => Tr.T("Host names of DNS over HTTPS servers, one per line. Names below them count too."),
                DnsLists.Kind.Addresses => Tr.T("Addresses and ranges of servers that answer DNS over HTTPS, one per line, such as 1.1.1.1 or 9.9.9.0/24. Do not add addresses that websites use as well: they would stop working."),
                _ => Tr.T("Browsers and systems turn their own encrypted DNS off when these names do not exist. They are answered \u201cno such name\u201d while that switch is on. One per line."),
            };
            box.Text = draft[Now()];
            Tell();
        }
        // TextChanged comes later, when another list may be chosen: the text
        // is taken only where it was typed.
        box.TextChanging += (_, _) => { draft[Now()] = box.Text; Tell(); };
        which.SelectionChanged += (_, _) => Turn();
        restore.Click += (_, _) => box.Text = draft.Preset(Now());
        Turn();
        var dialog = Editors.Dialog(root, Tr.T("Blocked DNS servers"), Ui.Stack(12, problem, which, note, box, state, restore,
            Ui.Note(Tr.T("A line that starts with # is off. The built-in list is updated with Snake; a list you changed stays as you wrote it."))));
        Editors.OnSave(dialog, problem, async () =>
        {
            var changed = draft.Changed();
            if (changed.IsEmpty) return null;
            DnsLists made;
            // The helper says at once what is wrong with a line, while it can
            // still be corrected here. What is typed meanwhile would be lost.
            which.IsEnabled = box.IsEnabled = restore.IsEnabled = false;
            try { made = await model.Helper.CheckDnsListsAsync(changed); }
            catch (Exception e) { return model.Said(e); }
            finally
            {
                which.IsEnabled = box.IsEnabled = true;
                Tell();
            }
            return Saved.Behind(model, Tr.T("Saving the blocked DNS servers"), model.Save(c => DnsLists.Put(made, changed, c)));
        });
        await Ui.InTurn(dialog);
    }
}
