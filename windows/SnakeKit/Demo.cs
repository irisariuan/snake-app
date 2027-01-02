namespace SnakeKit;

/// A stand-in helper with sample data, for screenshots and for trying
/// the app without the helper (SNAKE_DEMO=1).
public sealed partial class DemoHelper : IHelperApi
{
    /// A snakey tunnel's settings as the helper makes them from an invite
    /// (keys shortened).
    public const string SnakeyConf = """
        {
          "name": "laptop",
          "pin": "sha256:X1ya0H5jA9zXyW0Iq8mO1hYw3c9xT0bVf2nKp7rL4sE",
          "cert": "-----BEGIN CERTIFICATE-----\n…",
          "key": "-----BEGIN PRIVATE KEY-----\n…",
          "server_pin": "sha256:C30s4bN5dF8gJ4lQ6eA0uI2oP7vXkHx2mKc0pV7rT9s",
          "quic": { "addr": "lab.example.org:443", "knock_key": "…" },
          "ws": { "url": "wss://lab.example.org/s" },
          "mamba": { "addr": "lab.example.org:7443", "server_key": "…", "key": "…", "pub": "q8mO1hYw3c9xT0bVf2nKp7rL4sD6uE1gH5jA9zXyW0I=" }
        }

        """;

    private const string RouterKey = "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=";
    private const string OfficeKey = "q83vEjRWeJCrze8SNFZ2mJy63P7+ykNlDhUTvRh8xLo=";
    private ClientConfig cfg;
    private bool stopped;
    private PauseStatus? paused;

    public DemoHelper()
    {
        cfg = new ClientConfig
        {
            Mode = Mode.Connected,
            Routers =
            [
                new RouterLink { Key = RouterKey, Name = "Home", Group = "Home", Tags = ["family", "fibre"], Tunnel = "home", Offered = ["Tokyo Apps", "Work"] },
                new RouterLink { Key = OfficeKey, Name = "Office", Group = "Office", Offered = ["Guests"] },
            ],
            Folders = [new Folder { Name = "Work" }, new Folder { Name = "Meetings", Parent = "Work" }],
            UseExits = true,
            Exits =
            [
                new Exit { Id = "e1", Name = "Tokyo first", Tunnels = ["tokyo", "home"], KillSwitch = true, Leak = new Leak { BlockDot = true, BlockDoh = true, BlockQuic = true, WebRtc = true } },
                new Exit { Id = "e2", Name = "Home: Tokyo Apps", Kind = ExitKind.Router, Router = RouterKey, RouterPolicy = "Tokyo Apps", Tunnels = ["tokyo"], KillSwitch = true, Leak = new Leak { BlockDot = true } },
                new Exit { Id = "e3", Name = "Office", Tunnels = ["office"], Leak = new Leak { DnsServer = "10.20.0.53" }, Extra = new() { ["uid"] = System.Text.Json.JsonSerializer.SerializeToElement("sample-e3") }, Missing = Environment.GetEnvironmentVariable("SNAKE_OPEN") == "sync-on" ? Lacking : [] },
                new Exit { Id = "e4", Name = "Home router", Kind = ExitKind.Router, Router = RouterKey, Fallback = Words.FallbackBlock, KillSwitch = true },
            ],
            Profiles =
            [
                new Profile { Id = 1, Name = "Everyday", Policies = [1, 2, 4, 3, 5] },
                new Profile { Id = 2, Name = "At home", Routers = [RouterKey], Policies = [1, 3], Exits = new() { [1] = "e2" } },
            ],
            DefaultProfile = 1,
            Tunnels =
            [
                new Tunnel { Id = "home", Name = "Home", Conf = "[Interface]\n" },
                new Tunnel { Id = "tokyo", Name = "Tokyo", Conf = "[Interface]\n" },
                new Tunnel { Id = "office", Name = "Office", Type = TunnelType.OpenVPN, Conf = "client\nauth-user-pass\n", Username = "alice", Password = "secret" },
                new Tunnel { Id = "lab", Name = "Lab", Type = TunnelType.Snakey, Conf = SnakeyConf },
            ],
            Mitm = SampleInterception(),
            MitmLists = SampleMitmLists(),
            Extensions = SampleExtensions(),
            RuleLists =
            [
                new RuleList { Name = "Trackers", Source = "https://lists.example.org/trackers.rules", Domains = ["# Made by example.org", "ads.example.com", "*.track.example.net"], Cidrs = ["203.0.113.0/24"] },
                new RuleList { Name = "Video sites", Domains = ["video.example", "**.stream.example"], Asns = [64496] },
            ],
            Policies =
            [
                new Policy
                {
                    Id = 1, Name = "Browsers", Exit = "e1",
                    Apps = [@"children:C:\Program Files\Google\Chrome\Application", "name:msedge"],
                    Mitm = ["example.com", "!bank.example.com", "news.example", "drop:news.example/ads"], Content = SampleContent(), MitmLists = ["No Ads in Pages"],
                },
                new Policy { Id = 2, Name = "Work sites", Folder = "Work", Exit = "e3", MitmAuto = true, Domains = ["example.org", "*.example.net", "redirect:old.example.com;to:new.example.com"], Cidrs = ["10.20.0.0/16"], Asns = [64500], Lists = ["Video sites"] },
                new Policy { Id = 13, Name = "Waits", Exit = "e1", MitmHeld = true, Domains = ["@rules 2.1", "example.org", "@place mitm {", "  shop.example/ads -> drop", "}"] },
                .. (Environment.GetEnvironmentVariable("SNAKE_TWO") == "1" ? new[] { new Policy { Id = 14, Name = "Streaming", Exit = "e1", MitmHeld = true, Domains = ["stream.example"], Mitm = ["stream.example"] } } : []),
                new Policy { Id = 4, Name = "Work tools", Folder = "Meetings", Exit = "e4", Apps = ["name:/^teams.*$/"] },
                new Policy { Id = 3, Name = "No updates on hotspot", Enabled = false, Exit = Exit.BlockId, Apps = ["name:MoUsoCoreWorker"] },
                new Policy { Id = 5, Name = "Everything else", Exit = "e1", AllTraffic = true, Cidrs = ["192.168.50.0/24"] },
            ],
        };
        // Each profile keeps its own switches ("No updates on hotspot",
        // switched off, leaves both profiles).
        cfg.AdoptProfileSwitches();
    }

