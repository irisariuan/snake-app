using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// A policy's content rules in its MITM tab, with a form to add and change
/// one. The form is in the tab because Windows shows one dialog at a time.
/// All of it is saved with the policy.
internal sealed class ContentForm
{
    private readonly AppModel model;
    private readonly bool may;
    private readonly StackPanel list = Ui.Stack(4);
    private readonly StackPanel form = Ui.Stack(12);
    private readonly InfoBar problem = Editors.Problem();
    private readonly Button add;

    public StackPanel View { get; }

    /// The rules as the tab has them.
    public List<ContentRule> Rules { get; }

    /// A form is open, and its rule is not in the list yet.
    public bool Open => form.Children.Count > 0;

    /// here: the policy is this computer's, not a managed one's.
    public ContentForm(AppModel model, Policy p, bool here)
    {
        this.model = model;
        Rules = p.Copy().Content;
        var known = model.Status?.Knows("policy_content") ?? true;
        may = known && here;
        add = Ui.Button(Tr.T("Add a content rule"), null, () => Show(null));
        problem.Title = "";
        View = Ui.Stack(8, Ui.Heading(Tr.T("Content rules")), list, add, form, problem,
            Ui.Note(known ? Tr.T("Look for a text in what apps send and the sites above answer, and record, block or replace it. These rules open no site by themselves.")
                : Tr.T("The Snake that runs the policies is older and would not keep this. Update it first.")));
        List();
    }

    /// For screenshots: the first rule's form.
    public void OpenFirst()
    {
        if (Rules.Count > 0) Show(Rules[0]);
    }

    private void List()
    {
        list.Children.Clear();
        add.IsEnabled = may && !Open;
        foreach (var r in Rules)
        {
            var toggle = new ToggleSwitch { IsOn = r.Disabled != true, OnContent = "", OffContent = "", MinWidth = 0, IsEnabled = may };
            AutomationProperties.SetName(toggle, r.Title.ControlsShown());
            toggle.Toggled += (_, _) => r.Disabled = toggle.IsOn ? null : true;
            var edit = Ui.Button(Tr.T("Edit"), Ui.Glyph.Edit, () => Show(r));
            var remove = Editors.Remove(() =>
            {
                Rules.Remove(r);
                List();
            });
            edit.IsEnabled = remove.IsEnabled = may && !Open;
            list.Children.Add(Ui.Card(Ui.Row(Ui.Label((r.Title.Length > 200 ? r.Title[..200] + "…" : r.Title).ControlsShown(), r.Detail), Ui.Across(8, toggle, edit, remove))));
        }
    }

    private void Say(string? why)
    {
        (problem.Message, problem.IsOpen) = (why ?? "", why is not null);
        if (why is not null) problem.StartBringIntoView();
    }

    private void Close()
    {
        form.Children.Clear();
        Say(null);
        List();
    }

