using System.Text;
using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using Microsoft.Windows.Storage.Pickers;
using SnakeKit;

namespace Snake;

/// What the person does with requests: pause them, change them, send them
/// again, take them along.
public sealed partial class ActivityPage
{
    private Button export = new();
    /// The text carries over when the page is built again.
    private TextBox sites = new();
    private ComboBox whatToPause = new();
    private string pauseWhat = LiveTraffic.Requests;
    private Button pause = new(), resume = new();
    private TextBlock paused = new(), pauseNote = new();
    private StackPanel pausing = new();

    private bool CanMakeRules => Model.Status?.Knows(RuleMaking.Feature) ?? true;
    private bool CanSendAgain => Model.Status?.Knows("mitm_again") ?? true;
    private bool CanPauseAnswers => Model.Status?.Knows("mitm_answers") ?? true;
    private static string Older => Tr.T("The Snake that runs the policies is older and cannot pause, send again or export requests. Update it first.");

    private StackPanel PauseControl()
    {
        var typing = sites.FocusState != FocusState.Unfocused;
        sites = new TextBox { PlaceholderText = Tr.T("example.com, or * for all"), Width = 280, IsSpellCheckEnabled = false, Text = sites.Text };
        AutomationProperties.SetName(sites, Tr.T("Sites to Pause"));
        sites.TextChanged += (_, _) => pause.IsEnabled = LiveTraffic.Sites(sites.Text).Count > 0;
        sites.KeyDown += (_, key) =>
        {
            if (key.Key == Windows.System.VirtualKey.Enter) PauseTyped();
        };
        if (typing)
        {
            var box = sites;
            box.Loaded += (_, _) => { box.Focus(FocusState.Programmatic); box.SelectionStart = box.Text.Length; };
        }
        whatToPause = new ComboBox { MinWidth = 190 };
        AutomationProperties.SetName(whatToPause, Tr.T("What to Pause"));
        foreach (var (what, text) in new[] { (LiveTraffic.Requests, Tr.T("Requests")), (LiveTraffic.Answers, Tr.T("Answers")), (LiveTraffic.Both, Tr.T("Requests and Answers")) })
        {
            var item = new ComboBoxItem { Content = text, Tag = what };
            whatToPause.Items.Add(item);
            if (what == pauseWhat) whatToPause.SelectedItem = item;
        }
        whatToPause.SelectionChanged += (box, _) =>
        {
            pauseWhat = ((box as ComboBox)?.SelectedItem as ComboBoxItem)?.Tag as string ?? LiveTraffic.Requests;
            ShowPause();
        };
        pause = Ui.Button(Tr.T("Pause"), Ui.Glyph.Pause, PauseTyped);
        pause.IsEnabled = LiveTraffic.Sites(sites.Text).Count > 0;
        resume = Ui.Button(Tr.T("Stop Pausing"), Ui.Glyph.Play, () => _ = Hold([], LiveTraffic.Requests));
        (paused, pauseNote) = (Ui.Text(""), Ui.Note(""));
        paused.VerticalAlignment = VerticalAlignment.Center;
        pausing = Ui.Stack(4, Ui.Across(8, sites, whatToPause, pause, resume), paused, pauseNote);
        return pausing;
    }

    private void PauseTyped()
    {
        if (LiveTraffic.Sites(sites.Text) is { Count: > 0 } list) _ = Hold(list, CanPauseAnswers ? pauseWhat : LiveTraffic.Requests);
    }

    private void ShowPause()
    {
        pausing.Visibility = live.Content && Unable is null ? Visibility.Visible : Visibility.Collapsed;
        var (on, able) = (live.Hold.Count > 0, CanSendAgain);
        whatToPause.IsEnabled = CanPauseAnswers;
        sites.Visibility = whatToPause.Visibility = pause.Visibility = able && !on ? Visibility.Visible : Visibility.Collapsed;
        resume.Visibility = paused.Visibility = able && on ? Visibility.Visible : Visibility.Collapsed;
        paused.Text = live.WaitingText;
        paused.Foreground = Ui.Brush(live.Waiting > 0 ? "SystemFillColorCautionBrush" : "TextFillColorPrimaryBrush");
        pauseNote.Text = !able ? Older : on ? Tr.T("They go on by themselves after 5 minutes, or soon after you leave this page.")
            : !CanPauseAnswers ? Tr.T("The Snake that runs the policies is older and can pause only requests. Update it to pause answers too.")
            : pauseWhat switch
            {
                LiveTraffic.Answers => Tr.T("What these sites answer waits until you pass it on, change it or stop it."),
                LiveTraffic.Both => Tr.T("New requests to these sites, and then their answers, wait until you let them go, change them or stop them."),
                _ => Tr.T("New requests to these sites wait until you send, change or stop them."),
            };
    }