    private ProfileStatus? RunningProfile()
    {
        var home = Home();
        var (p, why) = cfg.ProfileAt(home.State == HomeStatus.Home ? home.Key : null);
        return p is null ? null : new ProfileStatus { Id = p.Id, Name = p.Name, Why = why };
    }

    private HomeStatus Home()
    {
        if (stopped) return new HomeStatus();
        var h = new HomeStatus
        {
            State = HomeStatus.Found, Router = "192.168.50.1", Key = RouterKey, Fingerprint = "3b6a 27bc ceb6 a42d", Version = "v2.1.0",
            Policies =
            [
                new RouterPolicy { Id = 4, Name = "Tokyo Apps", Tag = 27, Tunnels = ["wgc1", "wgc3"], Restricted = false, Choices = [new RouterChoice { Tunnel = "wgc3", Name = "Osaka", Active = "wgc3" }] },
                new RouterPolicy { Id = 6, Name = "Work", Tag = 5, Tunnels = ["wgc2", "wgc1"], Restricted = true },
            ],
        };
        var saved = cfg.Routers.FirstOrDefault(r => r.Key == RouterKey);
        if (saved is null) return h;
        h.State = HomeStatus.Home;
        h.Name = saved.Name;
        h.Group = saved.Group;
        h.Marking = "register";
        var offered = h.Policies.Select(p => p.Name).ToHashSet();
        h.Missing = cfg.Exits.Where(e => e.Router == RouterKey).Select(e => e.RouterPolicy).Where(n => !string.IsNullOrEmpty(n) && !offered.Contains(n!)).Select(n => n!).Distinct().ToList();
        return h;
    }

