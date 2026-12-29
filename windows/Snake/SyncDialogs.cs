using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// The dialogs of the Sync page: pairing with a home device, on both sides,
/// and handing the key on from one device to another. Their icons are always
/// entered, never compared, so the steps are fewer than those of
/// PairingDialog and ServerDialogs.Pair.
public static class SyncDialogs
{
    private enum Step { Choose, Connecting, Icons, Checking }

    /// Finds a home device and pairs with it.
    public static Task Pair(AppModel model, XamlRoot root) => Join(model, root, key: false);

    /// Takes the key from the device that waits to hand it over.
    public static Task TakeKey(AppModel model, XamlRoot root) => Join(model, root, key: true);

    private static async Task Join(AppModel model, XamlRoot root, bool key)
    {
        var step = Step.Choose;
        PairJoin? join = null;
        var entry = PairEntry.OfServer();
        List<PairServer> nearby = [];
        var looking = false;
        string? complaint = null;
        // The current one; what an older one still brings is told no, so
        // the other side is not left waiting.
        var attempt = 0;
        var closed = false;
        using var closing = new CancellationTokenSource();

        var name = new TextBox { Header = Tr.T("This device's name"), Text = model.DeviceName };
        var address = new TextBox { Header = Tr.T("Address"), PlaceholderText = "192.168.1.20", IsSpellCheckEnabled = false };
        var body = new StackPanel { Spacing = 12 };
        var dialog = Editors.Dialog(root, key ? Tr.T("Take the key") : Tr.T("Pair with a home device"), body);
        IconPad pad = null!;
        pad = new(n =>
        {
            entry.Add(n);
            Entered();
        }, c =>
        {
            entry.Color = c;
            Entered();
        });

        void Show()
        {
            body.Children.Clear();
            if (complaint is not null) body.Children.Add(Ui.Info(InfoBarSeverity.Error, "", complaint));
            // While checking, the other side may have let this one in already.
            dialog.CloseButtonText = step == Step.Checking ? "" : Tr.T("Cancel");
            dialog.PrimaryButtonText = dialog.SecondaryButtonText = "";
            dialog.IsPrimaryButtonEnabled = dialog.IsSecondaryButtonEnabled = true;
            switch (step)
            {
                case Step.Choose when key:
                    dialog.PrimaryButtonText = Tr.T("Try again");
                    break;
                case Step.Choose:
                    body.Children.Add(Ui.Heading(Tr.T("Home devices waiting nearby")));
                    if (nearby.Count == 0) body.Children.Add(looking ? Busy(Tr.T("Looking on this network…")) : Ui.Note(Tr.T("No home device is waiting on this network.")));
                    foreach (var home in nearby)
                    {
                        var where = home.Addr;
                        body.Children.Add(Ui.Card(Ui.Row(Ui.Label(home.Name.ControlsShown(), where), Ui.Button(Tr.T("Pair"), null, () => Connect(where), accent: true))));
                    }
                    var again = Ui.Button(Tr.T("Look again"), Ui.Glyph.Refresh, () => _ = Look());
                    again.IsEnabled = !looking;
                    body.Children.Add(again);
                    body.Children.Add(Ui.Note(Tr.T("On the home device, first let devices sync through it in Snake, and pair a device there. Both must be on the same network.")));
                    body.Children.Add(Ui.Heading(Tr.T("Or enter its address")));
                    body.Children.Add(address);
                    body.Children.Add(Ui.Button(Tr.T("Connect"), null, () =>
                    {
                        if (Snakey.SyncTarget(address.Text) is { } where)
                        {
                            Connect(where);
                            return;
                        }
                        complaint = Tr.T("Enter an address.");
                        Show();
                    }));
                    body.Children.Add(Ui.Heading(Tr.T("Name")));
                    body.Children.Add(name);
                    body.Children.Add(Ui.Note(Tr.T("The home device lists this device under it.")));
                    break;
                case Step.Connecting:
                    body.Children.Add(Busy(Tr.T("Connecting…")));
                    break;
                default:
                    body.Children.Add(Ui.Note(key
                        ? Tr.T("Enter the icons that your other device shows, each with its color, in the same order. Wrong ones end this, and new icons are needed.")
                        : Tr.T("Enter the icons that the home device shows, each with its color, in the same order. Wrong ones end this, and new icons are needed.")));
                    body.Children.Add(pad.Slots);
                    if (step == Step.Checking) body.Children.Add(Busy(Tr.T("Checking…")));
                    else
                    {
                        body.Children.Add(pad.Colors);
                        body.Children.Add(pad.Keys);
                        dialog.PrimaryButtonText = key ? Tr.T("Take the key") : Tr.T("Pair");
                        dialog.SecondaryButtonText = Tr.T("Undo");
                        dialog.DefaultButton = ContentDialogButton.Primary;
                    }
                    Entered();
                    break;
            }
        }

        // Another icon entered, or one taken back.
        void Entered()
        {
            pad.Show(entry);
            if (step != Step.Icons) return;
            dialog.IsPrimaryButtonEnabled = entry.IsFull;
            dialog.IsSecondaryButtonEnabled = entry.Picks.Count > 0;
        }

        async Task Look()
        {
            (looking, complaint) = (true, null);
            Show();
            try { nearby = await model.Helper.SyncNearbyAsync(closing.Token); }
            catch (Exception e)
            {
                if (step == Step.Choose) complaint = Format.Sentence(e.Message).ControlsShown();
            }
            looking = false;
            if (step == Step.Choose && !closed) Show();
        }

        void Failed(string why)
        {
            step = Step.Choose;
            // It can hold words of the home device, or a policy's name from another one.
            complaint = (key ? Tr.T("The key was not handed over. ") : Tr.T("Not paired. ")) + Format.Sentence(why).ControlsShown();
            Show();
        }

        void Connect(string where)
        {
            if (name.Text.Trim() is not { Length: > 0 } who)
            {
                complaint = Tr.T("Give this computer a name.");
                Show();
                return;
            }
            // At once: the dialog moves on; it comes back with a message if this fails.
            (complaint, step) = (null, Step.Connecting);
            Show();
            _ = Begin(where, who, ++attempt);
        }

        async Task Begin(string where, string who, int mine)
        {
            try
            {
                var j = await (key ? model.Helper.TakeSyncKeyAsync(who, closing.Token) : model.Helper.SyncPairAsync(where, who, closing.Token));
                if (closed || mine != attempt)
                {
                    // Nobody looks at it any more.
                    Decline(j);
                    return;
                }
                (join, entry, step) = (j, PairEntry.OfServer(), Step.Icons);
                Show();
            }
            catch (Exception e)
            {
                if (!closed && mine == attempt) Failed(e.Message);
            }
        }

        Task<SyncView> Tell(PairJoin j, PairAnswer answer) => key ? model.Helper.TakeSyncKeyAnswerAsync(j.Id, answer) : model.Helper.SyncPairAnswerAsync(j.Id, answer);

        // Tells the other side no: nothing is shared.
        async void Decline(PairJoin j)
        {
            try { await Tell(j, PairAnswer.Stop); }
            catch (Exception) { }
        }

        async Task Send(PairJoin j)
        {
            try
            {
                var made = await Tell(j, PairAnswer.Entered(entry.Picks));
                if (made.Error is { Length: > 0 } why)
                {
                    Failed(why);
                    return;
                }
                model.TookSync(made);
                step = Step.Choose;
                dialog.Hide();
            }
            // Wrong icons end it: a new pairing has new ones.
            catch (Exception e) { Failed(e.Message); }
        }

        dialog.PrimaryButtonClick += (sender, args) =>
        {
            // The dialog stays open: it shows the next step.
            args.Cancel = true;
            if (step == Step.Choose) Connect("");
            else if (step == Step.Icons && entry.IsFull)
            {
                step = Step.Checking;
                Show();
                _ = Send(join!);
            }
        };
        dialog.SecondaryButtonClick += (_, args) =>
        {
            args.Cancel = true;
            if (step != Step.Icons) return;
            entry.Undo();
            Entered();
        };
        // Esc while the answer is on its way: stay until it lands.
        dialog.Closing += (_, args) => args.Cancel |= step == Step.Checking;
        dialog.Closed += (_, _) =>
        {
            closed = true;
            closing.Cancel();
            if (step == Step.Icons) Decline(join!);
        };

        if (key) Connect("");
        else _ = Look();
        await Ui.InTurn(dialog);
    }