    /// old null: a new rule.
    private void Show(ContentRule? old)
    {
        Say(null);
        var r = old ?? new ContentRule();
        var name = new TextBox { Header = Tr.T("Name (optional)"), Text = r.Name ?? "" };

        static ComboBox Choice(string header, IEnumerable<string> values, Func<string, string> text, string now)
        {
            var box = new ComboBox { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch };
            Fill(box, values, text, now);
            return box;
        }
        // Each item carries its raw word; one that a newer helper made is kept.
        static void Fill(ComboBox box, IEnumerable<string> values, Func<string, string> text, string now)
        {
            box.Items.Clear();
            foreach (var v in values.Append(now).Distinct())
                box.Items.Add(new ComboBoxItem { Content = text(v), Tag = v, IsSelected = v == now });
            box.SelectedItem = box.Items.OfType<ComboBoxItem>().First(i => (string)i.Tag == now);
        }
        static string Picked(ComboBox box) => (box.SelectedItem as ComboBoxItem)?.Tag as string ?? "";

        var direction = Choice(Tr.T("Look at"), ContentRule.Directions, ContentRule.DirectionText, r.Direction);
        var where = Choice(Tr.T("Part"), ContentRule.Places(r.Direction), ContentRule.WhereText, r.Where);
        direction.SelectionChanged += (_, _) =>
        {
            var places = ContentRule.Places(Picked(direction));
            Fill(where, places, ContentRule.WhereText, places.Contains(Picked(where)) ? Picked(where) : ContentRule.Body);
        };
        var pattern = InterceptionPage.Typed(Tr.T("Text to look for"), r.Pattern);
        var regex = new CheckBox { Content = Tr.T("Regular expression"), IsChecked = r.Regex == true };
        var regexNote = Ui.Note("");
        void ShowRegex() => regexNote.Text = regex.IsChecked == true ? Tr.T("As in Go (RE2). (?i) at the start ignores upper and lower case.") : Tr.T("Upper and lower case count the same.");
        regex.Click += (_, _) => ShowRegex();
        ShowRegex();
        var action = Choice(Tr.T("When it is found"), ContentRule.Actions, ContentRule.ActionText, r.Action.Length > 0 ? r.Action : ContentRule.Record);
        var replace = InterceptionPage.Typed(Tr.T("Replace with"), r.Replacement ?? "");
        var actionNote = Ui.Note("");
        void ShowAction()
        {
            replace.Visibility = Picked(action) == ContentRule.Replace ? Visibility.Visible : Visibility.Collapsed;
            actionNote.Text = Picked(action) switch
            {
                ContentRule.Block => Tr.T("The request is stopped, and the app gets an answer that says so."),
                ContentRule.Replace => Tr.T("Every match is replaced. With a regular expression, $1 stands for its first group. An answer that arrives bit by bit reaches the app with a small delay."),
                _ => Tr.T("The request is marked in the live traffic. Nothing is changed."),
            };
        }
        action.SelectionChanged += (_, _) => ShowAction();
        ShowAction();
        var sites = InterceptionPage.Typed(Tr.T("Sites"), string.Join("\r", r.Sites), "example.com/shop", 70);
        var apps = new RuleEditor(model.Helper, RulesText.ModeApps, Tr.T("Apps"), r.AppsText, @"app:C:\Program Files\App\app.exe");
        Button? done = null;
        done = Ui.Button(Tr.T("Put in the rules"), null, () => _ = Finish(), accent: true);
        foreach (var item in new UIElement[]
        {
            Ui.Heading(old is null ? Tr.T("New content rule") : Tr.T("Content rule")),
            name, direction, where, pattern, regex, regexNote, action, replace, actionNote, sites,
            Ui.Note(Tr.T("One per line, also with a path: example.com/shop. Empty: every site that the policy opens. A rule does not add a site to those.")),
            Ui.Heading(Tr.T("Apps")), apps.View, Ui.Note(Tr.T("One app: rule per line, as in a policy. Empty: every app.")),
            new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { done, Ui.Button(Tr.T("Cancel"), null, Close) } },
        }) form.Children.Add(item);
        List();

        async Task Finish()
        {
            done!.IsEnabled = false;
            try
            {
                var bad = await apps.Problem();
                if (!form.Children.Contains(name)) return; // cancelled meanwhile
                var typed = Json.Read<ContentRule>(Json.Write(r));
                (typed.Direction, typed.Where, typed.Action) = (Picked(direction), Picked(where), Picked(action));
                (typed.Pattern, typed.Regex, typed.Replacement) = (pattern.Text, regex.IsChecked, replace.Text);
                if ((bad ?? typed.Take(name.Text, sites.Text, apps.Text())) is { } wrong)
                {
                    Say(wrong);
                    return;
                }
                if (old is not null) Rules[Rules.IndexOf(old)] = typed;
                else Rules.Add(typed);
                Close();
            }
            finally { done.IsEnabled = true; }
        }
    }
}
