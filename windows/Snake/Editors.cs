using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Parts of the editors that policies, folders and the defaults share.
/// Each builder returns what to show and a way to read the choice back.
public static class Editors
{
    private static Button Small(string glyph, string tip, Action click)
    {
        var b = Ui.Button("", null, click);
        b.Content = Ui.Icon(glyph, 12);
        b.Padding = new Thickness(8, 6, 8, 6);
        ToolTipService.SetToolTip(b, tip);
        return b;
    }

    public static Button Up(Action click) => Small("", "Move up", click);

    public static Button Down(Action click) => Small("", "Move down", click);

    public static Button Remove(Action click) => Small(Ui.Glyph.Delete, "Remove", click);

    /// A setting that can be left to the level above: "as above" (with
    /// what that is now), on, or off.
    public static (ComboBox box, Func<bool?> read) Tri(string header, bool? value, string above, string on = "On", string off = "Off")
    {
        var box = new ComboBox { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch };
        box.Items.Add(above);
        box.Items.Add(on);
        box.Items.Add(off);
        box.SelectedIndex = value switch { null => 0, true => 1, false => 2 };
        return (box, () => box.SelectedIndex switch { 1 => true, 2 => false, _ => null });
    }

    /// The tunnels in priority order: ticked ones are used, the first
    /// that works carries the connection.
    public static (StackPanel view, Func<List<string>> read) TunnelOrder(ClientConfig config, IEnumerable<string> chosen, string emptyNote)
    {
        var order = chosen.Where(id => config.Tunnels.Any(t => t.Id == id)).ToList();
        var picked = order.ToHashSet();
        order.AddRange(config.Tunnels.Select(t => t.Id).Where(id => !picked.Contains(id)));
        var view = new StackPanel { Spacing = 4 };
        void Draw()
        {
            view.Children.Clear();
            if (config.Tunnels.Count == 0)
            {
                view.Children.Add(Ui.Note("No tunnels yet: add one on the Tunnels page first."));
                return;
            }
            // Ticked tunnels stay on top, in their order.
            order = order.Where(picked.Contains).Concat(order.Where(id => !picked.Contains(id))).ToList();
            var n = 0;
            for (var i = 0; i < order.Count; i++)
            {
                var id = order[i];
                var at = i;
                var isOn = picked.Contains(id);
                var name = config.TunnelLabel(id);
                var box = new CheckBox { Content = isOn ? $"{++n}.  {name}" : name, IsChecked = isOn, MinWidth = 0 };
                box.Click += (_, _) =>
                {
                    if (box.IsChecked == true) picked.Add(id);
                    else picked.Remove(id);
                    Draw();
                };
                var up = Up(() => { (order[at], order[at - 1]) = (order[at - 1], order[at]); Draw(); });
                up.IsEnabled = isOn && at > 0;
                var down = Down(() => { (order[at], order[at + 1]) = (order[at + 1], order[at]); Draw(); });
                down.IsEnabled = isOn && at + 1 < order.Count && picked.Contains(order[at + 1]);
                view.Children.Add(Ui.Row(box, Ui.Across(4, up, down)));
            }
            view.Children.Add(Ui.Note(picked.Count == 0 ? emptyNote : picked.Count == 1 ? "This tunnel carries the connections." : "Number 1 is used; the next one takes over while it does not work."));
        }
        Draw();
        return (view, () => order.Where(picked.Contains).ToList());
    }

    private static string OnOff(bool? b) => b == true ? "on" : "off";

