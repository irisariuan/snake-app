using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The fake: lines of a policy's MITM rules, to add and change in a form. The
/// form stands below them: only one dialog can be open.
internal sealed class FakeForm
{
    private readonly AppModel model;
    /// The box with the MITM rules: of the tab, or of the policy's one text.
    private RuleEditor sites;
    private readonly bool known;
    private readonly StackPanel list = Ui.Stack(4);
    /// In version 2 the form only adds: the box is where they are changed.
    private readonly TextBlock inRules = Ui.Note(Tr.T("In version 2 a fake response is a rule like the others. Change it in the box above."));
    private readonly StackPanel form = Ui.Stack(12);
    private readonly InfoBar problem = Editors.Problem();
    private readonly Button add;

    public StackPanel View { get; }

    /// A form is open, and its line is not in the box yet.
    public bool Open => form.Children.Count > 0;

    public FakeForm(AppModel model, RuleEditor sites)
    {
        (this.model, this.sites) = (model, sites);
        known = model.Status?.Knows("fake") ?? true;
        add = Ui.Button(Tr.T("Add a fake response"), null, () => Show(new FakeResponse(), null));
        add.IsEnabled = known;
        problem.Title = "";
        View = Ui.Stack(8, Ui.Heading(Tr.T("Fake responses")), list, inRules, add, form, problem,
            Ui.Note(known ? Tr.T("Snake answers these requests itself, also when the site is down or does not exist. Only secure pages (https) can be answered.")
                : Tr.T("The Snake that runs the policies is older and would not keep this. Update it first.")));
        sites.Checked += List;
    }

    /// Another box has the rules now.
    public void Use(RuleEditor box)
    {
        if (box == sites) return;
        if (Open) Close();
        sites.Checked -= List;
        sites = box;
        sites.Checked += List;
        List();
    }

    /// Shows the lines of the box, once it is on the screen.
    public void List()
    {
        list.Children.Clear();
        inRules.Visibility = Ui.Shown(Hiss.Is(sites.Text()));
        if (Hiss.Is(sites.Text())) return;
        foreach (var e in FakeLines.All(sites.Text()))
        {
            var row = Ui.Button((e.Line.Length > 200 ? e.Line[..200] + "…" : e.Line).ControlsShown(), null, () => _ = Edit(e));
            row.HorizontalAlignment = HorizontalAlignment.Stretch;
            row.HorizontalContentAlignment = HorizontalAlignment.Left;
            row.IsEnabled = known && !Open;
            list.Children.Add(row);
        }
    }

    private void Say(string? why)
    {
        (problem.Message, problem.IsOpen) = (why ?? "", why is not null);
        if (why is not null) problem.StartBringIntoView();
    }

    private async Task Edit(FakeLines.Entry e)
    {
        Say(null);
        try
        {
            if ((await model.Helper.ReadFakeAsync(e.Line)).Fake is not { } f) Say(Tr.T("This line cannot be read. Correct it in the box above."));
            else if (!Open) Show(f, e);
        }
        catch (Exception x) { Say(Tr.Said(x.Message)); }
    }

    private void Close()
    {
        form.Children.Clear();
        shown = null;
        add.IsEnabled = known;
        sites.Locked = false;
        Say(null);
        List();
    }

    /// The fake response in the form.
    private FakeResponse? shown;