    public Task<HelperStatus> StatusAsync(CancellationToken ct = default) => Task.FromResult(new HelperStatus
    {
        // First: it can add a profile.
        Follows = Follows(),
        Version = "demo", Features = ["hiss", "hiss_mitm", "hiss_extensions", "named_stars", "site_groups", "mitm_accept", "exits", "country", "selection", "selection_speed", "dns_protocol", "own_dns", "dns_lists", "sniff_sni", "drop_mode", "webrtc", "mitm", "mitm_rules", "mitm_activity", "mitm_requests", "policy_mitm", "mitm_ech", "open_ech", "fake", "mitm_edit", "mitm_where", "mitm_rewrite", "mitm_rewrite_site", "mitm_again", "mitm_answers", "keep_bodies", "all_private", "path", "follow_router", "follow_own", "extensions", "extensions_watch", "extensions_timer", "extensions_websocket", "policy_content", "mitm_lists", "mitm_try", "mitm_auto", "browser_pages"], Mode = cfg.Mode, Interface = stopped ? "" : "Snake", OpenVPN = true, Snakey = true, Stopped = stopped ? true : null, Home = Home(), Profile = RunningProfile(),
        Paused = stopped || paused?.Until < DateTimeOffset.Now ? null : paused,
        Tunnels = stopped ? [] : cfg.Tunnels.Select(t => new TunnelStatus
        {
            Id = t.Id, Name = t.Name, Type = t.Type, Running = t.Enabled, Protocol = t.Type == TunnelType.Snakey && t.Enabled ? "Mamba" : null,
            Health = health.GetValueOrDefault(t.Id), LastHandshake = t.Enabled ? DateTimeOffset.Now.AddSeconds(-42) : null, Rx = 48234567, Tx = 3912345,
        }).ToList(),
        Stats = stopped ? new Totals() : new Totals { Direct = 1284, Tunnel = 342, Blocked = 17, Failed = 2, Dns = 911 },
        Policies = stopped ? null : DemoWays(),
        ConfigRevision = stopped ? null : Revision,
    });

    /// Sample live ways in the helper's phrases (snake-core daemon/way.go).
    private List<PolicyWay> DemoWays()
    {
        var home = Home();
        var at = home.State == HomeStatus.Home ? home.Key : null;
        var running = RunningProfile()?.Id;
        PolicyWay W(Policy p, string state, string text) => new() { Id = p.Id, State = state, Text = text };
        return cfg.Policies.Select(policy =>
        {
            var p = cfg.Effective(policy, running);
            if (!cfg.FolderOn(p) || !cfg.SwitchOn(p.Id, running)) return W(p, "off", "Off");
            var rp = at is null ? null : p.AtRouters?.GetValueOrDefault(at)?.RouterPolicy;
            if (!string.IsNullOrEmpty(rp))
                return p.Id == 1 ? W(p, "server", $"Connected straight to the server of \u201c{rp}\u201d")
                    : W(p, "router", $"Connected through router \u201c{home.Name}\u201d to \u201c{rp}\u201d");
            return p.Kind switch
            {
                PolicyKind.Block => W(p, "block", "Blocked"),
                PolicyKind.Direct => W(p, "direct", "Not tunnelled"),
                PolicyKind.Via => W(p, "router", $"Connected through router \u201c{cfg.RouterName(p.Via)}\u201d"),
                _ => p.Tunnels.FirstOrDefault() is { } t
                    ? W(p, "tunnel", $"Connected to tunnel \u201c{cfg.Tunnels.FirstOrDefault(x => x.Id == t)?.Name ?? t}\u201d")
                    : W(p, "block", "Blocked: no tunnel is chosen"),
            };
        }).ToList();
    }

    public Task<HelperStatus> StartAsync(CancellationToken ct = default) { stopped = false; return StatusAsync(ct); }

    public Task<HelperStatus> StopAsync(CancellationToken ct = default) { stopped = true; paused = null; return StatusAsync(ct); }

    public Task<HelperStatus> PauseAsync(int minutes, CancellationToken ct = default)
    {
        paused = new PauseStatus { Until = minutes > 0 ? DateTimeOffset.Now.AddMinutes(minutes) : null };
        return StatusAsync(ct);
    }

