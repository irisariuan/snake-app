using Microsoft.UI.Xaml;
using Microsoft.UI.Xaml.Controls;
using SnakeKit;

namespace Snake;

/// Parts of the editors that policies, folders and the defaults share.
/// Each builder returns what to show and a way to read the choice back.
public static class Editors
{
    public static Button Small(string glyph, string tip, Action click)
    {
        var b = Ui.Button("", null, click);
        b.Content = Ui.Icon(glyph, 12);
        b.Padding = new Thickness(8, 6, 8, 6);
        ToolTipService.SetToolTip(b, tip);
        return b;
    }

    public static Button Up(Action click) => Small("", Tr.T("Move up"), click);

    public static Button Down(Action click) => Small("", Tr.T("Move down"), click);

    public static Button Remove(Action click) => Small(Ui.Glyph.Delete, Tr.T("Remove"), click);

    /// Where a setting that is left alone comes from: the folder of a policy, else the Default page.
    public static string LevelAbove(ClientConfig c, Policy p) => c.FolderOf(p) is null ? Tr.T("As the Default page") : Tr.T("As the folder");

    /// "As the Default page (on)"
    public static string AsAbove(string level, string now) => Tr.F($"{level} ({now})");

    /// A setting that can be left to the level above: "as above" (with
    /// what that is now), on, or off.
    public static (ComboBox box, Func<bool?> read) Tri(string header, bool? value, string above, string? on = null, string? off = null)
    {
        var box = new ComboBox { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch };
        box.Items.Add(above);
        box.Items.Add(on ?? Tr.T("On"));
        box.Items.Add(off ?? Tr.T("Off"));
        box.SelectedIndex = value switch { null => 0, true => 1, false => 2 };
        return (box, () => box.SelectedIndex switch { 1 => true, 2 => false, _ => null });
    }

    /// One of the names there are, none, or a new one typed below. Not an
    /// editable ComboBox: that shows nothing for a text set before it is on
    /// the screen, and empties the text when its list is closed with Escape.
    /// read gives "" for none and null for a new one without a name.
    public static (StackPanel view, Func<string?> read) Named(string header, List<string> names, string? value, string another)
    {
        var now = value ?? "";
        var all = now.Length == 0 || names.Contains(now) ? names : [.. names, now];
        var box = new ComboBox { Header = header, HorizontalAlignment = HorizontalAlignment.Stretch };
        box.Items.Add(Tr.T("None"));
        foreach (var n in all) box.Items.Add(n);
        box.Items.Add(another);
        box.SelectedIndex = all.IndexOf(now) + 1;
        var typed = new TextBox { PlaceholderText = Tr.T("Name"), Visibility = Visibility.Collapsed };
        Microsoft.UI.Xaml.Automation.AutomationProperties.SetName(typed, another);
        bool New() => box.SelectedIndex > all.Count;
        box.SelectionChanged += (_, _) => typed.Visibility = New() ? Visibility.Visible : Visibility.Collapsed;
        box.DropDownClosed += (_, _) => { if (New()) typed.Focus(FocusState.Programmatic); };
        return (Ui.Stack(6, box, typed), () =>
            !New() ? box.SelectedIndex > 0 ? all[box.SelectedIndex - 1] : ""
            : typed.Text.Trim() is { Length: > 0 } name ? name : null);
    }

    /// Which of its tunnels the policy uses first; read gives Policy.UseFirst.
    public static (RadioButtons view, Func<string> read) UseFirst(HelperStatus? status, Policy p)
    {
        var speeds = status?.Knows("selection_speed") ?? true;
        // Also there when it is chosen already, so that it shows.
        (string word, string name)[] all = [("", Tr.T("The top one")), ("latency", Tr.T("Fastest to answer")), ("speed", Tr.T("Fastest to download")), ("balanced", Tr.T("Both together"))];
        var words = all.Where(x => speeds || x.word is "" or "latency" || x.word == p.UseFirst).ToList();
        var view = new RadioButtons { Header = Tr.T("Use first"), MaxColumns = 2 };
        foreach (var (_, name) in words) view.Items.Add(name);
        view.SelectedIndex = words.FindIndex(x => x.word == p.UseFirst);
        // A word this app does not know stays as it is.
        return (view, () => view.SelectedIndex >= 0 ? words[view.SelectedIndex].word : p.UseFirst);
    }