    private void Show(FakeResponse f, FakeLines.Entry? old)
    {
        Say(null);
        shown = f;
        sites.Locked = true; // the form's line is put back there
        var site = Ui.Typed(Tr.T("Site"), f.Site, "example.com/api");
        var methods = Ui.Typed(Tr.T("Methods (empty: all)"), string.Join(", ", f.Methods), "GET");
        var conditions = model.Status?.Knows("mitm_where") ?? true ? Visibility.Visible : Visibility.Collapsed;
        var parameters = Ui.Typed(Tr.T("URL parameters (optional)"), string.Join('\r', f.Params), "id=1", 60);
        var asked = Ui.Typed(Tr.T("Request headers (optional)"), string.Join('\r', f.ReqHeaders), "X-Test: 1", 60);
        var parametersNote = Condition("id=1");
        var askedNote = Condition("X-Test: 1");
        parameters.Visibility = asked.Visibility = parametersNote.Visibility = askedNote.Visibility = conditions;
        var text = Ui.Typed(Tr.T("Text to look for (optional)"), f.Text ?? "");
        var part = new ComboBox { Header = Tr.T("Part"), HorizontalAlignment = HorizontalAlignment.Stretch };
        foreach (var w in new[] { "" }.Concat(ContentRule.Places(ContentRule.Upload)))
            part.Items.Add(new ComboBoxItem { Content = w.Length == 0 ? Tr.T("Anywhere") : ContentRule.WhereText(w), Tag = w });
        part.SelectedItem = part.Items.OfType<ComboBoxItem>().First(i => (string)i.Tag == (f.Part ?? ""));
        var regex = new CheckBox { Content = Tr.T("Regular expression"), IsChecked = f.Regex == true };
        var regexNote = Ui.Note("");
        void ShowText()
        {
            part.Visibility = regex.Visibility = regexNote.Visibility = text.Text.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            regexNote.Text = regex.IsChecked == true ? Tr.T("As in Go (RE2). (?i) at the start ignores upper and lower case.") : Tr.T("Upper and lower case count the same.");
        }
        text.TextChanged += (_, _) => ShowText();
        regex.Click += (_, _) => ShowText();
        ShowText();
        var status = Ui.Typed(Tr.T("Status"), f.Status.ToString(System.Globalization.CultureInfo.InvariantCulture), "200");
        var type = Ui.Typed(Tr.T("Content type (empty: automatic)"), f.Type ?? "", "text/html");
        var delay = Ui.Typed(Tr.T("Delay in seconds"), f.DelayText, "0");
        var headers = Ui.Typed(Tr.T("Headers"), f.HeadersText.Replace('\n', '\r'), "X-Test: 1", 60);
        var binary = new CheckBox { Content = Tr.T("The body is base64"), IsChecked = f.Binary == true };
        var body = CodeBox.Typed(Tr.T("Body"), f.BodyText, 100, model.Helper, () => binary.IsChecked == true ? null : type.Text);
        type.TextChanged += (_, _) => body.Recolour();
        binary.Click += (_, _) => body.Recolour();
        var vars = new CheckBox { Content = Tr.T("Fill in parts of the request"), IsChecked = f.Vars == true };
        var apps = new RuleEditor(model.Helper, RulesText.ModeApps, Tr.T("Apps"), f.AppsText, @"app:C:\Program Files\App\app.exe");
        Button? done = null;
        done = Ui.Button(Tr.T("Put in the rules"), null, () => _ = Finish(), accent: true);
        var cancel = Ui.Button(Tr.T("Cancel"), null, Close);
        foreach (var item in new UIElement[]
        {
            Ui.Heading(old is null ? Tr.T("New fake response") : Tr.T("Fake response")),
            site, methods, text, part, regex, regexNote,
            Ui.Note(Tr.T("With a path, only the addresses below it. Methods are such as GET, POST. With a text, only the requests that contain it.")),
            parameters, parametersNote, asked, askedNote,
            Ui.Heading(Tr.T("Answer")),
            status, type, delay, headers, Ui.Note(Tr.T("One per line, as in X-Test: 1.")),
            body.View, binary, Ui.Note(Tr.T("For pictures and other files that are not text.")),
            vars, Ui.Note(Tr.F($"{"{url}, {host}, {path}, {query}, {method}"} in the headers and the body become those of the request.")),
            Ui.Heading(Tr.T("Apps")), apps.View, Ui.Note(Tr.T("One app: rule per line, as in a policy. Empty: every app.")),
            new StackPanel { Orientation = Orientation.Horizontal, Spacing = 8, Children = { done, cancel } },
        }) form.Children.Add(item);
        add.IsEnabled = false;
        List();

        static TextBlock Condition(string example) =>
            Ui.Note(Tr.F($"One per line, as in {example}. With only the name any value will do, and * is any text. A request needs all of them."));

        async Task Finish()
        {
            done!.IsEnabled = false;
            try
            {
                var typed = new FakeResponse
                {
                    Site = site.Text, Text = text.Text, Part = (part.SelectedItem as ComboBoxItem)?.Tag as string, Regex = regex.IsChecked == true ? true : null,
                    Params = Interception.Lines(parameters.Text), ReqHeaders = Interception.Lines(asked.Text),
                    Type = type.Text, Body = f.Body, Comment = f.Comment, Binary = binary.IsChecked == true ? true : null, Vars = vars.IsChecked == true ? true : null,
                };
                typed.TakeBody(body.Text);
                if ((await apps.Problem() ?? typed.Take(status.Text, methods.Text, headers.Text, delay.Text, apps.Text())) is { } wrong)
                {
                    if (shown != f) return;
                    Say(wrong);
                    return;
                }
                var said = await model.Helper.WriteFakeAsync(typed);
                if (shown != f) return; // cancelled meanwhile
                if (said.Line is not { } line)
                {
                    Say(Tr.Said(said.Error ?? ""));
                    return;
                }
                if (Hiss.Is(sites.Text()))
                {
                    var (rule, why) = await model.Helper.InHissAsync(line);
                    if (shown != f) return;
                    if (rule is null)
                    {
                        Say(why);
                        return;
                    }
                    Close();
                    sites.SetText(string.Join("\n", RuleMaking.Adding(rule, Hiss.Lines(sites.Text()), out _)));
                    return;
                }
                Close();
                sites.SetText(FakeLines.Putting(line, old, sites.Text()));
            }
            catch (Exception x) { if (shown == f) Say(Tr.Said(x.Message)); }
            finally { done.IsEnabled = true; }
        }
    }
}