    public Task<RulesCheck> CheckRulesAsync(string text, string mode, string? apps, int? cursor, CancellationToken ct = default)
    {
        var got = Hiss.Same(text, WorkInHiss) ? WorkColours() : RulesText.Local(text, mode, cursor);
        got.Mitm = Hiss.Count(Hiss.Places(text.Split('\n')).Mitm);
        return Task.FromResult(got);
    }

    // "Work sites" in version 2, as the helper converts and colours it.
    private const string WorkInHiss = "@rules 2\nexample.org\n*.example.net\nold.example.com -> redirect(new.example.com)\nAS64500\n10.20.0.0/16\n";

    private static RulesCheck WorkColours()
    {
        static RuleLine Line(int line, params (int Start, int Len, string Kind)[] parts) =>
            new() { Line = line, Kind = "rule", Parts = [.. parts.Select(p => new RulePart { Start = p.Start, Len = p.Len, Kind = p.Kind })] };
        return new RulesCheck
        {
            Lines =
            [
                Line(1, (0, 8, RulePart.Keyword)), Line(2, (0, 11, RulePart.Domain)), Line(3, (0, 13, RulePart.Domain)),
                Line(4, (0, 15, RulePart.Domain), (16, 2, RulePart.Operator), (19, 8, RulePart.Action), (27, 1, RulePart.Operator), (28, 15, RulePart.Domain), (43, 1, RulePart.Operator)),
                Line(5, (0, 7, RulePart.Number)), Line(6, (0, 12, RulePart.Number)),
            ],
        };
    }

    public Task<string> FormatRulesAsync(string text, CancellationToken ct = default) => Task.FromResult(text);

    /// Only the sample policy's rules; the others would need the real helper.
    public Task<ConvertedRules> ConvertRulesAsync(RulesToConvert rules, CancellationToken ct = default) =>
        Hiss.Is(rules.Text) ? Task.FromResult(new ConvertedRules { Apps = rules.Apps, Text = rules.Text })
            : rules.Mode == RulesText.ModeIntercept ? Task.FromResult(TabInHiss(rules.Text))
            : rules.Text.Contains("redirect:old.example.com", StringComparison.Ordinal)
                ? Task.FromResult(new ConvertedRules { Apps = rules.Apps, Text = WorkInHiss })
                : throw new HelperException("Sample data has only the rules of “Work sites” in version 2.");

    /// Only puts both in one text.
    public Task<UpgradedRules> UpgradeRulesAsync(string text, string tab, CancellationToken ct = default)
    {
        var tabRules = Hiss.Lines(Hiss.WithoutHeader(tab)).FindAll(l => l.Trim().Length > 0);
        List<string> all = [Hiss.Newest, .. Hiss.Lines(Hiss.WithoutHeader(text)).FindAll(l => l.Length > 0)];
        return Task.FromResult(new UpgradedRules { Text = string.Join("\n", tabRules.Count == 0 ? all : Hiss.WithMitm(all, tabRules, out _)) + "\n" });
    }

    public Task<HelperStatus> RestartTunnelAsync(string id, CancellationToken ct = default) =>
        cfg.Tunnels.Any(t => t.Id == id) ? StatusAsync(ct) : throw new HelperException($"no tunnel \"{id}\"");

