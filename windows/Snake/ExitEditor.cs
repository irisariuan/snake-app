using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Automation;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Exits (SnakeKit/Exits.cs): their editor, where a policy goes in each
/// profile, and the profiles' table.
public static class ExitEditor
{
    /// Said until the settings go by exits: this computer's own do from the
    /// app's first start on. saved: what the helper said, null when saved;
    /// not in an editor, as the open policy would change below it.
    public static UIElement Note(AppModel model, Func<string?, Task>? saved)
    {
        if (model.Status?.Knows("exits") == false)
            return Ui.Note(Tr.T("The Snake that runs the policies is older and does not know exits. Until you update it, its policies go on as they are, and where they go cannot be changed here."));
        var note = Ui.Note(Tr.T("The policies still say themselves where they go. Snake can make exits of that, which policies share. Nothing changes its way."));
        if (saved is null) return Ui.Stack(8, note, Ui.Note(Tr.F($"You can do that on the {model.PageName(Tr.T("Exits"))}.")));
        var make = Ui.Button(Tr.T("Make exits"), null, () => { });
        make.Click += async (_, _) => await saved(await model.Save(c => c.UseExits = true));
        return Ui.Stack(8, note, make);
    }

    public static string Glyph(Exit e) => e.Kind switch
    {
        ExitKind.Block => Ui.Glyph.Blocked, ExitKind.Direct => Ui.Glyph.Globe, ExitKind.Router => Ui.Glyph.Network, _ => Ui.Glyph.Vpn,
    };

    /// An exit with where it leads and how many policies go through it.
    public static UIElement Label(AppModel model, Exit e)
    {
        var users = model.Config.PoliciesWithExit(e.Id).Count;
        return Ui.Lead(Ui.Icon(Glyph(e), 20), Ui.Label(e.Name, model.Config.Detail(e, model.Here), more: users switch
        {
            0 => Tr.T("Not used"), 1 => Tr.T("1 policy"), _ => Tr.F($"{users} policies"),
        }));
    }

