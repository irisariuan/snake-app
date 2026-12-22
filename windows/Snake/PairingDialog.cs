using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Makes a snakey tunnel by pairing with a server that waits for a device,
/// as on the Mac: find it (servers waiting on this network, or its
/// address), compare 7 icons with the server's screen, press They match.
/// Every press moves the dialog on at once; it comes back with a message
/// when something fails.
public static class PairingDialog
{
    private enum Step { Choose, Connecting, Icons, Confirming }

    /// Shows the dialog. otherWay: the person asked for the invite instead.
    /// connectAtOnce: connect to this address at once (pictures in CI).
    /// toManage: pair with a computer to manage it, instead of a server
    /// for a tunnel.
    public static async Task Show(AppModel model, XamlRoot root, Func<Task>? otherWay = null, string? connectAtOnce = null, bool toManage = false)
    {
        var other = toManage ? "computer" : "server";
        var step = Step.Choose;
        PairJoin? join = null;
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

        var name = new TextBox { Header = "Tunnel name", Text = "Snakey" };
        var device = new TextBox { Header = toManage ? "This computer's name on the other one" : $"Name of {model.Here} on the server", Text = model.DeviceName };
        var address = new TextBox { Header = "Address", PlaceholderText = toManage ? "192.168.1.20" : "example.com or 203.0.113.7", IsSpellCheckEnabled = false };
        var body = new StackPanel { Spacing = 12 };
        var dialog = Editors.Dialog(root, toManage ? "Add a computer" : "Pair with a snakey server", body);
        dialog.CloseButtonText = "Cancel";

        bool NamesOk() => (toManage || name.Text.Trim().Length > 0) && device.Text.Trim().Length > 0;

        void Show()
        {
            body.Children.Clear();
            if (complaint is not null)
                body.Children.Add(new InfoBar { Severity = InfoBarSeverity.Error, IsClosable = false, IsOpen = true, Title = "Not paired", Message = complaint });
            // While confirming, the server may already have added this
            // computer: the tunnel is saved when it answers, so no Cancel.
            dialog.CloseButtonText = step == Step.Confirming ? "" : "Cancel";
            switch (step)
            {
                case Step.Choose:
                    dialog.PrimaryButtonText = "";
                    dialog.SecondaryButtonText = otherWay is null ? "" : "Other ways…";
                    body.Children.Add(Ui.Heading(toManage ? "Computers waiting nearby" : "Servers waiting nearby"));
                    if (nearby.Count == 0)
                        body.Children.Add(looking
                            ? Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Note("Looking on this network…"))
                            : Ui.Note($"No {other} is waiting on this network."));
                    foreach (var server in nearby)
                    {
                        var where = server.Addr;
                        body.Children.Add(Ui.Card(Ui.Row(Ui.Label(server.Name, server.Addr), Ui.Button("Pair", null, () => Connect(where), accent: true))));
                    }
                    body.Children.Add(Ui.Button("Look again", Ui.Glyph.Refresh, () => _ = Look()));
                    body.Children.Add(Ui.Note(toManage
                        ? "On the other computer, first open Computers in Snake, switch on that other devices may manage it and choose Pair a device. On Linux: \u201csnake control on\u201d, then \u201csnake control pair\u201d."
                        : "On the server, start pairing first: \u201cPair a device\u201d on the router's snakey server, or \u201csnakey device pair\u201d on a computer."));
                    body.Children.Add(Ui.Heading("Or enter its address"));
                    body.Children.Add(address);
                    body.Children.Add(Ui.Button("Connect", null, () =>
                    {
                        if ((toManage ? Snakey.ControlTarget(address.Text) : Snakey.PairTarget(address.Text)) is { } t) Connect(t);
                    }));
                    body.Children.Add(Ui.Note(toManage
                        ? "The other computer shows it under its QR code. Both must be on the same network."
                        : "Away from the server's network: its public address or name. The server shows it under its QR code; a \u201csnakey-pair:\u201d line works too."));
                    body.Children.Add(Ui.Heading(toManage ? "Name" : "Names"));
                    if (!toManage) body.Children.Add(name);
                    body.Children.Add(device);
                    body.Children.Add(Ui.Note($"The helper makes a new key for {model.Here}. The key stays on {model.Here}; the {other} gets only its public part, after both sides say the icons match."));
                    break;
                case Step.Connecting:
                    dialog.PrimaryButtonText = "";
                    dialog.SecondaryButtonText = "";
                    body.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text($"Connecting to {shownWhere}…")));
                    body.Children.Add(Ui.Note("The icons show up here in a moment."));
                    break;
                case Step.Icons:
                case Step.Confirming:
                    body.Children.Add(Ui.Heading($"Do these match the {other}'s icons?"));
                    body.Children.Add(IconRow(join!.Icons));
                    if (step == Step.Confirming)
                    {
                        dialog.PrimaryButtonText = "";
                        dialog.SecondaryButtonText = "";
                        body.Children.Add(Ui.Across(8, new ProgressRing { IsActive = true, Width = 16, Height = 16 }, Ui.Text($"They match here. Waiting for the {other}'s side…")));
                    }
                    else
                    {
                        dialog.PrimaryButtonText = "They match";
                        dialog.SecondaryButtonText = "They differ";
                        dialog.DefaultButton = ContentDialogButton.Primary;
                    }
                    body.Children.Add(Ui.Note($"Compare all seven, in this order, with the {other}'s screen. If any differ, someone may be in between: press They differ and nothing is shared."));
                    break;
            }
        }

        async Task Look()
        {
            looking = true;
            Show();
            try { nearby = await (toManage ? model.Helper.ComputersNearbyAsync() : model.Helper.PairNearbyAsync()); }
            catch (Exception e) when (step == Step.Choose) { complaint = e.Message; }
            catch (Exception) { }
            looking = false;
            if (step == Step.Choose) Show();
        }

        void Connect(string target)
        {
            if (!NamesOk())
            {
                complaint = toManage ? "Give this computer a name." : $"Give the tunnel and {model.Here} a name.";
                Show();
                return;
            }
            // At once: the dialog moves on; it comes back with a message if this fails.
            complaint = null;
            step = Step.Connecting;
            shownWhere = target.StartsWith(Snakey.PairPrefix) || target.StartsWith(Snakey.ControlPrefix) ? "the " + other : target;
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
                step = Step.Icons;
            }
            catch (Exception e)
            {
                if (closing.IsCancellationRequested || mine != attempt || step != Step.Connecting) return;
                step = Step.Choose;
                complaint = "Could not pair: " + e.Message;
            }
            Show();
        }

        // Tells the other side no: nothing is shared.
        void Decline(PairJoin j) => _ = toManage ? (Task)model.Helper.ComputerPairAnswerAsync(j.Id, false) : model.Helper.PairAnswerAsync(j.Id, false);

        async Task Confirm(PairJoin j)
        {
            try
            {
                if (toManage)
                {
                    var paired = await model.Helper.ComputerPairAnswerAsync(j.Id, true);
                    if (paired.Made is not { } computer)
                    {
                        step = Step.Choose;
                        complaint = "Not paired: " + (paired.Error ?? "the computer did not answer") + ".";
                        Show();
                        return;
                    }
                    done = true;
                    model.AddedComputer(computer);
                    dialog.Hide();
                    return;
                }
                var result = await model.Helper.PairAnswerAsync(j.Id, true);
                if (result.Made is not { } made)
                {
                    step = Step.Choose;
                    complaint = "Not paired: " + (result.Error ?? "the server did not answer") + ".";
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
                complaint = "Not paired: " + e.Message;
                Show();
            }
        }

        dialog.PrimaryButtonClick += (sender, args) =>
        {
            // The dialog stays open: it shows the next step.
            args.Cancel = true;
            if (step != Step.Icons || join is null) return;
            step = Step.Confirming;
            Show();
            _ = Confirm(join);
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
            // At once: nothing is shared, back to the start.
            var j = join;
            step = Step.Choose;
            complaint = "Stopped: the icons differed, so nothing was shared. Start pairing again on the " + other + ".";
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