    /// A router and two servers behind it, for policies, exits and snakey tunnels.
    public async Task<NetworkPath> PathAsync(string query, CancellationToken ct = default)
    {
        await Task.Delay(400, ct);
        var id = Uri.UnescapeDataString(query[(query.IndexOf('=') + 1)..]);
        var way = query.StartsWith("policy=") ? DemoWays().Find(w => w.Id.ToString() == id) : null;
        if (way is { State: "off" or "block" or "direct" }) return new NetworkPath { Text = way.Text };
        var exit = query.StartsWith("exit=") ? cfg.Exits.Find(e => e.Id == id) : null;
        var tunnel = exit is not null ? (exit.Kind == ExitKind.Tunnels ? cfg.Tunnels.Find(t => t.Id == exit.Tunnels.FirstOrDefault()) : null)
            : way is null ? cfg.Tunnels.Find(t => t.Id == id)
            : way.State == "tunnel" ? cfg.Tunnels.Find(t => way.Text.Contains($"\u201c{t.Name}\u201d")) : null;
        var text = way?.Text ?? (exit is not null && tunnel is null ? "Connected straight to the server of \u201cTokyo Apps\u201d" : $"Connected to tunnel \u201c{tunnel?.Name}\u201d");
        if (tunnel is not null && tunnel.Type != TunnelType.Snakey)
            return new NetworkPath { Text = text, Hops = [new PathHop { Kind = tunnel.Type, Name = tunnel.Name, State = "passed", Ms = 23, Notes = ["This kind of tunnel does not say what comes after its server."] }] };
        var fast = tunnel is null || tunnel.FastHop == true;
        return new NetworkPath
        {
            Text = text,
            Hops =
            [
                fast ? new PathHop { Kind = "router", Name = tunnel?.Name ?? "Home", State = "skipped" }
                    : new PathHop { Kind = "router", Name = tunnel!.Name, State = "passed", Ms = 12, Protocol = "Mamba", CanSkip = true, Notes = ["Fast hop can skip it. It is off for this tunnel."] },
                fast ? new PathHop { Kind = "server", Name = "Tokyo", State = "straight", Ms = 41, Protocol = "Mamba" } : new PathHop { Kind = "server", Name = "Tokyo", State = "passed" },
                new PathHop { Kind = "server", Name = "Osaka", State = "passed", Notes = ["This device cannot connect straight to it: passes are off here for \u201cTokyo\u201d."] },
            ],
        };
    }

    /// What the checks found so far.
    private readonly Dictionary<string, TunnelHealth> health = [];

    public async Task<TunnelHealth> CheckTunnelAsync(string id, CancellationToken ct = default)
    {
        await Task.Delay(700, ct);
        return health[id] = new TunnelHealth { Ok = true, RttMs = 23, ExitIp = "203.0.113.9", Country = "JP" };
    }

    public Task<List<LogLine>> LogsAsync(long after, CancellationToken ct = default)
    {
        string[] said = ["routing started through Snake in 41ms (interface and routes 22ms); tunnels connect in the background", "tunnel home: ready after 312ms", "connected mode: home", "network changed: refreshing 2 tunnel(s)"];
        return Task.FromResult(said.Select((text, i) => new LogLine { Seq = i + 1, Time = DateTimeOffset.Now.AddSeconds((i - 4) * 75), Text = text }).Where(l => l.Seq > after).ToList());
    }

    public Task<LookupAnswer> LookupAsync(LookupQuestion q, CancellationToken ct = default) => Task.FromResult(new LookupAnswer
    {
        Server = q.Server.Length > 0 ? q.Server : cfg.Tunnels.Any(t => t.Id == q.Via) ? "10.0.0.1:53" : "192.168.50.1:53",
        Via = q.Via.Length > 0 ? q.Via : LookupQuestion.Direct, Rcode = "NOERROR", TookMs = 18,
        Records = q.Type == "A" ? [new() { Section = "answer", Name = q.Name, Type = "A", Ttl = 300, Data = "203.0.113.7" }] : [],
    });

    /// Reads .rules files and simple AdBlock lines.
    public Task<RuleListImport> ReadListAsync(string text, CancellationToken ct = default)
    {
        var lines = text.Split('\n').Select(l => l.Trim()).ToList();
        var got = new RuleListImport();
        got.List.Name = lines.Find(l => l.StartsWith("@name "))?[6..] ?? "";
        var rules = lines.Where(l => !l.StartsWith('@')).Select(l => l.StartsWith("||") && l.EndsWith('^') ? l[2..^1] : l);
        return got.List.SetText(string.Join("\n", rules)) is { } problem ? throw new HelperException(problem) : Task.FromResult(got);
    }

    public Task<string> ListTextAsync(RuleList list, CancellationToken ct = default) =>
        Task.FromResult($"# snake rules v1\n@name {list.Name}\n\n{list.Text()}\n");