    /// The editor, for a new exit (id null) or an existing one.
    public static async Task Edit(AppModel model, XamlRoot root, string? id)
    {
        var c = model.Config;
        var original = c.Exits.Find(x => x.Id == id);
        if (id is not null && original is null) return;
        var e = original?.Copy() ?? c.NewExit();
        var changed = id is null ? null : model.Watch(x => x.Exits.Find(y => y.Id == id));
        var goes = e.Kind is ExitKind.Tunnels or ExitKind.Router;

        var name = new TextBox { Header = Tr.T("Name"), Text = e.Name };
        var form = Ui.Stack(12, name, Ui.Heading(Tr.T("Goes through")));
        if (!goes) form.Children.Add(Ui.Note(c.Summary(e, model.Here)));

        var kind = new RadioButtons { MaxColumns = 2, SelectedIndex = -1 };
        AutomationProperties.SetName(kind, Tr.T("Goes through"));
        kind.Items.Add(model.Computer is null ? Tr.T("My tunnels") : Tr.T("Its tunnels"));
        kind.Items.Add(Tr.T("A router"));
        kind.SelectedIndex = e.Kind == ExitKind.Router ? 1 : 0;
        ExitKind Kind() => !goes ? e.Kind : kind.SelectedIndex == 1 ? ExitKind.Router : ExitKind.Tunnels;
        if (goes && (c.Routers.Count > 0 || e.Kind == ExitKind.Router)) form.Children.Add(kind);

        var router = new RouterPart(model, e);
        // What another device named and this one has not.
        var missing = Ui.Stack(8);
        var (first, readFirst) = Editors.UseFirst(model.Status, e.Selection);
        var knowsSelection = model.Status?.Knows("selection") ?? true;
        first.IsEnabled = knowsSelection;
        Action show = () => { };
        var (tunnels, readTunnels) = Editors.TunnelOrder(model, e.Tunnels, first, () => show());
        var firstNote = Ui.Note("");
        var tunnelsTitle = Ui.Heading("");
        var firstPart = Ui.Stack(12, first, knowsSelection ? firstNote : Editors.Older(false));
        var shares = SharePart.Of(model, root, original, readTunnels);
        var tunnelPart = Ui.Stack(12, tunnelsTitle, missing, tunnels, firstPart);
        if (shares is not null) tunnelPart.Children.Add(shares.View);
        var kill = new ToggleSwitch { Header = Tr.T("Kill switch"), IsOn = e.BlocksOtherwise };
        kill.OnContent = Tr.T("When nothing above works, the traffic is blocked.");
        kill.OffContent = Tr.T("When nothing above works, the traffic goes out without a tunnel.");
        var knowsCountry = model.Status?.Knows("country") ?? true;
        var countries = Countries.All(e.Country);
        var country = new ComboBox { Header = Tr.T("Must come out in"), HorizontalAlignment = HorizontalAlignment.Stretch, IsEnabled = knowsCountry };
        country.Items.Add(Tr.T("Any country"));
        foreach (var (_, called) in countries) country.Items.Add(called);
        country.SelectedIndex = countries.FindIndex(x => x.Code == e.Country) + 1;
        if (goes)
        {
            form.Children.Add(router.View);
            form.Children.Add(tunnelPart);
            form.Children.Add(kill);
            form.Children.Add(country);
            form.Children.Add(knowsCountry
                ? Ui.Note(Tr.T("A tunnel known to come out in another country is not used, and when none is left the kill switch decides. Snake asks ipinfo.io through each tunnel where it comes out; until the first answer the tunnel is used."))
                : Editors.Older(false));
        }

        void ShowMissing()
        {
            missing.Children.Clear();
            foreach (var m in e.Missing.Where(m => !(m.IsElsewhere && readTunnels().Count > 0)))
            {
                var text = m.Kind == Missing.Choice ? Tr.F($"This exit has no way that {model.Here} can use, so its traffic is blocked. Choose a tunnel or another way.")
                    : m.Kind == Missing.Router ? Tr.F($"{(m.Name ?? "").ControlsShown()}: a router not saved on {model.Here}")
                    : m.IsElsewhere ? Tr.F($"No tunnel of {model.Here} is chosen here. Your other devices may use their own. Until you choose one, the traffic is blocked.")
                    : Tr.F($"{(m.Name ?? "").ControlsShown()}: a tunnel not on {model.Here}");
                missing.Children.Add(Ui.Info(InfoBarSeverity.Warning, "", text, m.Kind != Missing.Tunnel || m.IsElsewhere ? null : Ui.Button(Tr.T("Remove"), null, () =>
                {
                    e.Missing.Remove(m);
                    show();
                })));
            }
            // It counts as a change that one was removed.
            missing.Tag = new Editors.Holds(() => string.Join(" ", e.Missing.Select(m => m.Name)));
        }
        void ShowParts()
        {
            var viaRouter = Kind() == ExitKind.Router;
            router.View.Visibility = Ui.Shown(viaRouter);
            tunnelPart.Visibility = Ui.Shown(!viaRouter || !router.Blocks);
            tunnelsTitle.Text = viaRouter ? Tr.T("Tunnels, when the router cannot be reached") : first.SelectedIndex == 0 ? Tr.T("Tunnels, in the order they are tried") : Tr.T("Tunnels");
            firstPart.Visibility = Ui.Shown(readTunnels().Count > 1);
            firstNote.Text = Editors.UseFirstNote(model.Status, readFirst());
            firstNote.Visibility = Ui.Shown(firstNote.Text.Length > 0);
            kill.IsEnabled = !(viaRouter && router.Blocks);
            // "Block" there is the same as the kill switch.
            if (!kill.IsEnabled) kill.IsOn = true;
            ShowMissing();
            shares?.Show();
        }
        kind.SelectionChanged += (_, _) => ShowParts();
        first.SelectionChanged += (_, _) => ShowParts();
        router.Changed += ShowParts;
        show = ShowParts;
        show();

        var (leak, readLeak) = Editors.LeakEditor(c, model.Status, e.Leak, chooses: true, (o, at) => c.StillBlockedForExit(o, e.Id, at));
        if (e.Kind != ExitKind.Block)
        {
            form.Children.Add(Ui.Heading(Tr.T("Leak protection")));
            form.Children.Add(leak);
        }
        form.Children.Add(Ui.Heading(Tr.T("Used by")));
        var users = original is null ? [] : c.PoliciesWithExit(original.Id);
        form.Children.Add(Ui.Note(users.Count == 0 ? Tr.T("No policy goes through it yet. Choose it in a policy.") : string.Join(", ", users.Select(p => p.Name))));

        var problem = Editors.Problem();
        form.Children.Insert(0, problem);
        var dialog = Editors.Dialog(root, id is null ? Tr.T("New exit") : Tr.T("Edit exit"), form, 640);
        Editors.OnSave(dialog, problem, () => Task.FromResult(Save()));
        Saved Save()
        {
            var called = name.Text.Trim();
            if (called.Length == 0) return Tr.T("Give the exit a name.");
            if (model.Config.ExitNameTaken(called, id)) return Tr.T("Another exit is already called that. Choose another name.");
            var x = e.Copy();
            (x.Name, x.Kind) = (called, Kind());
            if (goes)
            {
                (x.Tunnels, x.Selection, x.KillSwitch) = (readTunnels(), readFirst(), kill.IsOn);
                x.Country = country.SelectedIndex > 0 ? countries[country.SelectedIndex - 1].Code : null;
                router.Read(x);
                if (x.Kind == ExitKind.Router && string.IsNullOrEmpty(x.Router)) return Tr.T("Choose the router it goes through.");
                if (x.Kind == ExitKind.Tunnels && x.Tunnels.Count == 0 && x.Missing.TrueForAll(m => m.Kind == Missing.Router)) return Tr.T("Choose at least one tunnel.");
            }
            if (x.Kind != ExitKind.Block)
            {
                (x.Leak, var wrong) = readLeak();
                if (wrong is not null) return wrong + Tr.T(" (Leak protection)");
            }
            if (changed?.Invoke() is { } elsewhere) return elsewhere;
            var saving = model.Save(cfg =>
            {
                // A new one's id may have been taken meanwhile, by another app.
                if (id is null) x.Id = cfg.NewExit().Id;
                cfg.PutExit(x);
            });
            if (tunnelPart.Visibility == Visibility.Visible) shares?.Then(saving, called);
            return Saved.Behind(model, Tr.F($"Saving the exit “{called}”"), saving);
        }
        await Ui.InTurn(dialog);
    }