    /// Has what these sites are asked or answer wait, in place of what waited before (none: nothing waits).
    private async Task Hold(List<string> list, string what)
    {
        var mine = ++turn;
        var was = (live.Hold, live.HoldWhat);
        (live.Hold, live.HoldWhat) = (list, what);
        Redraw();
        string? why = null;
        var now = was;
        holds++;
        try
        {
            var got = await Model.Helper.HoldAsync(list, what);
            now = (got.Hold, got.HoldWhat);
        }
        catch (Exception e) { why = Model.Said(e); }
        finally { holds--; }
        if (mine == turn)
        {
            turn++;
            (live.Hold, live.HoldWhat) = now;
        }
        Redraw();
        if (why is not null) await Ui.Tell(Root, Model.NotSaved, why);
    }

    /// Asks what may be in the file, and then where it goes. null: all requests.
    private async Task SaveHar(long? id)
    {
        try
        {
            var ask = new ContentDialog
            {
                XamlRoot = Root, Title = Tr.T("Save as a HAR file?"),
                Content = Ui.Text(Tr.T("Browsers and other tools can open the file. Without logins, Snake leaves out cookies, login headers and what looks like a login in addresses. Bodies stay as they are, and can hold passwords.")),
                PrimaryButtonText = Tr.T("Save Without Logins"), SecondaryButtonText = Tr.T("Save With Cookies and Logins"), CloseButtonText = Tr.T("Cancel"),
                DefaultButton = ContentDialogButton.Primary,
            };
            ask.Resources["ContentDialogMaxWidth"] = 680;
            var answer = await Ui.InTurn(ask);
            if (answer == ContentDialogResult.None) return;
            var text = await Model.Helper.HarAsync(id, logins: answer == ContentDialogResult.Secondary);
            var picker = new FileSavePicker(MainWindow.Main.AppWindow.Id) { SuggestedFileName = "Snake.har", DefaultFileExtension = ".har" };
            picker.FileTypeChoices.Add("HAR", new List<string> { ".har" });
            if (await picker.PickSaveFileAsync() is { } picked) await File.WriteAllTextAsync(picked.Path, text, new UTF8Encoding(false));
        }
        catch (Exception e)
        {
            await Ui.Tell(Root, Tr.T("Could not save"), Tr.F($"The file was not saved: {Model.Said(e)}"));
        }
    }

    /// Shows a request to be changed. send throws why it was not sent.
    private async Task Edit(RequestDraft draft, bool held, Func<RequestDraft, Task> send)
    {
        var problem = Editors.Problem();
        problem.Title = "";
        var method = Ui.Typed(Tr.T("Method"), draft.Method);
        var url = Ui.Typed(Tr.T("Address"), draft.Url);
        var headers = Ui.Typed(Tr.T("Headers"), string.Join("\r", draft.Headers), height: 110);
        var body = CodeBox.Typed(Tr.T("Body"), draft.Body, 110, Model.Helper, () => CodeColours.Type(headers.Text, draft.BodyFormat));
        headers.TextChanged += (_, _) => body.Recolour();
        headers.MaxHeight = body.MaxHeight = 260;
        if (draft.IsBodyFixed) body.View.Visibility = Visibility.Collapsed;
        var form = Ui.Stack(12, problem, method, url,
            Ui.Note(held ? Tr.T("A paused request can only go to the site it was made for.")
                : Tr.T("It goes the way that this app\u2019s own requests go now, by your policies. Content rules do not change it.")),
            headers, Ui.Note(Tr.T("One per line, as Name: value. Snake adds the site and the length of the body.")), body.View);
        if (draft.BodyNote is { } note) form.Children.Add(Ui.Note(note));
        var dialog = Editors.Dialog(Root, held ? Tr.T("Change Request") : Tr.T("Send Again"), form);
        dialog.PrimaryButtonText = Tr.T("Send");
        // Enter makes a new line in these boxes.
        dialog.DefaultButton = ContentDialogButton.None;
        Editors.OnSave(dialog, problem, async () =>
        {
            try
            {
                await send(draft.Typed(method.Text, url.Text, headers.Text, body.Text));
                return new Saved(null);
            }
            catch (Exception e) { return new Saved(Model.Said(e)); }
        });
        await Ui.InTurn(dialog);
    }