    /// Sample data: nothing to restart.
    public Task RestartHelperAsync(CancellationToken ct = default) => Task.CompletedTask;

    public Task<HelperStatus> ResumeAsync(CancellationToken ct = default) { paused = null; return StatusAsync(ct); }

    public Task<SnakeyImport> SnakeyImportAsync(string invite, string deviceName, CancellationToken ct = default)
    {
        if (!invite.Trim().StartsWith("snakey-invite:")) throw new HelperException("that is not a snakey invite (it starts with snakey-invite:)");
        return Task.FromResult(new SnakeyImport { Conf = SnakeyConf.Replace("sha256:C30s4bN5dF8gJ4lQ6eA0uI2oP7vXkHx2mKc0pV7rT9s", ServerPin), Pin = "sha256:X1ya0H5jA9zXyW0Iq8mO1hYw3c9xT0bVf2nKp7rL4sE", MambaKey = "q8mO1hYw3c9xT0bVf2nKp7rL4sD6uE1gH5jA9zXyW0I=" });
    }

    public async Task<List<PairServer>> PairNearbyAsync(CancellationToken ct = default)
    {
        await Task.Delay(600, ct);
        return [new PairServer { Name = "home-router", Addr = "192.168.50.1:7445" }, new PairServer { Name = "lab", Addr = "192.168.50.20:7445" }];
    }

    public async Task<PairJoin> PairJoinAsync(string where, string deviceName, CancellationToken ct = default)
    {
        await Task.Delay(500, ct);
        if (Snakey.PairTarget(where) is null) throw new HelperException("enter the server's address, or scan its QR code");
        if (where.Contains("unreachable")) throw new HelperException($"could not reach {where}");
        // "older": a server that compares icons.
        return where.Contains("older") ? new PairJoin { Id = "demo", Icons = PairIcons(0, 9, 21, 28, 37, 48, 62) } : new PairJoin { Id = "demo", Enter = true };
    }

    private static List<PairJoin.Icon> PairIcons(params int[] numbers) =>
        numbers.Select(n => new PairJoin.Icon { N = n, Name = PairingIcons.All[n].Name }).ToList();