    /// What that choice means. listed: the tunnels are shown in their order.
    public static string UseFirstNote(HelperStatus? status, string word, bool listed = true)
    {
        var text = word switch
        {
            "" => listed ? Tr.T("The tunnels are tried in the order above.") : "",
            "speed" => Tr.T("The tunnel with the fastest downloads is tried first, then the others from the top. It changes only for one that is clearly faster, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake downloads about 5 MB from speed.cloudflare.com through each, about once an hour while you use them and after a change of network. Phones do not do this on mobile data, but computers also do it on a phone’s hotspot. Until the speeds are known, the tunnel that answers fastest is used."),
            "balanced" => Tr.T("The tunnel that is best at both, a fast answer and fast downloads, is tried first, then the others from the top. It changes only for one that is clearly better, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake downloads about 5 MB from speed.cloudflare.com through each, about once an hour while you use them and after a change of network. Phones do not do this on mobile data, but computers also do it on a phone’s hotspot. Until the speeds are known, the tunnel that answers fastest is used."),
            "latency" => Tr.T("The tunnel that answers fastest is tried first, then the others from the top. It changes only for one that is clearly faster, at most every 15 minutes, as sites then see you come from elsewhere. To compare them, Snake opens a connection through each every 2 minutes while you use them."),
            _ => "", // a word of a newer app
        };
        var older = status?.Knows("selection_speed") ?? true ? "" : Tr.T("To choose by download speed, update the Snake that runs the policies.");
        return string.Join("\n", new[] { text, older }.Where(x => x.Length > 0));
    }