    /// Asks, and says what the policies of a deleted exit use from then on.
    /// Null: deleted, or cancelled; else what the helper said.
    public static async Task<string?> Delete(AppModel model, XamlRoot root, string id)
    {
        var c = model.Config;
        if (c.Exits.Find(e => e.Id == id) is not { } exit) return null;
        var users = c.PoliciesWithExit(id);
        var others = c.Exits.Where(e => e.Id != id && e.Kind != ExitKind.Direct).Select(e => (e.Id, e.Name)).Prepend((Id: Exit.BlockId, Name: Tr.T("Block"))).ToList();
        var instead = Combo(others.Select(x => x.Name));
        instead.Header = Tr.T("Its policies then go to");
        instead.SelectedIndex = 0;
        var d = new ContentDialog
        {
            XamlRoot = root, Title = Tr.F($"Delete the exit “{exit.Name}”?"), PrimaryButtonText = Tr.T("Delete"), CloseButtonText = Tr.T("Cancel"), DefaultButton = ContentDialogButton.Close,
            Content = users.Count == 0 ? Ui.Text(Tr.T("No policy uses it. Its tunnels stay."))
                : Ui.Stack(12, Ui.Text(Tr.F($"{string.Join(", ", users.Select(p => $"“{p.Name}”"))} go through it. Its tunnels stay.")), instead),
        };
        if (await Ui.InTurn(d) != ContentDialogResult.Primary) return null;
        return await model.Save(cfg => cfg.RemoveExit(id, others[Math.Max(0, instead.SelectedIndex)].Id));
    }

    private static ComboBox Combo(IEnumerable<string> names)
    {
        var box = new ComboBox { HorizontalAlignment = HorizontalAlignment.Stretch };
        foreach (var n in names) box.Items.Add(n);
        return box;
    }

    /// Something is saved, but the helper refused to share it: the editor of
    /// it is closed, and what was typed there stays. why null: it is shared.
    public static async Task NotShared(XamlRoot root, string name, string? why)
    {
        if (why is not null) await Ui.Tell(root, Tr.T("That did not work"), Tr.F($"“{name}” is saved, but it is not shared as you chose.") + " " + why);
    }

