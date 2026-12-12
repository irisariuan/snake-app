namespace SnakeKit;

/// A stand-in helper with sample data, for screenshots and for trying
/// the app without the helper (SNAKE_DEMO=1).
public sealed class DemoHelper : IHelperApi
{
    private const string RouterKey = "O2onvM62pC1io6jQKm8Nc2UyFXcd4kOmOsBIoYtZ2ik=";
    private ClientConfig cfg;

    public DemoHelper()
    {
        cfg = new ClientConfig
        {
            Mode = Mode.Connected,
            Router = new RouterLink { Key = RouterKey, Name = "Home" },
            Tunnels =
            [
                new Tunnel { Id = "home", Name = "Home", Conf = "[Interface]\n" },
                new Tunnel { Id = "tokyo", Name = "Tokyo", Conf = "[Interface]\n" },
                new Tunnel { Id = "office", Name = "Office", Type = TunnelType.OpenVPN, Conf = "client\nauth-user-pass\n", Username = "alice", Password = "secret" },
            ],
            Policies =
            [
                new Policy
                {
                    Id = 1, Name = "Browsers", Tunnels = ["tokyo", "home"], KillSwitch = true, RouterPolicy = "Tokyo Apps",
                    Apps = [@"C:\Program Files\Google\Chrome\Application", "name:msedge"],
                },
                new Policy { Id = 2, Name = "Work sites", Tunnels = ["home"], KillSwitch = false, Domains = ["example.org", "*.example.net"], Cidrs = ["10.20.0.0/16"] },
                new Policy { Id = 3, Name = "No updates on hotspot", Enabled = false, Action = "block", Apps = ["name:MoUsoCoreWorker"] },
            ],
        };
    }

    private HomeStatus Home()
    {
        if (cfg.Mode != Mode.Connected) return new HomeStatus();
        var h = new HomeStatus
        {
            State = HomeStatus.Found, Router = "192.168.50.1", Key = RouterKey, Fingerprint = "3b6a 27bc ceb6 a42d", Version = "v1.4.0",
            Policies =
            [
                new RouterPolicy { Id = 4, Name = "Tokyo Apps", Tag = 27, Tunnels = ["wgc1"], Restricted = false },
                new RouterPolicy { Id = 6, Name = "Work", Tag = 5, Tunnels = ["wgc2", "wgc1"], Restricted = true },
            ],
        };
        if (cfg.Router?.Key != RouterKey) return h;
        h.State = HomeStatus.Home;
        h.Marking = "register";
        var offered = h.Policies.Select(p => p.Name).ToHashSet();
        h.Missing = cfg.Policies.Select(p => p.RouterPolicy).Where(n => !string.IsNullOrEmpty(n) && !offered.Contains(n!)).Select(n => n!).Distinct().ToList();
        return h;
    }

    public Task<HelperStatus> StatusAsync(CancellationToken ct = default) => Task.FromResult(new HelperStatus
    {
        Version = "demo", Mode = cfg.Mode, Interface = "Snake", OpenVPN = true, Home = Home(),
        Tunnels = cfg.Tunnels.Select(t => new TunnelStatus
        {
            Id = t.Id, Name = t.Name, Type = t.Type, Running = t.Enabled,
            LastHandshake = t.Enabled ? DateTimeOffset.Now.AddSeconds(-42) : null, Rx = 48234567, Tx = 3912345,
        }).ToList(),
        Stats = new Totals { Direct = 1284, Tunnel = 342, Blocked = 17, Failed = 2, Dns = 911 },
    });

    public Task<HelperStatus> CheckHomeAsync(CancellationToken ct = default) => StatusAsync(ct);

    public Task<ClientConfig> ConfigAsync(CancellationToken ct = default) => Task.FromResult(cfg.Copy());

    public Task<HelperStatus> SetConfigAsync(ClientConfig config, CancellationToken ct = default)
    {
        var ids = config.Tunnels.Select(t => t.Id).ToHashSet();
        foreach (var p in config.Policies.Where(p => p.Kind == PolicyKind.Tunnel))
        {
            if (p.Tunnels.Count == 0 && config.Mode == Mode.Connected && !string.IsNullOrEmpty(p.RouterPolicy)) continue;
            if (p.Tunnels.Count == 0) throw new HelperException($"policy \"{p.Name}\": no tunnel chosen");
            foreach (var t in p.Tunnels.Where(t => !ids.Contains(t))) throw new HelperException($"policy \"{p.Name}\": unknown tunnel \"{t}\"");
        }
        cfg = config.Copy();
        return StatusAsync(ct);
    }

    public Task<List<FlowRecord>> RecordsAsync(CancellationToken ct = default)
    {
        var now = DateTimeOffset.Now;
        FlowRecord Rec(int secondsAgo, string net, AppInfo app, string dst, string? name, Verdict v, string via, string? error = null) =>
            new() { Time = now.AddSeconds(-secondsAgo), Network = net, App = app, Dst = dst, Name = name, Verdict = v, Via = via, Error = error };
        return Task.FromResult<List<FlowRecord>>(
        [
            Rec(41, "udp", new AppInfo { Pid = 1680, Path = @"C:\Windows\System32\svchost.exe" }, "198.18.0.2:53", "github.com",
                new Verdict { Action = "direct" }, "direct"),
            Rec(30, "tcp", new AppInfo { Pid = 9120, Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, "140.82.112.3:443", "github.com",
                new Verdict { Action = "tunnel", Policy = 1, PolicyName = "Browsers", Tunnels = ["tokyo", "home"], KillSwitch = true, Rule = "app", Matched = true }, "tokyo"),
            Rec(12, "tcp", new AppInfo { Pid = 977, Path = @"C:\Windows\System32\curl.exe", Parents = [@"C:\Program Files\PowerShell\7\pwsh.exe", @"C:\Program Files\WindowsApps\Microsoft.WindowsTerminal\WindowsTerminal.exe"] },
                "93.184.215.14:443", "example.org",
                new Verdict { Action = "tunnel", Policy = 2, PolicyName = "Work sites", Tunnels = ["home"], Rule = "example.org", Matched = true }, "home"),
            Rec(5, "tcp", new AppInfo { Pid = 5021, Path = @"C:\Windows\System32\MoUsoCoreWorker.exe" }, "20.190.160.20:443", "login.live.com",
                new Verdict { Action = "block", Policy = 3, PolicyName = "No updates on hotspot", Rule = "app", Matched = true }, "block"),
            Rec(2, "tcp", new AppInfo { Pid = 9120, Path = @"C:\Program Files\Google\Chrome\Application\chrome.exe" }, "[2606:4700::6810:84e5]:443", "example.com",
                new Verdict { Action = "tunnel", Policy = 1, PolicyName = "Browsers", Tunnels = ["tokyo", "home"], KillSwitch = true, Rule = "app", Matched = true }, "block",
                "no tunnel is usable and the kill switch is on (tokyo has no IPv6 address; home has no IPv6 address)"),
        ]);
    }

    public Task<Verdict> TestAsync(string appPath, string name, string address, CancellationToken ct = default)
    {
        if (appPath.Length == 0 && name.Length == 0 && address.Length == 0) throw new HelperException("give a name, an address or an app");
        return Task.FromResult(new Verdict { Action = "tunnel", Policy = 2, PolicyName = "Work sites", Tunnels = ["home"], Rule = "example.org", Matched = true });
    }
}