    /// The tunnels in priority order: ticked ones are used, the first
    /// that works carries the connection.
    public static (StackPanel view, Func<List<string>> read) TunnelOrder(ClientConfig config, IEnumerable<string> chosen, string emptyNote, RadioButtons? first = null)
    {
        var order = chosen.Where(id => config.Tunnels.Any(t => t.Id == id)).ToList();
        var picked = order.ToHashSet();
        order.AddRange(config.Tunnels.Select(t => t.Id).Where(id => !picked.Contains(id)));
        var view = new StackPanel { Spacing = 4 };
        // Any but the first choice of first: the best goes first, not number 1.
        bool Measured() => first is not null && first.SelectedIndex != 0;
        void Draw()
        {
            view.Children.Clear();
            if (config.Tunnels.Count == 0)
            {
                view.Children.Add(Ui.Note(Tr.T("No tunnels yet: add one on the Tunnels page first.")));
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
            view.Children.Add(Ui.Note(picked.Count == 0 ? emptyNote : picked.Count == 1 ? Tr.T("This tunnel carries the connections.") : Measured() ? Tr.T("The best one is used; the others take over from the top while it does not work.") : Tr.T("Number 1 is used; the next one takes over while it does not work.")));
        }
        Draw();
        if (first is not null) first.SelectionChanged += (_, _) => Draw();
        return (view, () => order.Where(picked.Contains).ToList());
    }

    /// The note under a setting the helper would drop; hidden when known.
    public static TextBlock Older(bool known)
    {
        var note = Ui.Note(Tr.T("The Snake that runs the policies is older and would not keep this. Update it first."));
        note.Visibility = known ? Visibility.Collapsed : Visibility.Visible;
        return note;
    }

    private static string OnOff(bool? b) => b == true ? Tr.T("on") : Tr.T("off");

    /// Leak protection. above is what counts when a field is left
    /// alone (null at the top level, where "left alone" means off), and
    /// level the words for where it comes from (null at the top level).
    public static (StackPanel view, Func<(Leak leak, string? problem)> read) LeakEditor(ClientConfig config, HelperStatus? status, Leak? own, Leak? above, string? level)
    {
        var top = level is null;
        own ??= new Leak();
        // A value that a device-wide "for all" wins over shows as left
        // alone, which is what it does; one picked here wins.
        var shown = top ? own : config.Chosen(own);
        var now = top ? default : config.DeviceDns(above ?? new Leak());
        string As(string now) => top ? Tr.T("Allow (default)") : AsAbove(level!, now);

        var dns = new ComboBox { Header = Tr.T("Name lookups (DNS) through the tunnel ask"), HorizontalAlignment = HorizontalAlignment.Stretch };
        var aboveDns = DnsChoice.Of(above ?? new Leak()).Text;
        dns.Items.Add(top ? Tr.T("The server the tunnel announces (default)") : As(aboveDns));
        if (!top) dns.Items.Add(Tr.T("The server the tunnel announces"));
        dns.Items.Add(Tr.T("This server:"));
        var server = new TextBox { PlaceholderText = "1.1.1.1", IsSpellCheckEnabled = false };
        var custom = !string.IsNullOrEmpty(own.DnsServer) && own.DnsServer != Words.DnsAnnounced;
        var last = dns.Items.Count - 1;
        dns.SelectedIndex = custom ? last : own.DnsServer == Words.DnsAnnounced && !top ? 1 : 0;
        server.Text = custom ? own.DnsServer! : "";
        // How a server of one's own is asked.
        var asked = custom ? DnsChoice.Of(own) : new DnsChoice();
        string[] ways = ["", DnsChoice.Tls, DnsChoice.Https];
        var over = new ComboBox { Header = Tr.T("Ask it"), HorizontalAlignment = HorizontalAlignment.Stretch };
        foreach (var way in new[] { Tr.T("Unencrypted"), Tr.T("Over TLS"), Tr.T("Over HTTPS") }) over.Items.Add(way);
        over.SelectedIndex = Array.IndexOf(ways, asked.Over);
        var certificate = new TextBox { Header = Tr.T("Certificate name"), Text = asked.Name, IsSpellCheckEnabled = false };
        var path = new TextBox { Header = Tr.T("Path"), Text = asked.Path, PlaceholderText = "/dns-query", IsSpellCheckEnabled = false };
        var knowsOver = status?.Knows("dns_protocol") ?? true;
        over.IsEnabled = knowsOver;
        var encrypted = Ui.Stack(8, over, knowsOver ? Ui.Note(Tr.T("Through the tunnel either way. Encrypted, the tunnel's server cannot read or change the lookups.")) : Older(false), certificate, path);
        DnsChoice Typed() => new(server.Text.Trim(), ways[Math.Max(0, over.SelectedIndex)], certificate.Text.Trim(), path.Text.Trim());
        void ShowServer()
        {
            server.Visibility = encrypted.Visibility = dns.SelectedIndex == last ? Visibility.Visible : Visibility.Collapsed;
            var c = Typed();
            certificate.Visibility = c.Over.Length > 0 ? Visibility.Visible : Visibility.Collapsed;
            certificate.PlaceholderText = c.UsualName ?? "dns.example.org";
            path.Visibility = c.Over == DnsChoice.Https ? Visibility.Visible : Visibility.Collapsed;
        }
        dns.SelectionChanged += (_, _) => ShowServer();
        over.SelectionChanged += (_, _) => ShowServer();
        server.TextChanged += (_, _) => ShowServer();
        ShowServer();

        var (dot, readDot) = Tri(Tr.T("DNS over TLS (port 853)"), shown.BlockDot, As(now.dot ? Tr.T("refused") : Tr.T("allowed")), Tr.T("Refuse"), Tr.T("Allow"));
        var (doh, readDoh) = Tri(Tr.T("Well-known DNS over HTTPS servers"), shown.BlockDoh, As(now.doh ? Tr.T("refused") : Tr.T("allowed")), Tr.T("Refuse"), Tr.T("Allow"));
        bool dotPicked = false, dohPicked = false;
        dot.SelectionChanged += (_, _) => dotPicked = true;
        doh.SelectionChanged += (_, _) => dohPicked = true;
        var (canary, readCanary) = Tri(Tr.T("Ask browsers to turn their own encrypted DNS off"), own.DohCanary, As(now.canary ? Tr.T("on") : Tr.T("off")));
        var knowsOwn = status?.Knows("own_dns") ?? true;
        ToolTipService.SetToolTip(canary, Tr.T("Firefox and iCloud Private Relay. For the names this policy takes, or its apps look up, with or without a tunnel."));
        // An older helper lets a device-wide "for all" win over a choice here.
        dot.IsEnabled = top || knowsOwn || config.BlockDot is not (Words.Always or Words.Never);
        doh.IsEnabled = top || knowsOwn || config.BlockDoh is not (Words.Always or Words.Never);
        canary.IsEnabled = knowsOwn;
        var older = Older(top || knowsOwn);
        canary.Visibility = top ? Visibility.Collapsed : Visibility.Visible;
        var (quic, readQuic) = Tri(Tr.T("QUIC (UDP port 443)"), own.BlockQuic, As(above?.BlockQuic == true ? Tr.T("refused") : Tr.T("allowed")), Tr.T("Refuse: browsers use TCP instead"), Tr.T("Allow"));
        var knowsCalls = status?.Knows("webrtc") ?? true;
        var (calls, readCalls) = Tri(Tr.T("Calls follow the policy"), own.WebRtc, top ? Tr.T("Off (default)") : As(above?.WebRtc == true ? Tr.T("on") : Tr.T("off")));
        calls.IsEnabled = knowsCalls;
        var callsNote = knowsCalls ? Ui.Note(Tr.T("WebRTC. Calls and video chats begun on the policy's sites go its way too, not around it.")) : Older(false);
        var v6 = new ComboBox { Header = "IPv6", HorizontalAlignment = HorizontalAlignment.Stretch };
        var aboveV6 = above?.Ipv6 == Words.Ipv6Block ? Tr.T("refused") : Tr.T("through the tunnel where it can carry it");
        v6.Items.Add(top ? Tr.T("Through the tunnel where it can carry it (default)") : As(aboveV6));
        if (!top) v6.Items.Add(Tr.T("Through the tunnel where it can carry it"));
        v6.Items.Add(Tr.T("Refuse every IPv6 connection"));
        v6.SelectedIndex = own.Ipv6 == Words.Ipv6Block ? v6.Items.Count - 1 : own.Ipv6 == Words.Ipv6Tunnel && !top ? 1 : 0;

        var view = Ui.Stack(12,
            Ui.Note(Tr.T("Leak protection applies while a policy sends its connections through a tunnel. Refused encrypted DNS makes programs fall back to ordinary lookups, which follow the policy.")),
            dns, server, encrypted, dot, doh, canary, older, quic, calls, callsNote, v6);
        return (view, () =>
        {
            var l = new Leak { BlockDot = readDot(), BlockDoh = readDoh(), BlockQuic = readQuic(), WebRtc = readCalls(), Extra = own.Extra };
            if (top) (l.OwnDot, l.OwnDoh, l.DohCanary) = (own.OwnDot, own.OwnDoh, own.DohCanary);
            else
            {
                // Untouched: as saved, also when something else shows.
                if (!dotPicked) (l.BlockDot, l.OwnDot) = (own.BlockDot, own.OwnDot);
                else l.OwnDot = l.BlockDot is null ? null : true;
                if (!dohPicked) (l.BlockDoh, l.OwnDoh) = (own.BlockDoh, own.OwnDoh);
                else l.OwnDoh = l.BlockDoh is null ? null : true;
                l.DohCanary = readCanary();
            }
            if (dns.SelectedIndex == last)
            {
                var c = Typed();
                if (!System.Net.IPAddress.TryParse(c.Server, out _)) return (l, Tr.T("The DNS server is an address such as 1.1.1.1."));
                if (c.Incomplete) return (l, Tr.F($"Encrypted lookups need the name on the certificate of {c.Server}."));
                c.PutInto(l);
            }
            else if (dns.SelectedIndex == 1 && !top) l.DnsServer = Words.DnsAnnounced;
            if (v6.SelectedIndex == v6.Items.Count - 1) l.Ipv6 = Words.Ipv6Block;
            else if (v6.SelectedIndex == 1 && !top) l.Ipv6 = Words.Ipv6Tunnel;
            return (l, null);
        });
    }

    /// What a policy does at a saved router (key set) or at the saved
    /// routers without a choice of their own (key null).
    public static (ComboBox box, Func<Place?> read) PlacePicker(ClientConfig config, HelperStatus? status, string here, Policy p, string? key, Place? now)
    {
        var box = new ComboBox { HorizontalAlignment = HorizontalAlignment.Stretch };
        var places = new List<Place?>();
        void Add(string text, Place? place)
        {
            box.Items.Add(text);
            places.Add(place);
        }
        Add(key is not null ? Tr.T("As \"Other routers\" says") : config.Mode != Mode.Connected ? Tr.T("The usual: the same as away") : Tr.T("The usual: tunnel policies leave it to the router, others do the same as away"), null);
        string? nothing = null;
        Add(Tr.T("The router decides by its own rules"), new Place { Action = Words.RouterDecides });
        if (key is not null)
        {
            var saved = config.Routers.FirstOrDefault(r => r.Key == key);
            var known = status is null ? saved?.Offered : status.Offered(key, saved);
            var offered = known?.ToList() ?? [];
            if (offered.Count == 0)
                nothing = known is not null
                    ? Tr.T("The router offers no policy yet. On the router's Snake page, edit a policy and turn on \"Offer to the Snake App on devices\".")
                    : Tr.F($"This router's policies show here once {here} has been on its network with Snake on, or has reached it through the tunnel to it.");
            if (now?.Action == Words.RouterPolicy && !string.IsNullOrEmpty(now.RouterPolicy)) offered.Add(now.RouterPolicy!);
            foreach (var name in offered.Distinct())
            {
                Add(Tr.F($"The router's policy \"{name}\""), new Place { Action = Words.RouterPolicy, RouterPolicy = name });
                // The tunnels the router lets devices pick, known on its network, and the one picked before.
                var picks = status?.Home?.Key == key ? status.Home.Policies.FirstOrDefault(x => x.Name == name)?.Choices.ToList() ?? [] : [];
                if (now?.Action == Words.RouterPolicy && now.RouterPolicy == name && !string.IsNullOrEmpty(now.RouterTunnel) && picks.All(x => x.Tunnel != now.RouterTunnel))
                    picks.Add(new RouterChoice { Tunnel = now.RouterTunnel });
                foreach (var t in picks) Add(Tr.F($"The router's policy \"{name}\", tunnel {t.Label}"), new Place { Action = Words.RouterPolicy, RouterPolicy = name, RouterTunnel = t.Tunnel });
            }
        }
        Add(Tr.T("My tunnels, as away"), new Place { Action = Words.Tunnel });
        foreach (var r in config.Routers.Where(r => r.Key != key)) Add(Tr.F($"Via the router {r.Shown}"), new Place { Action = Words.Via, Via = r.Key });
        Add(Tr.T("Go out directly"), new Place { Action = Words.Direct });
        Add(Tr.T("Block"), new Place { Action = Words.Block });
        var at = places.FindIndex(x => (x?.Action ?? "") == (now?.Action ?? "") && (x?.Via ?? "") == (now?.Via ?? "") && (x?.RouterPolicy ?? "") == (now?.RouterPolicy ?? "") && (x?.RouterTunnel ?? "") == (now?.RouterTunnel ?? ""));
        if (at < 0 && now is { IsEmpty: false })
        {
            // A choice this list cannot offer (for example a router that was forgotten): keep it as it is.
            Add(Tr.T("Keep what the file says"), now);
            at = places.Count - 1;
        }
        // The same choice keeps what this app does not show of it.
        else if (at > 0) places[at] = now;
        // Says when the router does not use the picked tunnel (known on its network).
        void Explain()
        {
            var pl = places[Math.Max(0, box.SelectedIndex)];
            var rp = key is not null && status?.Home?.Key == key ? status.Home.Policies.FirstOrDefault(x => x.Name == pl?.RouterPolicy) : null;
            var pick = rp?.Choices.FirstOrDefault(x => x.Tunnel == pl?.RouterTunnel);
            box.Description = string.IsNullOrEmpty(pl?.RouterTunnel) || rp is null || pick?.Usable == true ? nothing
                : pick is null ? Tr.T("The router does not offer this tunnel any more. Its policy chooses the tunnel.")
                : Tr.T("This tunnel cannot be used now. The router's policy chooses another one until it works again.");
        }
        box.SelectionChanged += (_, _) => Explain();
        box.SelectedIndex = Math.Max(0, at);
        Explain();
        return (box, () => places[Math.Max(0, box.SelectedIndex)]);
    }

    /// Rules that can only be looked at here.
    public static TextBox RulesToRead(string rules)
    {
        var box = new TextBox
        {
            // Wrapped: nothing of a long line is out of sight.
            IsReadOnly = true, AcceptsReturn = true, TextWrapping = TextWrapping.Wrap, IsSpellCheckEnabled = false, MaxHeight = 260, HorizontalAlignment = HorizontalAlignment.Stretch,
            FontFamily = new Microsoft.UI.Xaml.Media.FontFamily("Cascadia Mono, Consolas"), FontSize = 13,
        };
        // After AcceptsReturn: a box for one line cuts the text at its first line.
        box.Text = rules;
        return box;
    }

    /// Controls that show what is set and cannot change it: a control in a
    /// disabled one is disabled too.
    public static ContentControl Off(UIElement content) => new()
    {
        Content = content, IsEnabled = false, HorizontalAlignment = HorizontalAlignment.Stretch, HorizontalContentAlignment = HorizontalAlignment.Stretch,
    };

    /// Leak protection of a router's policy: the router sets every option,
    /// so nothing is above it, and "the tunnel's own" server has a word.
    public static (StackPanel view, Func<(Leak leak, string? problem)> read) FollowedLeak(ClientConfig config, HelperStatus? status, Leak? own)
    {
        var set = new Leak().Over(own);
        set.Extra = own?.Extra;
        if (set.DnsServer == Words.DnsAnnounced) set.DnsServer = null;
        var (view, read) = LeakEditor(config, status, set, null, null);
        return (view, () =>
        {
            var (l, problem) = read();
            // Left at its default, an option stays set as the router has it.
            if (string.IsNullOrEmpty(l.DnsServer)) l.DnsServer = own?.DnsServer is null ? null : Words.DnsAnnounced;
            l.BlockDot ??= own?.BlockDot is null ? null : false;
            l.BlockDoh ??= own?.BlockDoh is null ? null : false;
            l.BlockQuic ??= own?.BlockQuic is null ? null : false;
            l.WebRtc ??= own?.WebRtc is null ? null : false;
            l.Ipv6 ??= own?.Ipv6 is null ? null : Words.Ipv6Tunnel;
            return (l, problem);
        });
    }

    /// A dialog wide enough for the editors.
    public static ContentDialog Dialog(XamlRoot root, string title, UIElement content, double width = 560)
    {
        var scroll = new ScrollViewer { Content = content, VerticalScrollBarVisibility = ScrollBarVisibility.Auto, Padding = new Thickness(0, 0, 16, 0) };
        if (content is FrameworkElement f) f.Width = width;
        var d = new ContentDialog
        {
            XamlRoot = root, Title = title, Content = scroll, PrimaryButtonText = Tr.T("Save"), CloseButtonText = Tr.T("Cancel"), DefaultButton = ContentDialogButton.Primary,
        };
        d.Resources["ContentDialogMaxWidth"] = width + 120;
        return d;
    }

    /// Runs save when the person presses the dialog's main button. A
    /// reason from save itself (something typed is wrong) keeps the dialog
    /// open and shows it. A change that is on its way (Saved.Behind) is on
    /// screen already, so the dialog closes at once; when the helper
    /// refuses it, a message says why and offers "Edit again", which shows
    /// this same dialog again with everything typed in it.
    /// Cancel and Esc ask before they drop what was typed or chosen.
    public static void OnSave(ContentDialog dialog, InfoBar problem, Func<Task<Saved>> save)
    {
        dialog.PrimaryButtonClick += (sender, args) => _ = Run(dialog, problem, args, save);
        string? first = null;
        dialog.Opened += (_, _) =>
        {
            // "Edit again" shows the same dialog: what counts is how it was at first.
            first ??= Typed(dialog.Content);
            dialog.Tag = null;
        };
        dialog.Closing += (_, args) =>
        {
            // Cancelled already: Esc only closed a part of the dialog.
            if (args.Cancel || ReferenceEquals(dialog.Tag, sure) || args.Result != ContentDialogResult.None || first is null || Typed(dialog.Content) == first) return;
            args.Cancel = true;
            // A dialog cannot open another one, so the question is in this one.
            problem.Tag ??= problem.Title;
            problem.Severity = InfoBarSeverity.Warning;
            problem.Title = Tr.T("Discard the changes?");
            problem.Message = Tr.T("What you changed here is not saved yet.");
            problem.ActionButton = Ui.Button(Tr.T("Discard Changes"), null, () => Close(dialog));
            problem.IsOpen = true;
            problem.StartBringIntoView();
        };
    }

    private static readonly object sure = new();

    /// Closes a dialog without the question about changes.
    public static void Close(ContentDialog dialog)
    {
        dialog.Tag = sure;
        dialog.Hide();
    }

    /// In the Tag of an element in a dialog: what it and everything in it
    /// hold, in place of its controls' own values. A control that only
    /// chooses what is shown holds nothing.
    public sealed class Holds(Func<string?> now)
    {
        public static Holds Nothing { get; } = new(() => null);
        public string? Now => now();
    }

    /// What the controls in a dialog hold, as text: tells whether something was changed.
    private static string Typed(object? content) => string.Join("\u001f", Ui.Inside(content, e => e.Tag is Holds).Select(c => c switch
    {
        { Tag: Holds h } => h.Now,
        TextBox { IsReadOnly: false } t => t.Text.Replace("\r\n", "\r").Replace('\n', '\r'),
        PasswordBox p => p.Password,
        ComboBox b => b.SelectedIndex.ToString(),
        RadioButtons r => r.SelectedIndex.ToString(),
        ToggleSwitch s => s.IsOn ? "on" : "off",
        // Its name too: ticked tunnels can change places.
        Microsoft.UI.Xaml.Controls.Primitives.ToggleButton t => $"{t.IsChecked} {t.Content as string}",
        _ => null,
    }).OfType<string>());

    /// Says why in the dialog's bar, or closes the bar (null).
    internal static void Say(InfoBar problem, string? why)
    {
        problem.Severity = InfoBarSeverity.Error;
        // The question took the title's place.
        if (problem.Tag is string title) problem.Title = title;
        problem.Tag = null;
        problem.ActionButton = null;
        problem.Message = why ?? "";
        problem.IsOpen = why is not null;
    }

    /// The same for the dialog's second button (Delete, Remove folder).
    public static void OnSecond(ContentDialog dialog, InfoBar problem, Func<Saved> save) =>
        dialog.SecondaryButtonClick += (sender, args) => _ = Run(dialog, problem, args, () => Task.FromResult(save()));

    private static async Task Run(ContentDialog dialog, InfoBar problem, ContentDialogButtonClickEventArgs args, Func<Task<Saved>> save)
    {
        var wait = args.GetDeferral();
        try
        {
            var saved = await save();
            // Refused before it was sent (nothing to save it on yet).
            var said = saved.Sending is { IsCompletedSuccessfully: true } done ? done.Result : saved.Problem;
            Say(problem, said);
            args.Cancel = said is not null;
            if (said is null && saved.Sending is { } sending) _ = Follow(dialog, problem, saved, sending);
        }
        finally
        {
            wait.Complete();
        }
    }

    /// Waits for the helper's answer to a closed dialog's change.
    private static async Task Follow(ContentDialog dialog, InfoBar problem, Saved saved, Task<string?> sending)
    {
        // While it was open its title may have said that a question waited.
        var title = dialog.Title;
        if (await sending is not { } why) return;
        if (!await Ui.Refused(dialog.XamlRoot, saved.Title, Tr.F($"{saved.What} was undone. {why}"))) return;
        Say(problem, why);
        dialog.Title = Ui.WithoutAsk(title);
        await Ui.InTurn(dialog);
    }

    public static InfoBar Problem() => new() { Severity = InfoBarSeverity.Error, IsClosable = false, IsOpen = false, Title = Tr.T("Could not save") };
}

/// What a dialog's save gives back: a problem that keeps the dialog open,
/// nothing (done), or a change already on screen that is still being saved.
public readonly record struct Saved(string? Problem, Task<string?>? Sending = null, string What = "", string Title = "")
{
    public static implicit operator Saved(string? problem) => new(problem);

    /// what: "Saving “Work”", for the message when it is refused.
    public static Saved Behind(AppModel model, string what, Task<string?> sending) => new(null, sending, what, model.NotSaved);
}
