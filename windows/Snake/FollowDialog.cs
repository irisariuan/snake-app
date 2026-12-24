using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// One saved router: asking to follow it, and what it is to this computer
/// (SnakeKit/Follow.cs). Open, it goes along with what the helper says.
public sealed class FollowDialog
{
    public static string Older => Tr.T("The Snake that runs the policies is older and cannot follow a router. Update it first.");

    private readonly AppModel model;
    private readonly string key;
    private readonly StackPanel body = new() { Spacing = 12 };
    private readonly TextBox name;
    private FollowInfo? info;
    /// Why the last change was refused.
    private string? problem;
    /// Its own changes that wait: what is read meanwhile is older.
    private int waiting;
    private bool open = true;
    private string? shown, readFor;
    /// The time of the last look, which changes by itself every half minute:
    /// changed in place, so that an open list stays open.
    private TextBlock? seenAt;

    private FollowDialog(AppModel model, string key)
    {
        (this.model, this.key) = (model, key);
        name = new TextBox { Header = Tr.T("Name of this device"), Text = model.DeviceName };
    }

    public static async Task Show(AppModel model, XamlRoot root, string key)
    {
        if (model.Config.Routers.Find(r => r.Key == key) is not { } router) return;
        var me = new FollowDialog(model, key);
        var dialog = Editors.Dialog(root, router.Shown, me.body);
        dialog.PrimaryButtonText = "";
        dialog.CloseButtonText = Tr.T("Close");
        dialog.DefaultButton = ContentDialogButton.None;
        void Changed()
        {
            // Forgotten meanwhile.
            if (model.Config.Routers.All(r => r.Key != key)) dialog.Hide();
            else me.Update();
        }
        me.Update();
        model.Changed += Changed;
        try { await Ui.InTurn(dialog); }
        finally
        {
            model.Changed -= Changed;
            me.open = false;
        }
    }

    private FollowStatus? State => model.Status?.FollowOf(key);

    /// Everything it shows, as text.
    private string Key() => Json.Write(new
    {
        f = State is { } f ? new { f.State, f.Profile, f.Problem, f.MayEdit, f.Changed, seen = f.Checked is not null } : null, info, refused = problem, model.Problem, model.Config.DefaultProfile, running = model.Status?.Profile?.Id, model.ConfigRead,
        knows = model.Status?.Knows("follow_router"), t = model.Config.Tunnels.Select(t => new { t.Id, t.Label }),
        profiles = model.Config.Profiles.Select(p => new { p.Id, p.Name }), p = model.Config.PoliciesFrom(key).Select(p => new { p.Id, p.Name }),
        off = model.Config.Folders.Find(f => f.From?.Router == key)?.Off, through = model.Config.Routers.Find(r => r.Key == key)?.Tunnel,
    });

    private void Update()
    {
        var now = Json.Write(new { State });
        if (now != readFor && waiting == 0)
        {
            readFor = now;
            _ = Read();
        }
        if (seenAt is not null && State?.Checked is { } seen) seenAt.Text = Shown(seen);
        var all = Key();
        if (all == shown) return;
        shown = all;
        Draw();
    }

    private async Task Read()
    {
        var got = await model.ReadFollowing();
        if (got is null || waiting > 0 || !open) return;
        // The boxes on screen hold the parts of the one they show.
        if (Json.Write(info) != Json.Write(got)) info = got;
        Update();
    }

    /// Sends a change; the dialog, or a message once it is closed, says why
    /// it was refused, after undo.
    private async Task Send(Task<string?> change, Action? undo = null)
    {
        waiting++;
        problem = null;
        Update();
        var why = await change;
        waiting--;
        // Read again, whatever became of it.
        readFor = null;
        if (why is not null) undo?.Invoke();
        if (why is not null && why != AppModel.UndoneWithEarlier)
        {
            problem = why;
            if (!open) await Ui.Tell(MainWindow.Main.Content.XamlRoot, Tr.T("Could not change what is followed"), why);
        }
        if (open) Update();
    }

    private void Draw()
    {
        body.Children.Clear();
        seenAt = null;
        if ((problem ?? model.Problem) is { } why) body.Children.Add(Ui.Info(InfoBarSeverity.Error, "", why));
        if (State is not { } f)
        {
            Asking();
            return;
        }
        Now(f);
        if (f.Profile is { } id && model.Config.Profiles.Find(p => p.Id == id) is { } profile) ItsProfile(profile);
        if (f.Profile is not null)
        {
            if (info?.Of(key) is { Tunnels.Count: > 0 } detail) Tunnels(detail);
            Policies(info?.Of(key));
            MadeOwn(info?.Of(key)?.Own ?? []);
        }
        var stop = Ui.Button(f.Profile is null ? Tr.T("Stop asking") : Tr.T("Stop following…"), null, () =>
        {
            if (State?.Profile is null) _ = Send(model.StopFollowing(key, remove: true));
        });
        if (f.Profile is not null)
        {
            var menu = new MenuFlyout();
            void Add(string text, bool remove)
            {
                var item = new MenuFlyoutItem { Text = text };
                item.Click += (_, _) => _ = Send(model.StopFollowing(key, remove));
                menu.Items.Add(item);
            }
            Add(Tr.T("Keep its policies as my own"), false);
            Add(Tr.T("Remove its policies"), true);
            stop.Flyout = menu;
            body.Children.Add(Ui.Note(Tr.T("Once you stop following it, changes on the router no longer arrive here.")));
        }
        stop.IsEnabled = model.ConfigRead;
        body.Children.Add(stop);
    }