    /// Shows the icons to enter on the device that gets this computer's key.
    public static Task GiveKey(AppModel model, XamlRoot root) => Wait(model, root, Tr.T("Add a device"), Tr.T("The key was not handed over. "),
        model.StartGivingKey, () => model.Helper.GiveSyncKeyStatusAsync(),
        (body, p) =>
        {
            body.Children.Add(Ui.Note(Tr.T("With their colors, in this order. Only a device with the right icons gets the key. With it, that device can read and change your policies, and read the tunnels that are saved for all devices, so enter them only on a device of yours.")));
            body.Children.Add(Busy(Tr.T("Waiting for the other device…")));
            body.Children.Add(Ui.Note(Tr.T("There, open Sync. If it is not paired with the home device yet, do that first. Then it offers to enter these icons.")));
        },
        device => Tr.F($"\u201c{device}\u201d has the key now and syncs your policies."));

    /// Shows the icons to enter on a device that is to sync through this computer.
    public static async Task PairHere(AppModel model, XamlRoot root)
    {
        await Wait(model, root, Tr.T("Pair a device"), Tr.T("Not paired. "),
            model.StartSyncHomePairing, () => model.Helper.SyncHomePairStatusAsync(),
            (body, p) =>
            {
                body.Children.Add(Ui.Note(Tr.T("With their colors, in this order. Only a device with the right icons is added; wrong ones end the wait, and new icons are needed.")));
                var says = Ui.Stack(10, Busy(Tr.T("Waiting for a device…")), Ui.Text(Tr.T("On the other device, open Sync in Snake and pair with a home device. Both must be on the same network.")));
                if (p.Nearby) says.Children.Add(Ui.Note(Tr.F($"On this network it finds {model.Here} by itself. A phone can scan the code too.")));
                body.Children.Add(string.IsNullOrEmpty(p.Qr) ? says : Ui.Lead(ServerDialogs.QrCode(p.Qr, Tr.F($"QR code with the address of {model.Here}")), says));
                if (p.Addresses.Count == 0) return;
                body.Children.Add(Ui.Heading(Tr.T("Or enter this address there")));
                foreach (var a in p.Addresses) body.Children.Add(new TextBlock { Text = a, IsTextSelectionEnabled = true });
            },
            device => Tr.F($"\u201c{device}\u201d can sync through this computer now. It still needs the key from a device that syncs already, unless it is the first one."));
        await model.RefreshSyncHome();
    }