    /// Shows the answer of a site to be changed. send throws why it was not passed on.
    private async Task Edit(AnswerDraft draft, Func<AnswerDraft, Task> send)
    {
        var problem = Editors.Problem();
        problem.Title = "";
        var status = Ui.Typed(Tr.T("Status"), draft.Status.ToString(System.Globalization.CultureInfo.InvariantCulture));
        var headers = Ui.Typed(Tr.T("Headers"), string.Join("\r", draft.Headers), height: 110);
        var body = CodeBox.Typed(Tr.T("Body"), draft.Body, 160, Model.Helper, () => CodeColours.Type(headers.Text, draft.BodyFormat));
        headers.TextChanged += (_, _) => body.Recolour();
        headers.MaxHeight = body.MaxHeight = 260;
        if (draft.IsBodyFixed) body.View.Visibility = Visibility.Collapsed;
        var form = Ui.Stack(12, problem, status, Ui.Note(Tr.T("The app gets what is written here, not what the site sent.")),
            headers, Ui.Note(Tr.T("One per line, as Name: value. Snake adds the length of the body.")), body.View);
        if (draft.BodyNote is { } note) form.Children.Add(Ui.Note(note));
        var dialog = Editors.Dialog(Root, Tr.T("Change Answer"), form);
        dialog.PrimaryButtonText = Tr.T("Pass On");
        // Enter makes a new line in these boxes.
        dialog.DefaultButton = ContentDialogButton.None;
        Editors.OnSave(dialog, problem, async () =>
        {
            if (draft.Typed(status.Text, headers.Text, body.Text) is not { } typed) return new Saved(Tr.T("The status has to be a number, such as 200."));
            try
            {
                await send(typed);
                return new Saved(null);
            }
            catch (Exception e) { return new Saved(Model.Said(e)); }
        });
        await Ui.InTurn(dialog);
    }

    /// What can be done with one request.
    private sealed partial class RequestActions : StackPanel
    {
        private readonly ActivityPage page;
        private readonly long id;
        /// The policy that took its connection (null: none, or not known any more).
        private readonly int? policy;
        private Exchange request;
        private readonly TextBlock note = Ui.Note("");
        private readonly InfoBar problem = Editors.Problem();
        private readonly StackPanel buttons = Ui.Stack(8);
        private string built = "";
        /// LiveTraffic.Requests or Answers: which of the two waits (null: neither).
        private string? waiting;
        /// Sent again it would go as a plain request.
        private bool socket;
        /// What the person let go or stopped, and the helper does not say so
        /// yet: a request, and then maybe its answer.
        private string? decided;
        private bool changing;

        public RequestActions(ActivityPage page, Exchange e, int? policy)
        {
            (this.page, id, this.policy, request) = (page, e.Id, policy, e);
            problem.Title = "";
            Spacing = 8;
            note.Visibility = Visibility.Collapsed;
            foreach (var x in new UIElement[] { buttons, problem, note }) Children.Add(x);
        }

        public void Show(Exchange e)
        {
            (waiting, socket, request) = (e.AnswerWaits ? LiveTraffic.Answers : e.IsWaiting ? LiveTraffic.Requests : null, e.WebSocket, e);
            Fill();
        }