    private void Ask()
    {
        // Asked again, "" keeps the name it asked with before.
        var called = State is null ? name.Text.Trim() : "";
        if (called.Length > 0 || State is not null) _ = Send(model.Follow(key, called));
    }

    private void Asking()
    {
        var knows = model.Status?.Knows("follow_router") == true;
        var ask = Ui.Button(Tr.T("Follow this router"), null, Ask, accent: true);
        ask.IsEnabled = knows && model.ConfigRead;
        body.Children.Add(name);
        body.Children.Add(Ui.Note(Tr.T("The router's owner sees this name and allows the device on the router's Snake page, under Policies. The device must be on the router's network, or have a tunnel to the router.")));
        body.Children.Add(ask);
        if (!knows) body.Children.Add(Ui.Note(Older));
        body.Children.Add(Ui.Heading(Tr.T("What happens")));
        body.Children.Add(Ui.Note(Tr.T("The router's policies become a profile here. You choose when it runs.")));
        body.Children.Add(Ui.Note(Tr.T("When they change on the router, they change here too.")));
        body.Children.Add(Ui.Note(Tr.T("The router's tunnel keys are not copied. A tunnel of the same name here is used instead; without one, the traffic goes through the router or is blocked, never out directly.")));
    }

    private static string Shown(DateTimeOffset t) => t.ToLocalTime().ToString("g", System.Globalization.CultureInfo.CurrentCulture);

    private void Now(FollowStatus f)
    {
        if (f.IsWaiting && info?.Code is { Length: > 0 } code)
        {
            var big = Ui.Big(code);
            big.IsTextSelectionEnabled = true;
            big.FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas");
            body.Children.Add(Ui.Card(Ui.Heading(Tr.T("Code")), big));
        }
        var rows = Ui.Stack(6, Ui.Row(Ui.Text(Tr.T("State")), Ui.Text(f.Text)));
        if (f.Checked is { } seen) rows.Children.Add(Ui.Row(Ui.Text(Tr.T("Last checked")), seenAt = Ui.Text(Shown(seen))));
        if (f.Changed is { } changed) rows.Children.Add(Ui.Row(Ui.Text(Tr.T("Last change")), Ui.Text(Shown(changed))));
        var may = f.MayEdit == true;
        if (f.Profile is not null && f.State == FollowStatus.Ok)
            rows.Children.Add(Ui.Row(Ui.Text(Tr.T("Changes from here")), Ui.Text(may ? Tr.T("Allowed") : Tr.T("Not allowed"))));
        body.Children.Add(Ui.Card(rows));
        if (!string.IsNullOrEmpty(f.Problem)) body.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", Format.Sentence(f.Problem)));
        var called = info is { Name.Length: > 0 } ? info.Name : name.Text.Trim();
        var says = f.State switch
        {
            FollowStatus.Waiting => Tr.F($"Open the router's Snake page, go to Policies and allow \u201c{called}\u201d if it shows the same code."),
            FollowStatus.Ok => may ? Tr.T("You can edit the router's policies here. A change is saved on the router and then applies to every device there.")
                : Tr.T("The policies can be changed on the router only. To change them from here too, allow it for this device on the router's Snake page, under Policies."),
            FollowStatus.Refused when f.Profile is not null => Tr.T("The policies stay as they were last, and get no more changes from the router."),
            _ => null,
        };
        if (says is not null) body.Children.Add(Ui.Note(says));
        if (f.State is FollowStatus.Ok or FollowStatus.Waiting) return;
        var again = Ui.Button(Tr.T("Ask again"), null, Ask);
        again.IsEnabled = model.ConfigRead;
        body.Children.Add(again);
    }

    private void ItsProfile(Profile profile)
    {
        body.Children.Add(Ui.Heading(Tr.T("Profile")));
        var id = profile.Id;
        var running = model.Status?.Profile?.Id == id;
        body.Children.Add(Ui.Row(Ui.Text(running ? Tr.F($"{profile.Name} (running)") : profile.Name),
            running ? null : Ui.Button(Tr.T("Use now"), null, () => _ = Send(model.PickProfile(id)))));
        var first = new CheckBox { Content = Tr.T("Default profile: runs where no other is linked or chosen"), IsChecked = model.Config.DefaultProfile == id };
        first.Click += (_, _) =>
        {
            var on = first.IsChecked == true;
            _ = Send(model.Save(c =>
            {
                if (on) c.DefaultProfile = id;
                else if (c.DefaultProfile == id) c.DefaultProfile = null;
            }));
        };
        body.Children.Add(first);
    }