    /// Which tunnels of an exit the person's devices share (SnakeKit/SyncTunnels.cs).
    private sealed class SharePart
    {
        public StackPanel View { get; }
        private readonly AppModel model;
        private readonly XamlRoot root;
        private readonly Exit exit;
        private readonly Func<List<string>> tunnels;
        private readonly RadioButtons which = new() { Header = Tr.T("Tunnels to sync"), MaxColumns = 3 };
        private readonly TextBlock says = Ui.Note(""), names = Ui.Note(""), why = Ui.Note("");
        private readonly ToggleSwitch saves = new() { Header = Tr.T("Save these tunnels for all devices too?"), OnContent = Tr.T("Save for All"), OffContent = Tr.T("Keep Only on This Device") };
        private readonly StackPanel asks;
        private readonly string before;
        /// The tunnels that the question names: a yes counts for no other.
        private List<string> asked = [];
        private static readonly string[] words = [SyncTunnels.ShareOwn, SyncTunnels.ShareSaved, SyncTunnels.ShareAll];

        /// null: there is nothing to choose. The exit as it is saved.
        public static SharePart? Of(AppModel model, XamlRoot root, Exit? exit, Func<List<string>> tunnels) =>
            exit is null || model.Syncing is null || exit.Uid().Length == 0 || exit.OnlyHere() ? null : new(model, root, exit, tunnels);

        private SharePart(AppModel model, XamlRoot root, Exit exit, Func<List<string>> tunnels)
        {
            (this.model, this.root, this.exit, this.tunnels) = (model, root, exit, tunnels);
            foreach (var word in new[] { Tr.T("None"), Tr.T("Saved tunnels"), Tr.T("All tunnels") }) which.Items.Add(word);
            before = model.Syncing!.Tunnels.ShareOf(exit);
            which.SelectedIndex = Array.IndexOf(words, before);
            which.SelectionChanged += (_, _) => Show();
            asks = Ui.Stack(8, saves, names, why);
            View = Ui.Stack(8, which, says, asks);
        }

        private string Chosen => which.SelectedIndex >= 0 ? words[which.SelectedIndex] : before;
        private List<string> ToAsk => model.Syncing?.Tunnels.ToAsk(exit, tunnels(), Chosen, model.Config) ?? [];

        public void Show()
        {
            says.Text = Chosen switch
            {
                SyncTunnels.ShareOwn => Tr.T("Each device chooses its own tunnels here, and the rest of the exit is synced. When you choose another option, your other devices take over the tunnels of this device that it covers."),
                SyncTunnels.ShareAll => Tr.T("Your devices have the same list of tunnels here. One that you remove from this exit is removed on every device. A device that lacks a tunnel shows it on its Sync page."),
                _ => Tr.T("Your devices use the same tunnels here, of those saved for all devices. A tunnel that is only on one device stays there, and the others do not see it. When you choose \u201cAll tunnels\u201d, your other devices take over the list of this device."),
            };
            var ask = ToAsk;
            var others = Chosen == SyncTunnels.ShareAll ? (model.Syncing?.Tunnels.OnlyHere(tunnels(), model.Config) ?? []).Except(ask).ToList() : [];
            if (others.Count > 0) says.Text += "\n\n" + Tr.F($"Only on this device: {Names(others)}");
            asks.Visibility = Ui.Shown(ask.Count > 0);
            if (!asked.SequenceEqual(ask)) saves.IsOn = false;
            (asked, names.Text) = (ask, Names(ask));
            why.Text = model.Syncing?.Tunnels.On == true
                ? Tr.T("They are only on this device. Saved, your other devices can get them with their keys, user names and passwords. Otherwise your other devices see only their names.")
                : Tr.T("They are only on this device. Saved, your other devices can get them with their keys, user names and passwords, and this device gets the tunnels that are saved for all devices. Otherwise your other devices see only their names.");
        }

        private string Names(List<string> ids) => string.Join(", ", ids.Select(t => model.Config.TunnelLabel(t).ControlsShown()));

        /// Shares them once the exit is saved.
        public async void Then(Task<string?> saving, string name)
        {
            var (share, save) = (Chosen, saves.IsOn ? asked : []);
            if (await saving is not null || model.Syncing is null || (share == before && save.Count == 0)) return;
            await NotShared(root, name, await model.SetTunnelShare(exit.Uid(), share, save));
        }
    }

    /// The saved router an exit goes through, and what it follows there.
    private sealed class RouterPart
    {
        public StackPanel View { get; } = Ui.Stack(12);
        public event Action? Changed;
        public bool Blocks => otherwise.SelectedIndex == 1;

