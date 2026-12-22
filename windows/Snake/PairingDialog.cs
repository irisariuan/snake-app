using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Makes a snakey tunnel by pairing with a server that waits for a device,
/// as on the Mac: find it (servers waiting on this network, or its
/// address), enter the 7 icons on the server's screen.
/// Every press moves the dialog on at once; it comes back with a message
/// when something fails.
public static class PairingDialog
{
    /// Icons: the person enters them, or compares them (PairJoin.Enter).
    private enum Step { Choose, Connecting, Icons, Confirming }

    /// Shows the dialog. otherWay: the person asked for the invite instead.
    /// connectAtOnce: connect to this address at once (pictures in CI).
    /// toManage: pair with a computer to manage it, instead of a server
    /// for a tunnel.
    public static async Task Show(AppModel model, XamlRoot root, Func<Task>? otherWay = null, string? connectAtOnce = null, bool toManage = false)
    {
        var other = toManage ? Tr.T("computer") : Tr.T("server");
        var step = Step.Choose;
        PairJoin? join = null;
        var entry = new PairEntry();
        IconPad? pad = null;
        var done = false;
        var wantsInvite = false;
        List<PairServer> nearby = [];
        var looking = false;
        string? complaint = null;
        var shownWhere = "";
        // Which join is the current one; a late join is told no, so the
        // server is not left holding its one chance.
        var attempt = 0;
        using var closing = new CancellationTokenSource();

        var name = new TextBox { Header = Tr.T("Tunnel name"), Text = "Snakey" };
        var device = new TextBox { Header = toManage ? Tr.T("This computer's name on the other one") : Tr.F($"Name of {model.Here} on the server"), Text = model.DeviceName };
        var address = new TextBox { Header = Tr.T("Address"), PlaceholderText = toManage ? "192.168.1.20" : Tr.T("example.com or 203.0.113.7"), IsSpellCheckEnabled = false };
        var body = new StackPanel { Spacing = 12 };
        var dialog = Editors.Dialog(root, toManage ? Tr.T("Add a computer") : Tr.T("Pair with a snakey server"), body);
        dialog.CloseButtonText = Tr.T("Cancel");

        bool NamesOk() => (toManage || name.Text.Trim().Length > 0) && device.Text.Trim().Length > 0;

        void Show()
        {
            body.Children.Clear();
            if (complaint is not null)
                body.Children.Add(new InfoBar { Severity = InfoBarSeverity.Error, IsClosable = false, IsOpen = true, Title = Tr.T("Not paired"), Message = complaint });
            // While confirming, the server may already have added this
            // computer: the tunnel is saved when it answers, so no Cancel.
            dialog.CloseButtonText = step == Step.Confirming ? "" : Tr.T("Cancel");
            dialog.IsPrimaryButtonEnabled = dialog.IsSecondaryButtonEnabled = true;
            switch (step)
            {
                case Step.Choose:
                    dialog.PrimaryButtonText = "";
                    dialog.SecondaryButtonText = otherWay is null ? "" : Tr.T("Other ways…");
                    body.Children.Add(Ui.Heading(toManage ? Tr.T("Computers waiting nearby") : Tr.T("Servers waiting nearby")));
                    if (nearby.Count == 0)
                        body.Children.Add(looking
                            ? Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Note(Tr.T("Looking on this network…")))
                            : Ui.Note(Tr.F($"No {other} is waiting on this network.")));
                    foreach (var server in nearby)
                    {
                        var where = server.Addr;
                        body.Children.Add(Ui.Card(Ui.Row(Ui.Label(server.Name, server.Addr), Ui.Button(Tr.T("Pair"), null, () => Connect(where), accent: true))));
                    }
                    body.Children.Add(Ui.Button(Tr.T("Look again"), Ui.Glyph.Refresh, () => _ = Look()));
                    body.Children.Add(Ui.Note(toManage
                        ? Tr.T("On the other computer, first open Computers in Snake, switch on that other devices may manage it and choose Pair a device. On Linux: \u201csnake control on\u201d, then \u201csnake control pair\u201d.")
                        : Tr.T("On the server, start pairing first: \u201cPair a device\u201d on the router's snakey server, or \u201csnakey device pair\u201d on a computer.")));
                    body.Children.Add(Ui.Heading(Tr.T("Or enter its address")));
                    body.Children.Add(address);
                    body.Children.Add(Ui.Button(Tr.T("Connect"), null, () =>
                    {
                        if ((toManage ? Snakey.ControlTarget(address.Text) : Snakey.PairTarget(address.Text)) is { } t) Connect(t);
                    }));
                    body.Children.Add(Ui.Note(toManage
                        ? Tr.T("The other computer shows it under its QR code. Both must be on the same network.")
                        : Tr.T("Away from the server's network: its public address or name. The server shows it under its QR code; a \u201csnakey-pair:\u201d line works too.")));
                    body.Children.Add(Ui.Heading(toManage ? Tr.T("Name") : Tr.T("Names")));
                    if (!toManage) body.Children.Add(name);
                    body.Children.Add(device);
                    body.Children.Add(Ui.Note(Tr.F($"The helper makes a new key for {model.Here}. The key stays on {model.Here}; the {other} gets only its public part, once the icons are right.")));
                    break;
                case Step.Connecting:
                    dialog.PrimaryButtonText = "";
                    dialog.SecondaryButtonText = "";
                    body.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.F($"Connecting to {shownWhere}…"))));
                    body.Children.Add(Ui.Note(Tr.T("The icons show up here in a moment.")));
                    break;
                case Step.Icons or Step.Confirming when join!.Enter:
                    var sent = step == Step.Confirming;
                    dialog.PrimaryButtonText = sent ? "" : Tr.T("Pair");
                    dialog.SecondaryButtonText = sent ? "" : Tr.T("Undo");
                    dialog.DefaultButton = ContentDialogButton.Primary;
                    pad ??= new IconPad(n =>
                    {
                        entry.Add(n);
                        Entered();
                    });
                    body.Children.Add(Ui.Note(Tr.F($"Press the seven icons the {other} shows, in the same order. The same icon can come more than once.")));
                    body.Children.Add(pad.Slots);
                    if (sent) body.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.T("Pairing…"))));
                    else body.Children.Add(pad.Keys);
                    Entered();
                    break;
                case Step.Icons:
                case Step.Confirming:
                    body.Children.Add(Ui.Heading(Tr.F($"Do these match the {other}'s icons?")));
                    body.Children.Add(IconRow(join!.Icons));
                    if (step == Step.Confirming)
                    {
                        dialog.PrimaryButtonText = "";
                        dialog.SecondaryButtonText = "";
                        body.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text(Tr.F($"They match here. Waiting for the {other}'s side…"))));
                    }
                    else
                    {
                        dialog.PrimaryButtonText = Tr.T("They match");
                        dialog.SecondaryButtonText = Tr.T("They differ");
                        dialog.DefaultButton = ContentDialogButton.Primary;
                    }
                    body.Children.Add(Ui.Note(Tr.F($"Compare all seven, in this order, with the {other}'s screen. If any differ, someone may be in between: press They differ and nothing is shared.")));
                    body.Children.Add(Ui.Note(Tr.F($"One side runs an older version, so the icons are compared and not entered. If the {other} shows icons to enter, first choose there to compare them instead.")));
                    break;
            }
        }

        // Another icon entered, or one taken back.
        void Entered()
        {
            pad!.Show(entry);
            if (step != Step.Icons) return;
            dialog.IsPrimaryButtonEnabled = entry.IsFull;
            dialog.IsSecondaryButtonEnabled = entry.Numbers.Count > 0;
        }

        async Task Look()
        {
            looking = true;
            Show();
            try { nearby = await (toManage ? model.Helper.ComputersNearbyAsync() : model.Helper.PairNearbyAsync()); }
            catch (Exception e) when (step == Step.Choose) { complaint = Format.Sentence(e.Message); }
            catch (Exception) { }
            looking = false;
            if (step == Step.Choose) Show();
        }

        void Connect(string target)
        {
            if (!NamesOk())
            {
                complaint = toManage ? Tr.T("Give this computer a name.") : Tr.F($"Give the tunnel and {model.Here} a name.");
                Show();
                return;
            }
            // At once: the dialog moves on; it comes back with a message if this fails.
            complaint = null;
            step = Step.Connecting;
            shownWhere = target.StartsWith(Snakey.PairPrefix) || target.StartsWith(Snakey.ControlPrefix) ? Tr.F($"the {other}") : target;
            Show();
            _ = Join(target, device.Text.Trim(), ++attempt);
        }

        async Task Join(string target, string who, int mine)
        {
            try
            {
                var j = await (toManage ? model.Helper.ComputerPairAsync(target, who, closing.Token) : model.Helper.PairJoinAsync(target, who, closing.Token));
                if (closing.IsCancellationRequested || mine != attempt || step != Step.Connecting)
                {
                    // Nobody looks at these icons any more.
                    Decline(j);
                    return;
                }
                join = j;
                entry = new PairEntry();
                step = Step.Icons;
            }
            catch (Exception e)
            {
                if (closing.IsCancellationRequested || mine != attempt || step != Step.Connecting) return;
                step = Step.Choose;
                complaint = Tr.F($"Could not pair: {Tr.Said(e.Message)}");
            }
            Show();
        }

        // Tells the other side no: nothing is shared.
        void Decline(PairJoin j) => _ = toManage ? (Task)model.Helper.ComputerPairAnswerAsync(j.Id, PairAnswer.Stop) : model.Helper.PairAnswerAsync(j.Id, PairAnswer.Stop);

        async Task Confirm(PairJoin j, PairAnswer answer)
        {
            try
            {
                if (toManage)
                {
                    var paired = await model.Helper.ComputerPairAnswerAsync(j.Id, answer);
                    if (paired.Made is not { } computer)
                    {
                        step = Step.Choose;
                        complaint = Tr.F($"Not paired: {Tr.Said(paired.Error ?? Tr.T("the computer did not answer"))}.");
                        Show();
                        return;
                    }
                    done = true;
                    model.AddedComputer(computer);
                    dialog.Hide();
                    return;
                }
                var result = await model.Helper.PairAnswerAsync(j.Id, answer);
                if (result.Made is not { } made)
                {
                    step = Step.Choose;
                    complaint = Tr.F($"Not paired: {Tr.Said(result.Error ?? Tr.T("the server did not answer"))}.");
                    Show();
                    return;
                }
                var called = name.Text.Trim();
                var said = await model.Save(c => c.AddSnakey(called, made.Conf));
                if (said is not null)
                {
                    step = Step.Choose;
                    complaint = said;
                    Show();
                    return;
                }
                done = true;
                dialog.Hide();
            }
            catch (Exception e)
            {
                step = Step.Choose;
                complaint = Tr.F($"Not paired: {Tr.Said(e.Message).TrimEnd('.', '\u3002')}.");
                Show();
            }
        }

        dialog.PrimaryButtonClick += (sender, args) =>
        {
            // The dialog stays open: it shows the next step.
            args.Cancel = true;
            if (step != Step.Icons || join is null || (join.Enter && !entry.IsFull)) return;
            step = Step.Confirming;
            Show();
            _ = Confirm(join, join.Enter ? PairAnswer.Icons(entry.Numbers) : PairAnswer.Match);
        };
        dialog.SecondaryButtonClick += (sender, args) =>
        {
            if (step == Step.Choose)
            {
                // Other ways: the invite dialog, once this one is closed.
                wantsInvite = true;
                return;
            }
            args.Cancel = true;
            if (step != Step.Icons || join is null) return;
            if (join.Enter)
            {
                entry.Undo();
                Entered();
                return;
            }
            // At once: nothing is shared, back to the start.
            var j = join;
            step = Step.Choose;
            complaint = Tr.F($"Stopped: the icons differed, so nothing was shared. Start pairing again on the {other}.");
            Show();
            Decline(j);
        };
        dialog.Closing += (sender, args) =>
        {
            // Esc while the answer is on its way: stay until it lands, so
            // a made pairing is saved and not lost with the dialog.
            if (step == Step.Confirming && !done) args.Cancel = true;
        };
        dialog.Closed += (_, _) =>
        {
            closing.Cancel();
            // Closed while the server waits for an answer: tell it no.
            if (!done && step == Step.Icons && join is not null) Decline(join);
        };

        Show();
        _ = Look();
        if (connectAtOnce is not null) Connect(connectAtOnce);
        await Ui.InTurn(dialog);
        if (wantsInvite && otherWay is not null) await otherWay();
    }

    /// All 64 icons to press, and the ones pressed so far. Drawn once: 64
    /// drawings are too many to make again at every press.
    private sealed class IconPad
    {
        private const int Columns = 9;
        public Grid Keys { get; } = new() { ColumnSpacing = 4, RowSpacing = 4 };
        public StackPanel Slots { get; } = new() { Spacing = 6 };
        private readonly StackPanel row = new() { Orientation = Orientation.Horizontal, Spacing = 6 };
        /// Says the same in words. A screen reader reads each change of it:
        /// a panel has no automation peer to name.
        private readonly TextBlock said = Ui.Note("");

        public IconPad(Action<int> pressed)
        {
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetLiveSetting(said, Microsoft.UI.Xaml.Automation.Peers.AutomationLiveSetting.Polite);
            Slots.Children.Add(row);
            Slots.Children.Add(said);
            for (var c = 0; c < Columns; c++) Keys.ColumnDefinitions.Add(new ColumnDefinition { Width = new GridLength(1, GridUnitType.Star) });
            for (var n = 0; n < PairingIcons.All.Length; n++)
            {
                var number = n;
                var name = PairingIcons.All[n].Name;
                var cell = new StackPanel { Spacing = 2 };
                cell.Children.Add(Ui.PairingIcon(n, 26));
                cell.Children.Add(new TextBlock { Text = name, FontSize = 10, TextAlignment = TextAlignment.Center, TextTrimming = TextTrimming.CharacterEllipsis });
                var key = new Button { Content = cell, Padding = new Thickness(1, 5, 1, 4), HorizontalAlignment = HorizontalAlignment.Stretch };
                Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(key, name);
                ToolTipService.SetToolTip(key, name);
                key.Click += (_, _) => pressed(number);
                if (n % Columns == 0) Keys.RowDefinitions.Add(new RowDefinition { Height = GridLength.Auto });
                Grid.SetRow(key, n / Columns);
                Grid.SetColumn(key, n % Columns);
                Keys.Children.Add(key);
            }
        }

        public void Show(PairEntry entry)
        {
            row.Children.Clear();
            for (var i = 0; i < PairEntry.Count; i++)
            {
                var filled = i < entry.Numbers.Count;
                row.Children.Add(new Border
                {
                    Width = 44, Height = 44, CornerRadius = new CornerRadius(4), BorderThickness = new Thickness(1),
                    BorderBrush = Ui.Brush(i == entry.Numbers.Count ? "AccentFillColorDefaultBrush" : "ControlStrokeColorDefaultBrush"),
                    Child = filled
                        ? Ui.PairingIcon(entry.Numbers[i], 28)
                        : new TextBlock { Text = $"{i + 1}", Foreground = Ui.Brush("TextFillColorSecondaryBrush"), HorizontalAlignment = HorizontalAlignment.Center, VerticalAlignment = VerticalAlignment.Center },
                });
            }
            var text = Tr.F($"Entered {entry.Numbers.Count} of {PairEntry.Count}") + (entry.Numbers.Count > 0 ? ": " + string.Join(", ", entry.Numbers.Select(n => PairingIcons.All[n].Name)) : "");
            if (said.Text != text)
            {
                said.Text = text;
                Microsoft.UI.Xaml.Automation.Peers.FrameworkElementAutomationPeer.FromElement(said)?.RaiseAutomationEvent(Microsoft.UI.Xaml.Automation.Peers.AutomationEvents.LiveRegionChanged);
            }
            foreach (var key in Keys.Children) ((Button)key).IsEnabled = !entry.IsFull;
        }
    }

    /// The 7 icons in order, each with its number and name under it.
    public static UIElement IconRow(List<PairJoin.Icon> icons)
    {
        var row = new StackPanel { Orientation = Orientation.Horizontal, Spacing = 10, HorizontalAlignment = HorizontalAlignment.Center };
        for (var i = 0; i < icons.Count; i++)
        {
            var icon = icons[i];
            var cell = new StackPanel { Spacing = 4, Width = 66 };
            var drawn = Ui.PairingIcon(icon.N, 40);
            drawn.HorizontalAlignment = HorizontalAlignment.Center;
            cell.Children.Add(drawn);
            cell.Children.Add(new TextBlock { Text = $"{i + 1}. {icon.Name}", TextAlignment = TextAlignment.Center, TextWrapping = TextWrapping.Wrap, Style = Ui.Style("CaptionTextBlockStyle") });
            Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(cell, icon.Name);
            row.Children.Add(cell);
        }
        return row;
    }
}