    /// What this computer uses for each tunnel of the router.
    private void Tunnels(FollowDetail detail)
    {
        var c = model.Config;
        string Called(string now) => now switch
        {
            FollowDetail.Via => Tr.T("Through the router"),
            FollowDetail.Block => Tr.T("Blocked"),
            _ => c.TunnelLabel(now),
        };
        body.Children.Add(Ui.Heading(Tr.T("The router's tunnels here")));
        // A tunnel of this computer reaches the router.
        var through = !string.IsNullOrEmpty(c.Routers.Find(r => r.Key == key)?.Tunnel);
        foreach (var t in detail.Tunnels)
        {
            var options = new List<(string id, string text)> { ("", Tr.F($"Automatic: {Called(t.Now)}")) };
            options.AddRange(c.Tunnels.Select(x => (x.Id, x.Label)));
            if (through || t.Choice == FollowDetail.Via) options.Add((FollowDetail.Via, Tr.T("Through the router")));
            options.Add((FollowDetail.Block, Tr.T("Blocked")));
            if (options.All(o => o.id != t.Choice)) options.Add((t.Choice, Called(t.Choice)));
            var box = new ComboBox { Header = TunnelType.RouterLabel(t.Id, t.Name), HorizontalAlignment = HorizontalAlignment.Stretch };
            foreach (var (_, text) in options) box.Items.Add(text);
            box.SelectedIndex = options.FindIndex(o => o.id == t.Choice);
            box.SelectionChanged += (_, _) =>
            {
                if (box.SelectedIndex < 0 || options[box.SelectedIndex].id is var want && want == t.Choice) return;
                t.Choice = options[box.SelectedIndex].id;
                if (t.Choice.Length > 0) t.Now = t.Choice;
                // The box shows it already, and keeps the keyboard.
                var refused = problem is not null;
                problem = null;
                if (!refused) shown = Key();
                _ = Send(model.SetFollowTunnels(key, detail.Choices));
            };
            body.Children.Add(box);
        }
        body.Children.Add(Ui.Note(Tr.F($"Choose what {model.Here} uses for each tunnel of the router. Automatic: its tunnel of the same name, else through the router when it has a tunnel to it, else the traffic is blocked. On the router's own network, the router carries the traffic.")));
    }

    private void Policies(FollowDetail? detail)
    {
        body.Children.Add(Ui.Heading(Tr.T("Its policies")));
        var policies = model.Config.PoliciesFrom(key);
        if (model.Config.Folders.Find(f => f.From?.Router == key) is { } folder)
        {
            var on = new ToggleSwitch { Header = Tr.T("Policies in this folder"), IsOn = folder.Off != true, OnContent = Tr.T("Work as each one is set"), OffContent = Tr.T("All turned off") };
            on.Toggled += (_, _) =>
            {
                bool? off = on.IsOn ? null : true;
                _ = Send(model.Save(c =>
                {
                    foreach (var f in c.Folders.Where(f => f.From?.Router == key)) f.Off = off;
                }));
            };
            body.Children.Add(on);
        }
        if (policies.Count == 0) body.Children.Add(Ui.Note(Tr.T("The router has no policy for this device.")));
        foreach (var p in policies)
        {
            var notes = detail?.Policies.Find(n => n.Id == p.Id)?.Notes ?? [];
            body.Children.Add(Ui.Card(Ui.Label(p.Name, notes.Count == 0 ? null : string.Join("\n", notes.Select(Tr.Said)))));
        }
        if (detail?.Others is { } n and > 0)
            body.Children.Add(Ui.Note(n == 1 ? Tr.T("1 more policy of the router is for other devices, so it is not here.") : Tr.F($"{n} more policies of the router are for other devices, so they are not here.")));
    }

    /// The router's policies that the person made their own here.
    private void MadeOwn(List<FollowDetail.OwnPolicy> own)
    {
        if (own.Count == 0) return;
        void Show(List<FollowDetail.OwnPolicy> now)
        {
            if (info?.Of(key) is { } detail) detail.Own = now;
        }
        body.Children.Add(Ui.Heading(Tr.T("Made your own")));
        foreach (var p in own)
        {
            var back = Ui.Button(Tr.T("Bring back"), null, () =>
            {
                Show(own.FindAll(x => x.Id != p.Id));
                _ = Send(model.BringBack(key, p.Id), () => Show(own));
            });
            back.IsEnabled = model.ConfigRead;
            body.Children.Add(Ui.Row(Ui.Text(p.Name), back));
        }
        body.Children.Add(Ui.Note(Tr.T("Your own policy is used instead of each of these. If you bring one back, it follows the router again, beside your own.")));
    }
}