        private void Fill()
        {
            var waits = waiting == decided ? null : waiting;
            var unable = !page.CanSendAgain ? Older : page.live.Content ? null : Tr.T("Switch live traffic on to use this request.");
            var now = $"{waits ?? "-"} {socket} {unable} {page.CanMakeRules} {page.live.Content}";
            if (built == now) return;
            built = now;
            buttons.Children.Clear();
            buttons.Children.Add(Ui.Heading(waits == LiveTraffic.Answers ? Tr.T("This Answer Waits for You") : waits is not null ? Tr.T("This Request Waits for You") : Tr.T("Use This Request")));
            Button[] first = waits == LiveTraffic.Answers
                ? [Ui.Button(Tr.T("Pass On As It Is"), Ui.Glyph.Play, () => _ = Decide(waits, false), accent: true), Ui.Button(Tr.T("Change and Pass On\u2026"), Ui.Glyph.Edit, () => _ = ChangeAnswer()), Ui.Button(Tr.T("Stop It"), Ui.Glyph.Blocked, () => _ = Decide(waits, true))]
                : waits is not null
                ? [Ui.Button(Tr.T("Send As It Is"), Ui.Glyph.Play, () => _ = Decide(waits, false), accent: true), Ui.Button(Tr.T("Change and Send\u2026"), Ui.Glyph.Edit, () => _ = Change(true)), Ui.Button(Tr.T("Stop It"), Ui.Glyph.Blocked, () => _ = Decide(waits, true))]
                : socket ? [] : [Ui.Button(Tr.T("Send Again\u2026"), Ui.Glyph.Refresh, () => _ = Change(false))];
            Button[] second = [Ui.Button(Tr.T("Copy as cURL"), null, () => _ = Copy()), Ui.Button(Tr.T("Save as HAR\u2026"), Ui.Glyph.Save, () => _ = page.SaveHar(id))];
            var rule = Ui.Button(Tr.T("New rule\u2026"), Ui.Glyph.Add, () => _ = MakeRule());
            second = [.. second, rule];
            foreach (var b in first.Concat(second)) b.IsEnabled = unable is null;
            rule.IsEnabled = page.CanMakeRules && page.live.Content;
            if (waits is not null)
            {
                buttons.Children.Add(Ui.Across(8, first));
                buttons.Children.Add(Ui.Across(8, second));
            }
            else buttons.Children.Add(Ui.Across(8, [.. first, .. second]));
            if (unable is not null) buttons.Children.Add(Ui.Note(unable));
            if (!page.CanMakeRules) buttons.Children.Add(Ui.Note(RuleViews.Older));
        }

        private void Say(string? wrong, string? fine = null)
        {
            (problem.Message, problem.IsOpen) = (wrong ?? "", wrong is not null);
            (note.Text, note.Visibility) = (fine ?? "", fine is null ? Visibility.Collapsed : Visibility.Visible);
        }

        private async Task Decide(string what, bool stop)
        {
            var before = decided;
            decided = what;
            Say(null);
            Fill();
            try
            {
                if (what == LiveTraffic.Answers) await page.Model.Helper.PassOnAsync(id, new HeldReply { Stop = stop });
                else await page.Model.Helper.LetGoAsync(id, new HeldAnswer { Stop = stop });
            }
            catch (Exception e)
            {
                if (decided == what) decided = before;
                Say(page.Model.Said(e));
                Fill();
            }
        }

        private async Task ChangeAnswer()
        {
            if (changing) return; // a second editor would open after this one
            changing = true;
            Say(null);
            try
            {
                await page.Edit(await page.Model.Helper.AnswerDraftAsync(id), async typed =>
                {
                    await page.Model.Helper.PassOnAsync(id, new HeldReply { Answer = typed });
                    decided = LiveTraffic.Answers;
                    Fill();
                });
            }
            catch (Exception e) { Say(page.Model.Said(e)); }
            finally { changing = false; }
        }

        private async Task Change(bool held)
        {
            if (changing) return; // a second editor would open after this one
            changing = true;
            Say(null);
            try
            {
                var draft = await page.Model.Helper.RequestDraftAsync(id);
                await page.Edit(draft, held, async typed =>
                {
                    if (held)
                    {
                        await page.Model.Helper.LetGoAsync(id, new HeldAnswer { Draft = typed });
                        decided = LiveTraffic.Requests;
                        Fill();
                        return;
                    }
                    await page.Model.Helper.SendAgainAsync(typed);
                    Say(null, Tr.T("It was sent. The answer is at the top of the list."));
                });
            }
            catch (Exception e) { Say(page.Model.Said(e)); }
            finally { changing = false; }
        }

        private async Task MakeRule()
        {
            if (changing) return;
            changing = true;
            Say(null);
            try
            {
                await NewRuleDialog.Ask(Root, page.Model, request, policy,
                    name => Say(null, name.Length == 0 ? null : Tr.F($"The rule is among the MITM rules of \u201c{name}\u201d.")));
            }
            finally { changing = false; }
        }

        private async Task Copy()
        {
            try
            {
                var c = await page.Model.Helper.CurlAsync(id);
                Ui.CopyPrivately(c.Text);
                Say(null, c.Loses == true ? Tr.T("Copied, but the command does not hold all of the request. It can hold passwords and what keeps you logged in.")
                    : Tr.T("Copied. The command can hold passwords and what keeps you logged in."));
            }
            catch (Exception e) { Say(page.Model.Said(e)); }
        }
    }
}