    /// Shows icons that another device has to enter, until it did. waits
    /// draws what is below them, and done says how it ended.
    private static async Task Wait(AppModel model, XamlRoot root, string title, string failed,
        Func<Task<ServerPairing>> start, Func<Task<ServerPairing>> look, Action<StackPanel, ServerPairing> waits, Func<string, string> done)
    {
        ServerPairing? pairing = null;
        string? complaint = null, drawn = null;
        var closed = false;
        // Which wait is the current one (Try again starts another).
        var round = 0;
        var body = new StackPanel { Spacing = 12 };
        var dialog = Editors.Dialog(root, title, body);

        void Show()
        {
            // The helper is asked every second: only a change is drawn.
            var now = Json.Write(new { pairing, complaint });
            if (now == drawn) return;
            drawn = now;
            body.Children.Clear();
            dialog.PrimaryButtonText = complaint is null ? "" : Tr.T("Try again");
            dialog.CloseButtonText = Tr.T("Cancel");
            if (complaint is not null) body.Children.Add(Ui.Info(InfoBarSeverity.Error, "", complaint));
            else if (pairing is null) body.Children.Add(Busy(Tr.T("Getting ready…")));
            else if (pairing.State == ServerPairing.Done)
            {
                dialog.CloseButtonText = Tr.T("Done");
                var device = pairing.Device is { Length: > 0 } d ? d.ControlsShown() : Tr.T("The device");
                body.Children.Add(Ui.Info(InfoBarSeverity.Success, "", done(device)));
            }
            else
            {
                body.Children.Add(Ui.Heading(Tr.T("Enter these icons on the other device")));
                body.Children.Add(PairingDialog.IconRow(pairing.Enter, finding: true));
                waits(body, pairing);
            }
        }

        void Stop(string why)
        {
            complaint ??= failed + Format.Sentence(why).ControlsShown();
            Show();
        }

        // Starts waiting and follows it until it is over or the dialog
        // closes; then the helper stops waiting too.
        async Task Follow(int mine)
        {
            bool Going() => !closed && mine == round && complaint is null;
            ServerPairing first;
            try { first = await start(); }
            catch (Exception e)
            {
                if (Going()) Stop(e.Message);
                return;
            }
            var p = first;
            while (Going())
            {
                if (p.Id != first.Id) Stop(Tr.T("pairing was started somewhere else"));
                else if (p.IsOver && p.State != ServerPairing.Done) Stop(p.Error ?? Tr.T("pairing was stopped"));
                else
                {
                    pairing = p;
                    Show();
                }
                if (p.IsOver || p.Id != first.Id)
                {
                    model.PairingOver();
                    return;
                }
                await Task.Delay(1000);
                if (!Going()) return;
                try { p = await look(); }
                catch (Exception e)
                {
                    if (!Going()) return;
                    Stop(e.Message);
                    await model.StopPairing();
                }
            }
        }

        void Start()
        {
            (pairing, complaint) = (null, null);
            Show();
            _ = Follow(++round);
        }

        dialog.PrimaryButtonClick += (_, args) =>
        {
            args.Cancel = true;
            if (complaint is not null) Start();
        };
        dialog.Closed += (_, _) =>
        {
            closed = true;
            _ = model.StopPairing();
        };
        Start();
        await Ui.InTurn(dialog);
    }