    /// Any icons are right.
    public async Task<PairResult> PairAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default)
    {
        await Task.Delay(800, ct);
        if (answer == PairAnswer.Stop) return new PairResult { Error = "the icons differed, so nothing was paired" };
        return new PairResult { Conf = SnakeyConf, Pin = "sha256:X1ya0H5jA9zXyW0Iq8mO1hYw3c9xT0bVf2nKp7rL4sE", MambaKey = "q8mO1hYw3c9xT0bVf2nKp7rL4sD6uE1gH5jA9zXyW0I=", Listed = Environment.MachineName };
    }

    private static List<CopyPolicy> Copyable =>
    [
        new CopyPolicy { Name = "Tokyo Apps", Enabled = true, Tunnels = ["Tokyo"], Domains = ["netflix.com", "*.nflxvideo.net"] },
        new CopyPolicy { Name = "Work", Enabled = true, Tunnels = ["wgc2"], Cidrs = ["10.20.0.0/16"] },
    ];

    /// Any four icons are the right ones, but not four times the first.
    public Task<RouterCopies> CopiesAsync(IReadOnlyList<int>? icons = null, CancellationToken ct = default)
    {
        var c = new RouterCopies { Router = "Home", Key = RouterKey };
        if (icons is null) c.Enter = 4;
        else if (icons.Count != 4 || icons.All(n => n == 0))
        {
            c.Enter = 4;
            c.Problem = "those are not the icons the router shows: check them and their order, and enter them again";
        }
        else
        {
            c.Id = "demo";
            c.Policies = Copyable;
        }
        return Task.FromResult(c);
    }

    public Task<List<Policy>> CopyAsync(List<string> names, string? id = null, CancellationToken ct = default)
    {
        var next = cfg.NextPolicyId();
        return Task.FromResult(Copyable.Where(p => names.Count == 0 || names.Contains(p.Name)).Select(p => new Policy
        {
            Id = next++, Name = p.Name, Enabled = p.Enabled, Folder = "Home", Domains = p.Domains, Asns = p.Asns, Cidrs = p.Cidrs,
            Tunnels = cfg.Tunnels.Where(t => p.Tunnels.Contains(t.Name)).Select(t => t.Id).ToList(),
        }).ToList());
    }

    public Task<HelperStatus> CheckHomeAsync(CancellationToken ct = default) => StatusAsync(ct);

    /// Counts the changes of the settings, as the helper does.
    private int revision = 1;
    private string Revision => $"sample-{revision}";

    public Task<ClientConfig> ConfigAsync(CancellationToken ct = default)
    {
        var c = cfg.Copy();
        c.Revision = Revision;
        return Task.FromResult(c);
    }

    public async Task<HelperStatus> SetConfigAsync(ClientConfig config, CancellationToken ct = default)
    {
        if (config.Revision is { } from && from != Revision) throw new HelperException("the settings changed meanwhile: read them again and redo the change");
        var ids = config.Tunnels.Select(t => t.Id).ToHashSet();
        foreach (var p in config.Policies)
        {
            // Of a policy that was copied. The helper makes exits of more.
            if (config.UseExits == true && p.From is null && string.IsNullOrEmpty(p.Exit) && p.Tunnels is [var only]) p.Exit = Exit.OnlyTunnel(only);
        }
        config.SettleExits();
        foreach (var (name, p) in config.Policies.Select(p => (p.Name, config.Effective(p, null))).Where(x => x.Item2.Kind == PolicyKind.Tunnel))
        {
            if (p.Tunnels.Count == 0) throw new HelperException($"policy \"{name}\": no tunnel chosen");
            foreach (var t in p.Tunnels.Where(t => !ids.Contains(t))) throw new HelperException($"policy \"{name}\": unknown tunnel \"{t}\"");
        }
        cfg = config.Copy();
        cfg.Revision = null;
        revision++;
        var s = await StatusAsync(ct);
        s.Revision = Revision;
        return s;
    }

    /// Records keep their times between reads, as the real helper's do.
    private readonly DateTimeOffset started = DateTimeOffset.Now;

    /// Connections opened since the start: one more at each read, for the
    /// picture of rows that stay in place (SNAKE_OPEN=row-stays).
    private readonly List<FlowRecord> opened = [];

    public Task<List<FlowRecord>> RecordsAsync(CancellationToken ct = default)
    {
        var now = started;
        if (Environment.GetEnvironmentVariable("SNAKE_OPEN") == "row-stays")
            opened.Add(new() { Time = DateTimeOffset.Now, Network = "tcp", App = new AppInfo { Pid = 9120, Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" },
                Dst = $"198.51.100.{opened.Count + 1}:443", Name = $"new-{opened.Count + 1}.example.net", Verdict = new Verdict { Action = "direct" }, Via = "direct" });
        FlowRecord Rec(int secondsAgo, string net, AppInfo app, string dst, string? name, Verdict v, string via, string? error = null, string? way = null, bool? straight = null) =>
            new() { Time = now.AddSeconds(-secondsAgo), Network = net, App = app, Dst = dst, Name = name, Verdict = v, Via = via, Error = error, Way = way, Straight = straight, TookMs = secondsAgo * 137 };
        FlowRecord Ask(int secondsAgo, AppInfo app, string name, Verdict v, string via, params string[] answers) =>
            new() { Time = now.AddSeconds(-secondsAgo), Network = "udp", App = app, Dst = "198.18.0.2:53", Name = name, Verdict = v, Via = via, Lookup = true, Answers = answers.Length > 0 ? [.. answers] : null, TookMs = secondsAgo + 4 };
        List<FlowRecord> all =
        [
            Ask(41, new AppInfo { Pid = 1680, Path = @"C:\Windows\System32\svchost.exe" }, "github.com", new Verdict { Action = "direct" }, "direct", "140.82.112.3"),
            Ask(13, new AppInfo { Pid = 977, Path = @"C:\Windows\System32\curl.exe" }, "example.org",
                new Verdict { Action = "tunnel", Policy = 2, PolicyName = "Work sites", Tunnels = ["home"], Rule = "example.org", Matched = true }, "home", "93.184.215.14", "2606:2800:21f:cb07:6820:80da:af6b:8b2c"),
            Ask(31, new AppInfo { Pid = 9120, Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, "github.com",
                new Verdict { Action = "router", Policy = 1, PolicyName = "Browsers", RouterPolicy = "Tokyo Apps", Place = "Home", Rule = "app", Matched = true }, "direct", "140.82.112.3"),
            Ask(1, new AppInfo { Pid = 9120, Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, "use-application-dns.net",
                new Verdict { Action = "block", Rule = "leak:doh", Matched = false }, "block"),
            Rec(30, "tcp", new AppInfo { Pid = 9120, Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, "140.82.112.3:443", "github.com",
                new Verdict { Action = "router", Policy = 1, PolicyName = "Browsers", RouterPolicy = "Tokyo Apps", Place = "Home", Rule = "app", Matched = true }, "router:Tokyo Apps",
                way: "Connected straight to the server of \u201cTokyo Apps\u201d", straight: true),
            new() { Time = now.AddSeconds(-29), Network = "tcp", App = new AppInfo { Pid = 9120, Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" },
                Dst = "[2606:50c0:8000::153]:443", Name = "github.com", Via = "router:Tokyo Apps", Abandoned = true,
                Verdict = new Verdict { Action = "router", Policy = 1, PolicyName = "Browsers", RouterPolicy = "Tokyo Apps", Place = "Home", Rule = "app", Matched = true } },
            new() { Time = now.AddSeconds(-14), Network = "tcp", App = new AppInfo { Pid = 9120, Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" },
                Dst = "203.0.113.40:443", Name = "news.example", Via = "tokyo", Way = "Connected to tunnel \u201cTokyo\u201d", TookMs = 95, Intercepted = true, Conn = 1,
                Verdict = new Verdict { Action = "tunnel", Policy = 1, PolicyName = "Browsers", Tunnels = ["tokyo", "home"], KillSwitch = true, Rule = "app", Matched = true } },
            Rec(12, "tcp", new AppInfo { Pid = 977, Path = @"C:\Windows\System32\curl.exe", ParentPids = [6120, 4388], Parents = [@"C:\Program Files\PowerShell\7\pwsh.exe", @"C:\Program Files\WindowsApps\Microsoft.WindowsTerminal\WindowsTerminal.exe"] },
                "93.184.215.14:443", "example.org",
                new Verdict { Action = "tunnel", Policy = 2, PolicyName = "Work sites", Tunnels = ["home"], Rule = "example.org", Matched = true }, "home",
                way: "Connected to tunnel \u201cHome\u201d"),
            Rec(5, "tcp", new AppInfo { Pid = 5021, Path = @"C:\Windows\System32\MoUsoCoreWorker.exe" }, "20.190.160.20:443", "login.live.com",
                new Verdict { Action = "block", Policy = 3, PolicyName = "No updates on hotspot", Rule = "app", Matched = true }, "block", way: "Blocked"),
            Rec(2, "tcp", new AppInfo { Pid = 9120, Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, "[2606:4700::6810:84e5]:443", "example.com",
                new Verdict { Action = "tunnel", Policy = 1, PolicyName = "Browsers", Tunnels = ["tokyo", "home"], KillSwitch = true, Rule = "app", Matched = true }, "block",
                "no tunnel is usable and the kill switch is on (tokyo has no IPv6 address; home has no IPv6 address)"),
        ];
        // The helper sends them oldest first.
        return Task.FromResult(all.Concat(opened).OrderBy(r => r.Time).ToList());
    }

    public Task<Verdict> TestAsync(string appPath, string name, string address, CancellationToken ct = default)
    {
        if (appPath.Length == 0 && name.Length == 0 && address.Length == 0) throw new HelperException("give a name, an address or an app");
        return Task.FromResult(new Verdict { Action = "tunnel", Policy = 2, PolicyName = "Work sites", Tunnels = ["home"], Rule = "example.org", Matched = true });
    }
}