        private readonly AppModel model;
        private readonly ComboBox router, follows, picks;
        private readonly RadioButtons otherwise = new() { Header = Tr.T("When that router cannot be reached"), MaxColumns = 2 };
        private readonly TextBlock away = Ui.Note(Tr.T("Away from its network it cannot be reached: no tunnel to it is chosen yet. Choose one in the router’s settings."));
        private readonly TextBlock nothing = Ui.Note(""), unusable = Ui.Note("");
        private string key, policy, tunnel;
        private List<string> names = [];
        private List<(string Id, string Name)> tunnels = [];
        private bool filling;

        public RouterPart(AppModel model, Exit e)
        {
            this.model = model;
            (key, policy, tunnel) = (e.Router ?? "", e.RouterPolicy ?? "", e.RouterTunnel ?? "");
            var routers = model.Config.Routers;
            router = Combo(routers.Select(r => r.Shown));
            (router.Header, router.PlaceholderText) = (Tr.T("Router"), key.Length > 0 ? Tr.T("Its router is not saved here.") : Tr.T("Choose a router"));
            router.SelectedIndex = routers.FindIndex(r => r.Key == key);
            follows = Combo([]);
            follows.Header = Tr.T("There, it follows");
            picks = Combo([]);
            picks.Header = Tr.T("Tunnel");
            otherwise.Items.Add(model.Computer is null ? Tr.T("Use my tunnels") : Tr.T("Use its tunnels"));
            otherwise.Items.Add(Tr.T("Block"));
            otherwise.SelectedIndex = e.BlocksWithoutRouter ? 1 : 0;
            foreach (var x in new UIElement[]
            {
                router, Ui.Note(Tr.T("On the router’s network the traffic is handed to it. Elsewhere it goes there through the tunnel to the router.")), away, follows, nothing, picks, unusable, otherwise,
            }) View.Children.Add(x);
            router.SelectionChanged += (_, _) =>
            {
                if (router.SelectedIndex < 0) return;
                (key, policy, tunnel) = (routers[router.SelectedIndex].Key, "", "");
                Fill();
            };
            follows.SelectionChanged += (_, _) =>
            {
                if (filling || follows.SelectedIndex < 0) return;
                (policy, tunnel) = (follows.SelectedIndex > 0 ? names[follows.SelectedIndex - 1] : "", "");
                // Not the box that is telling: it keeps its list.
                FillPicks();
            };
            picks.SelectionChanged += (_, _) =>
            {
                if (filling || picks.SelectedIndex < 0) return;
                tunnel = tunnels[picks.SelectedIndex].Id;
                Explain();
            };
            otherwise.SelectionChanged += (_, _) => Changed?.Invoke();
            Fill();
        }

        private RouterPolicy? Live => model.Status?.Home is { State: HomeStatus.Home } home && home.Key == key ? home.Policies.FirstOrDefault(p => p.Name == policy) : null;

        private void Fill()
        {
            filling = true;
            var r = model.Config.Routers.Find(x => x.Key == key);
            var known = r is null ? null : model.Status is null ? r.Offered : model.Status.Offered(key, r)?.ToList();
            names = [.. (known ?? []).Append(policy).Where(n => n.Length > 0).Distinct()];
            follows.Items.Clear();
            follows.Items.Add(Tr.T("The router’s own rules"));
            foreach (var n in names) follows.Items.Add(n);
            follows.SelectedIndex = names.IndexOf(policy) + 1;
            filling = false;
            away.Visibility = Ui.Shown(r is not null && string.IsNullOrEmpty(r.Tunnel));
            follows.Visibility = Ui.Shown(r is not null);
            nothing.Text = known is not null
                ? Tr.T("The router offers no policy yet. On the router's Snake page, edit a policy and turn on \"Offer to the Snake App on devices\".")
                : Tr.F($"This router's policies show here once {model.Here} has been on its network with Snake on, or has reached it through the tunnel to it.");
            nothing.Visibility = Ui.Shown(r is not null && names.Count == 0);
            FillPicks();
        }