    /// Where the home device is now.
    public static async Task Move(AppModel model, XamlRoot root)
    {
        if (model.Sync is not { Home.Length: > 0 } v) return;
        var home = v.Home.ControlsShown();
        var problem = Editors.Problem();
        var addr = new TextBox { Header = Tr.F($"Address of \u201c{home}\u201d"), Text = v.Addr, PlaceholderText = "192.168.1.20", IsSpellCheckEnabled = false };
        var dialog = Editors.Dialog(root, Tr.T("Home device"), Ui.Stack(12, problem, addr));
        dialog.PrimaryButtonText = Tr.T("Use this address");
        Editors.OnSave(dialog, problem, () => Task.FromResult<Saved>(addr.Text.Trim() is { Length: > 0 } to
            ? Saved.Behind(model, Tr.F($"Changing the address of \u201c{home}\u201d"), model.MoveSync(to))
            : Tr.T("Enter an address.")));
        await Ui.InTurn(dialog);
    }

    /// What to do with something that the other devices have too, or have
    /// otherwise. Gives back one of SyncAsk's answers, null: leave it as it was.
    public static Task<string?> AskAbout(XamlRoot root, SyncItem item, SyncAsk ask, Func<bool> still)
    {
        var name = item.Shown;
        switch (ask.Asks)
        {
            case SyncAsk.AsksKeep:
                var says = Tr.T("Your other devices have it too. They can keep their version and go on sharing it, and what you change here stays here.");
                return ask.UsedBy.Count == 0
                    ? Choose(root, Tr.F($"Keep \u201c{name}\u201d only on this device?"), says, still, (Tr.T("Keep It There Too"), SyncAsk.Keep), (Tr.T("Remove It There"), SyncAsk.Remove))
                    : Choose(root, Tr.F($"Keep \u201c{name}\u201d only on this device?"), says + "\n\n" + Tr.F($"It cannot be removed there: {Names(ask.UsedBy)} use it."), still, (Tr.T("Keep It There Too"), SyncAsk.Keep));
            case SyncAsk.AsksWhich:
                List<(string, string)> which = [(Tr.T("Use This Device\u2019s Everywhere"), SyncAsk.Share), (Tr.T("Use the One of the Others"), SyncAsk.Take)];
                if (ask.Both) which.Add((Tr.T("Keep Both"), SyncAsk.KeepBoth));
                return Choose(root, Tr.F($"Which \u201c{name}\u201d should all devices have?"),
                    Tr.T("It is not the same here and on your other devices. If you use theirs, what you changed here is lost.") + (ask.Alone.Count == 0 ? "" : "\n\n" + Tr.F($"Only this device has {Names(ask.Alone)}. That stays so.")),
                    still, [.. which]);
            default:
                return Choose(root, Tr.F($"Sync all that is in \u201c{name}\u201d too?"), Tr.F($"Only this device has {Names(ask.Alone)}."), still, (Tr.T("Sync Them Too"), SyncAsk.ShareAll), (Tr.T("Keep Them Only Here"), SyncAsk.Share));
        }
    }

    private static string Names(List<string> all) => string.Join(", ", all.Take(10).Select(n => "\u201c" + n.ControlsShown() + "\u201d")) + (all.Count > 10 ? "\u2026" : "");

    /// A question with answers, each a button. Gives back the answer, null:
    /// cancelled, or no longer asked when its turn came (still).
    public static async Task<string?> Choose(XamlRoot root, string title, string text, Func<bool> still, params (string Label, string Answer)[] answers)
    {
        string? chosen = null;
        var body = Ui.Stack(12, Ui.Text(text));
        var dialog = Editors.Dialog(root, title, body, 440);
        (dialog.PrimaryButtonText, dialog.DefaultButton) = ("", ContentDialogButton.Close);
        foreach (var (label, answer) in answers)
        {
            var b = Ui.Button(label, null, () =>
            {
                chosen = answer;
                dialog.Hide();
            });
            b.HorizontalAlignment = HorizontalAlignment.Stretch;
            body.Children.Add(b);
        }
        await Ui.InTurn(dialog, still);
        return chosen;
    }

    private static StackPanel Busy(string text) => Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(text));
}