    /// Leak protection. above is what counts when a field is left
    /// alone (null at the top level, where "left alone" means off).
    public static (StackPanel view, Func<(Leak leak, string? problem)> read) LeakEditor(Leak? own, Leak? above, bool top)
    {
        own ??= new Leak();
        string As(string now) => top ? "Allow (default)" : $"As above (now: {now})";

        var dns = new ComboBox { Header = "Name lookups (DNS) through the tunnel ask", HorizontalAlignment = HorizontalAlignment.Stretch };
        var aboveDns = string.IsNullOrEmpty(above?.DnsServer) || above!.DnsServer == Words.DnsAnnounced ? "the tunnel's own server" : above.DnsServer!;
        dns.Items.Add(top ? "The server the tunnel announces (default)" : $"As above (now: {aboveDns})");
        if (!top) dns.Items.Add("The server the tunnel announces");
        dns.Items.Add("This server:");
        var server = new TextBox { PlaceholderText = "1.1.1.1", IsSpellCheckEnabled = false };
        var custom = !string.IsNullOrEmpty(own.DnsServer) && own.DnsServer != Words.DnsAnnounced;
        var last = dns.Items.Count - 1;
        dns.SelectedIndex = custom ? last : own.DnsServer == Words.DnsAnnounced && !top ? 1 : 0;
        server.Text = custom ? own.DnsServer! : "";
        void ShowServer() => server.Visibility = dns.SelectedIndex == last ? Visibility.Visible : Visibility.Collapsed;
        dns.SelectionChanged += (_, _) => ShowServer();
        ShowServer();

        var (dot, readDot) = Tri("DNS over TLS (port 853)", own.BlockDot, As(above?.BlockDot == true ? "refused" : "allowed"), "Refuse", "Allow");
        var (doh, readDoh) = Tri("Well-known DNS over HTTPS servers", own.BlockDoh, As(above?.BlockDoh == true ? "refused" : "allowed"), "Refuse", "Allow");
        var (quic, readQuic) = Tri("QUIC (UDP port 443)", own.BlockQuic, As(above?.BlockQuic == true ? "refused" : "allowed"), "Refuse: browsers use TCP instead", "Allow");
        var v6 = new ComboBox { Header = "IPv6", HorizontalAlignment = HorizontalAlignment.Stretch };
        var aboveV6 = above?.Ipv6 == Words.Ipv6Block ? "refused" : "through the tunnel where it can carry it";
        v6.Items.Add(top ? "Through the tunnel where it can carry it (default)" : $"As above (now: {aboveV6})");
        if (!top) v6.Items.Add("Through the tunnel where it can carry it");
        v6.Items.Add("Refuse every IPv6 connection");
        v6.SelectedIndex = own.Ipv6 == Words.Ipv6Block ? v6.Items.Count - 1 : own.Ipv6 == Words.Ipv6Tunnel && !top ? 1 : 0;

        var view = Ui.Stack(12,
            Ui.Note("Leak protection applies while a policy sends its connections through a tunnel. Refused encrypted DNS makes programs fall back to ordinary lookups, which follow the policy."),
            dns, server, dot, doh, quic, v6);
        return (view, () =>
        {
            var l = new Leak { BlockDot = readDot(), BlockDoh = readDoh(), BlockQuic = readQuic(), Extra = own.Extra };
            if (dns.SelectedIndex == last)
            {
                var text = server.Text.Trim();
                if (!System.Net.IPAddress.TryParse(text, out _)) return (l, "The DNS server is an address such as 1.1.1.1.");
                l.DnsServer = text;
            }
            else if (dns.SelectedIndex == 1 && !top) l.DnsServer = Words.DnsAnnounced;
            if (v6.SelectedIndex == v6.Items.Count - 1) l.Ipv6 = Words.Ipv6Block;
            else if (v6.SelectedIndex == 1 && !top) l.Ipv6 = Words.Ipv6Tunnel;
            return (l, null);
        });
    }

    /// What a policy does at a saved router (key set) or at the saved
    /// routers without a choice of their own (key null).
    public static (ComboBox box, Func<Place?> read) PlacePicker(ClientConfig config, HelperStatus? status, Policy p, string? key, Place? now)
    {
        var box = new ComboBox { HorizontalAlignment = HorizontalAlignment.Stretch };
        var places = new List<Place?>();
        void Add(string text, Place? place)
        {
            box.Items.Add(text);
            places.Add(place);
        }
        Add(key is null ? "The usual: tunnel policies leave it to the router, others do the same as away" : "As \"Other routers\" says", null);
        Add("The router decides by its own rules", new Place { Action = Words.RouterDecides });
        if (key is not null)
        {
            var offered = config.Routers.FirstOrDefault(r => r.Key == key)?.Offered?.ToList() ?? [];
            if (status?.Home?.Key == key) offered.AddRange(status.Home.Policies.Select(x => x.Name));
            if (now?.Action == Words.RouterPolicy && !string.IsNullOrEmpty(now.RouterPolicy)) offered.Add(now.RouterPolicy!);
            foreach (var name in offered.Distinct()) Add($"The router's policy \"{name}\"", new Place { Action = Words.RouterPolicy, RouterPolicy = name });
        }
        Add("My tunnels, as away", new Place { Action = Words.Tunnel });
        foreach (var r in config.Routers.Where(r => r.Key != key)) Add($"Via the router {r.Shown}", new Place { Action = Words.Via, Via = r.Key });
        Add("Go out directly", new Place { Action = Words.Direct });
        Add("Block", new Place { Action = Words.Block });
        var at = places.FindIndex(x => (x?.Action ?? "") == (now?.Action ?? "") && (x?.Via ?? "") == (now?.Via ?? "") && (x?.RouterPolicy ?? "") == (now?.RouterPolicy ?? ""));
        if (at < 0 && now is { IsEmpty: false })
        {
            // A choice this list cannot offer (for example a router that was forgotten): keep it as it is.
            Add("Keep what the file says", now);
            at = places.Count - 1;
        }
        box.SelectedIndex = Math.Max(0, at);
        return (box, () => places[Math.Max(0, box.SelectedIndex)]);
    }