        /// The tunnels of the router's policy, when it lets devices pick.
        private void FillPicks()
        {
            filling = true;
            tunnels = [("", Tr.T("Automatic")), .. (Live?.Choices ?? []).Select(x => (x.Tunnel, x.Label))];
            if (tunnel.Length > 0 && !tunnels.Exists(x => x.Id == tunnel)) tunnels.Add((tunnel, TunnelType.RouterLabel(tunnel, null)));
            picks.Items.Clear();
            foreach (var (_, n) in tunnels) picks.Items.Add(n);
            picks.SelectedIndex = tunnels.FindIndex(x => x.Id == tunnel);
            filling = false;
            picks.Visibility = Ui.Shown(policy.Length > 0 && tunnels.Count > 1);
            Explain();
        }

        /// Says when the router does not use the picked tunnel (known on its network).
        private void Explain()
        {
            var pick = Live?.Choices.FirstOrDefault(x => x.Tunnel == tunnel);
            unusable.Text = tunnel.Length == 0 || Live is null || pick?.Usable == true ? ""
                : pick is null ? Tr.T("The router does not offer this tunnel any more. Its policy chooses the tunnel.")
                : Tr.T("This tunnel cannot be used now. The router's policy chooses another one until it works again.");
            unusable.Visibility = Ui.Shown(unusable.Text.Length > 0);
        }

        public void Read(Exit e)
        {
            static string? Set(string s) => s.Length > 0 ? s : null;
            if ((e.Router ?? "") != key) e.Missing.RemoveAll(m => m.Kind == Missing.Router);
            (e.Router, e.RouterPolicy, e.RouterTunnel, e.Fallback) = (Set(key), Set(policy), Set(tunnel), Blocks ? Words.FallbackBlock : null);
        }
    }

    // Where a policy goes

    private const string Off = "off";

    /// What can be chosen for a policy in one profile; only on and off when it
    /// has no exit of the person's. keep: ids that are chosen somewhere now.
    private static List<(string Id, string Name)> Ways(ClientConfig c, Policy p, params string[] keep)
    {
        List<(string, string)> all = [(Off, Tr.T("Off"))];
        if (p.From is not null || c.UseExits != true) return [.. all, ("", Tr.T("On"))];
        foreach (var id in keep.Distinct().Where(id => id.Length > 0 && c.ExitOf(id) is null)) all.Add((id, Tr.T("An exit that is gone")));
        all.AddRange(c.ExitChoices(""));
        if (keep.Contains("")) all.Add(("", Tr.T("On")));
        return all;
    }

    private static string NameOf(Profile p) => p.Name.Length > 0 ? p.Name : Tr.F($"Profile {p.Id}");

    /// In a policy's editor: the exit it has, in each profile. It writes to p
    /// and way as the person chooses.
    public static StackPanel GoesTo(AppModel model, Policy p, PolicyExits way)
    {
        var c = model.Config;
        var view = Ui.Stack(12, Ui.Heading(Tr.T("Goes to")));
        var chooses = c.UseExits == true;
        var filling = false;
        Action show = () => { };
        if (!chooses) view.Children.Add(Note(model, null));
        else
        {
            var one = way.Single(p);
            var choices = c.ExitChoices(one);
            var all = Combo(choices.Select(x => x.Name));
            AutomationProperties.SetName(all, Tr.T("Goes to"));
            var leads = Ui.Note("");
            all.SelectionChanged += (_, _) =>
            {
                if (filling || all.SelectedIndex < 0) return;
                way.ChooseAll(choices[all.SelectedIndex].Id, p);
                show();
            };
            show += () =>
            {
                var now = way.Single(p);
                all.PlaceholderText = string.IsNullOrEmpty(p.Exit) ? Tr.T("Choose…") : Tr.T("Depends on the profile");
                all.SelectedIndex = choices.FindIndex(x => x.Id == now);
                leads.Text = c.ExitOf(now) is { } e ? c.Detail(e, model.Here) : "";
                leads.Visibility = Ui.Shown(leads.Text.Length > 0);
            };
            view.Children.Add(all);
            view.Children.Add(leads);
            view.Children.Add(Ui.Note(Tr.F($"An exit is a way out that policies share: tunnels or a router, with a kill switch and protection against leaks. Change exits on the {model.PageName(Tr.T("Exits"))}.")));
        }
        if (c.Profiles.Count > 0)
        {
            view.Children.Add(Ui.Heading(Tr.T("In each profile")));
            var options = Ways(c, p, [p.Exit ?? "", .. way.Other.Values]);
            foreach (var profile in c.Profiles.Append(null))
            {
                int? id = profile?.Id;
                var title = profile is null ? Tr.T("When no profile runs") : NameOf(profile);
                var box = Combo(options.Select(x => x.Name));
                (box.Width, box.PlaceholderText) = (260, Tr.T("Choose…"));
                AutomationProperties.SetName(box, title);
                box.SelectionChanged += (_, _) =>
                {
                    if (filling || box.SelectedIndex < 0) return;
                    var want = options[box.SelectedIndex].Id;
                    if (want == Off) way.Switch(false, p, id);
                    else if (want.Length == 0) way.Switch(true, p, id);
                    else way.Choose(want, p, id);
                    show();
                };
                show += () =>
                {
                    var now = !way.IsOn(p, id) ? Off : chooses ? way.Exit(p, id) : "";
                    box.SelectedIndex = options.FindIndex(x => x.Id == now);
                };
                view.Children.Add(Ui.Row(new TextBlock { Text = title, TextWrapping = TextWrapping.Wrap, VerticalAlignment = VerticalAlignment.Center }, box));
            }
            view.Children.Add(Ui.Note(Tr.T("Switching the profile switches this too: a policy can be off in one and go elsewhere in another.")));
        }
        var parts = show;
        show = () =>
        {
            filling = true;
            parts();
            filling = false;
        };
        show();
        return view;
    }

    /// Off or an exit, for one policy in one profile (null: while none
    /// runs). set: null is off, "" on, as it was.
    public static ComboBox WayPick(ClientConfig c, Policy p, Profile? profile, string label, Action<string?> set)
    {
        var on = profile?.Policies.Contains(p.Id) ?? p.Enabled;
        var exit = profile?.Exits?.GetValueOrDefault(p.Id) is { Length: > 0 } other ? other : p.Exit ?? "";
        var options = Ways(c, p, exit);
        var now = !on ? Off : p.From is not null || c.UseExits != true ? "" : exit;
        var box = Combo(options.Select(x => x.Name));
        (box.PlaceholderText, box.SelectedIndex) = (Tr.T("Choose…"), options.FindIndex(x => x.Id == now));
        AutomationProperties.SetName(box, label);
        box.SelectionChanged += (_, _) =>
        {
            if (box.SelectedIndex >= 0 && options[box.SelectedIndex].Id is var want) set(want == Off ? null : want);
        };
        return box;
    }

    /// Policies down, profiles across: what each does where.
    public static UIElement Table(ClientConfig c, int? running, Func<Policy, int?, string?, Task> set)
    {
        var grid = new Grid { ColumnSpacing = 8, RowSpacing = 8 };
        void Put(FrameworkElement e, int row, int column)
        {
            Grid.SetRow(e, row);
            Grid.SetColumn(e, column);
            grid.Children.Add(e);
        }
        var columns = c.Profiles.Append(null).ToList();
        grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(160) });
        foreach (var _ in columns) grid.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(190) });
        foreach (var _ in c.Policies.Prepend(null)) grid.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
        Put(Ui.Note(Tr.T("Policy")), 0, 0);
        for (var i = 0; i < columns.Count; i++)
        {
            var title = columns[i] is { } profile ? NameOf(profile) : Tr.T("No profile");
            Put(Ui.Note(title + (columns[i] is { } it && it.Id == running ? "  ·  " + Tr.T("Running") : "")), 0, i + 1);
            for (var row = 0; row < c.Policies.Count; row++)
            {
                var (p, id) = (c.Policies[row], columns[i]?.Id);
                var name = p.Name.Length > 0 ? p.Name : Tr.F($"Policy {p.Id}");
                if (i == 0) Put(new TextBlock { Text = name, TextTrimming = TextTrimming.CharacterEllipsis, VerticalAlignment = VerticalAlignment.Center }, row + 1, 0);
                Put(WayPick(c, p, columns[i], Tr.F($"{name} in {title}"), way => _ = set(p, id, way)), row + 1, i + 1);
            }
        }
        return new ScrollViewer
        {
            Content = grid, HorizontalScrollMode = ScrollMode.Auto, HorizontalScrollBarVisibility = ScrollBarVisibility.Auto,
            VerticalScrollMode = ScrollMode.Disabled, VerticalScrollBarVisibility = ScrollBarVisibility.Disabled, Padding = new Thickness(0, 0, 0, 12),
        };
    }
}