    /// A dialog wide enough for the editors.
    public static ContentDialog Dialog(XamlRoot root, string title, UIElement content, double width = 560)
    {
        var scroll = new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(0, 0, 16, 0) };
        if (content is FrameworkElement f) f.Width = width;
        var d = new ContentDialog
        {
            XamlRoot = root, Title = title, Content = scroll, PrimaryButtonText = "Save", CloseButtonText = "Cancel", DefaultButton = ContentDialogButton.Primary,
        };
        d.Resources["ContentDialogMaxWidth"] = width + 120;
        return d;
    }

    /// Runs save when the person presses the dialog's main button. The
    /// dialog stays open with the reason when save returns one.
    public static void OnSave(ContentDialog dialog, InfoBar problem, Func<Task<string?>> save)
    {
        dialog.PrimaryButtonClick += async (_, args) =>
        {
            var wait = args.GetDeferral();
            try
            {
                var said = await save();
                if (said is not null)
                {
                    problem.Message = said;
                    problem.IsOpen = true;
                    args.Cancel = true;
                }
            }
            finally
            {
                wait.Complete();
            }
        };
    }

    /// Runs save when the person presses the dialog's main button, for
    /// editors whose change shows at once (the person's rule for every
    /// client: user actions show their result instantly). A problem with
    /// what was typed keeps the dialog open and shows it. Otherwise the
    /// dialog closes at once while the helper saves behind it; when the
    /// helper refuses, the change is undone (AppModel.Save) and an alert
    /// says why with "Edit again", which opens the editor again with what
    /// was typed, so nothing is lost. The Mac app does the same.
    public static void OnSaveBehind(ContentDialog dialog, InfoBar problem, string what, Func<Task<Saved>> save, Func<Task>? editAgain)
    {
        dialog.PrimaryButtonClick += async (sender, args) =>
        {
            var wait = args.GetDeferral();
            try
            {
                var said = await save();
                if (said.Problem is not null)
                {
                    problem.Message = said.Problem;
                    problem.IsOpen = true;
                    args.Cancel = true;
                }
                else if (said.Sending is { } sending)
                {
                    _ = Follow(dialog.XamlRoot, what, sending, editAgain);
                }
            }
            finally
            {
                wait.Complete();
            }
        };
    }

    /// Waits for the helper's answer to a closed editor's save.
    private static async Task Follow(XamlRoot root, string what, Task<string?> sending, Func<Task>? editAgain)
    {
        if (await sending is not { } why) return;
        if (await Ui.Refused(root, $"{what} was undone. {why}", editAgain is not null) && editAgain is not null) await editAgain();
    }

    public static InfoBar Problem() => new() { Severity = InfoBarSeverity.Error, IsClosable = false, IsOpen = false, Title = "Could not save" };
}

/// What an editor's save gives back: a problem with what was typed (the
/// editor stays open and shows it), or a change already on screen that the
/// helper is still saving.
public readonly record struct Saved(string? Problem, Task<string?>? Sending)
{
    public static implicit operator Saved(string? problem) => new(problem, null);

    /// The change is on screen; the helper's answer comes later.
    public static Saved Behind(Task<string?> sending) => new(null, sending);
}
