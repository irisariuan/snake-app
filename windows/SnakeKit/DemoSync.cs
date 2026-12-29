namespace SnakeKit;

/// A sample sync through a computer at home.
public sealed partial class DemoHelper
{
    /// For pictures, SNAKE_OPEN=sync-on (sync-give) starts with a sync that
    /// goes, =sync-key (sync-take) with one that has no key yet, =sync-home
    /// (sync-home-pair) with this computer as the home device. sync-kept,
    /// sync-keep and sync-switches show what is only on this computer and
    /// what is asked about it.
    private SyncView sync = Environment.GetEnvironmentVariable("SNAKE_OPEN") switch
    {
        "sync-on" or "sync-give" or "sync-kept" or "sync-keep" or "sync-switches" => Synced(new SyncNote { Id = "1", At = DateTimeOffset.Now.AddHours(-1), Kind = "policy_twice", Name = "Work", Copy = "Work (Laptop)" }),
        "sync-key" or "sync-take" => new() { Home = "Home PC", Addr = "192.168.50.20:7447", On = true, Problem = "this device does not have the key for what your devices share", Needs = SyncView.NeedsKey, KeyFrom = "Pixel" },
        _ => new(),
    };
    private int keyAsked;

    private SyncHomeView home = Environment.GetEnvironmentVariable("SNAKE_OPEN") is "sync-home" or "sync-home-pair" ? Kept() : new() { Port = 7447 };
    private int deviceAsked;

    private static SyncHomeView Kept()
    {
        var now = DateTimeOffset.Now;
        return new()
        {
            On = true, Port = 7447, Status = new() { On = true, Running = true },
            Devices = [new() { Name = "Pixel", Pin = "sha256:sample-pixel" }, new() { Name = "Laptop", Pin = "sha256:sample-laptop" }],
            Doc = new() { Tag = "3", At = now.AddMinutes(-4), By = "Pixel" },
            Copies = [new() { Tag = "2", At = now.AddHours(-3), By = "Laptop" }, new() { Tag = "1", At = now.AddDays(-1), By = "Pixel" }],
        };
    }

    private static SyncView Synced(params SyncNote[] notes) =>
        new() { Home = "Home PC", Addr = "192.168.50.20:7447", On = true, HasKey = true, Last = DateTimeOffset.Now.AddMinutes(-4), Notes = [.. notes], Tunnels = new() { On = true, Saved = ["tokyo"] } };

    public Task<SyncView> ShareTunnelsAsync(bool on, bool remove, CancellationToken ct = default) => Change(0, () => (sync.Tunnels.On, sync.Tunnels.Saved) = (on, remove ? [] : sync.Tunnels.Saved));
    public Task<SyncView> SaveTunnelsAsync(List<string> tunnels, bool on, CancellationToken ct = default) => Change(0, () => sync.Tunnels.Save(tunnels, on));
    public Task<SyncView> SetTunnelShareAsync(string exit, string share, List<string> save, CancellationToken ct = default) => Change(0, () =>
    {
        sync.Tunnels.Save(save, true);
        sync.Tunnels.SetShare(exit, share);
    });

    /// A tunnel of another device, to choose one for.
    private static List<Missing> Lacking => Json.Read<List<Missing>>("""[{"kind":"tunnel","id":"berlin","name":"Berlin","type":"wireguard"}]""");

    /// The exits that lack it take the tunnel.
    public Task<SyncView> UseTunnelForAsync(string tunnel, string missing, CancellationToken ct = default) => Change(300, () =>
    {
        foreach (var e in cfg.Exits.Where(e => e.Missing.RemoveAll(m => m.Id() == missing) > 0 && !e.Tunnels.Contains(tunnel))) e.Tunnels.Add(tunnel);
        revision++;
    });

    private async Task<SyncView> Change(int wait, Action change)
    {
        await Task.Delay(wait);
        change();
        return await Copy(sync);
    }

    public Task<SyncView> SyncAsync(CancellationToken ct = default) => Copy(sync);
    public Task<SyncView> SwitchSyncAsync(bool on, CancellationToken ct = default) => Change(0, () => sync.On = on);
    public Task<SyncView> MoveSyncAsync(string addr, CancellationToken ct = default) => Change(0, () => sync.Addr = addr);
    public Task<SyncView> SyncNowAsync(CancellationToken ct = default) => Change(700, () => sync.Last = sync.Needs.Length > 0 ? sync.Last : DateTimeOffset.Now);
    public Task<SyncView> SyncAnewAsync(CancellationToken ct = default) => Change(700, () => sync = Synced());
    public Task<SyncView> ClearSyncNotesAsync(CancellationToken ct = default) => Change(0, () => sync.Notes = []);
    public Task<SyncView> EndSyncAsync(CancellationToken ct = default) => Change(0, () => sync = new());

    private readonly SyncKept kept = new()
    {
        Items =
        [
            new() { Kind = "folder", Id = "Office", Name = "Office" }, new() { Kind = "policy", Id = "1", Name = "Work" }, new() { Kind = "policy", Id = "2", Name = "Streaming" },
            new() { Kind = "policy", Id = "3", Name = "Bank", Here = true, There = true }, new() { Kind = "exit", Id = "e1", Name = "Tokyo" }, new() { Kind = "list", Id = "Ads", Name = "Ads" },
        ],
    };

    /// The first try asks, as the real one does when something is at stake.
    private async Task<SyncView> Ask(Action<SyncView> asks)
    {
        var v = await Copy(sync);
        asks(v);
        return v;
    }

    public Task<SyncView> OwnSwitchesAsync(bool own, List<SwitchChange> agreed, CancellationToken ct = default) => !own && sync.OwnSwitches && agreed.Count == 0
        ? Ask(v => v.Changes = [new() { Name = "Streaming", Id = "0/2" }, new() { Name = "Bank", Profile = "Travel", On = true, Id = "1/3" }])
        : Change(0, () => sync.OwnSwitches = own);

    public Task<SyncView> OwnDnsAsync(bool own, string which, CancellationToken ct = default) => !own && sync.OwnDns && which.Length == 0
        ? Ask(v => v.Differs = true)
        : Change(0, () => sync.OwnDns = own);

    public Task<SyncKept> SyncKeptAsync(CancellationToken ct = default)
    {
        kept.Waits = kept.Find("list", "Ads") is { Here: true } ads
            ? [new() { Id = "2", Name = "Streaming", Why = [new() { Kind = "uses", Name = ads.Name, Uses = new() { Kind = ads.Kind, Id = ads.Id } }] }]
            : [];
        return Copy(kept);
    }

    public Task<SyncView> KeepHereAsync(string kind, string id, bool here, string answer, CancellationToken ct = default)
    {
        if (kept.Find(kind, id) is not { } item) throw new HelperException("it is gone");
        if (answer.Length == 0 && kind != "list") return Ask(v => v.Ask = new() { Asks = here ? SyncAsk.AsksKeep : SyncAsk.AsksWhich, Both = kind == "policy" });
        return Change(0, () => (item.Here, item.There) = (here, here && answer == SyncAsk.Keep));
    }

    public async Task<List<PairServer>> SyncNearbyAsync(CancellationToken ct = default)
    {
        await Task.Delay(600, ct);
        return [new() { Name = "Home PC", Addr = "192.168.50.20:7447" }];
    }

    public async Task<PairJoin> SyncPairAsync(string where, string name, CancellationToken ct = default)
    {
        await Task.Delay(500, ct);
        return new() { Id = "demo", Enter = true };
    }

    /// Any five icons are right.
    public Task<SyncView> SyncPairAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default) =>
        answer == PairAnswer.Stop ? Task.FromResult(new SyncView { Error = "stopped" }) : Change(800, () => sync = Synced());

    public Task<PairJoin> TakeSyncKeyAsync(string name, CancellationToken ct = default) => SyncPairAsync("", name, ct);
    public Task<SyncView> TakeSyncKeyAnswerAsync(string id, PairAnswer answer, CancellationToken ct = default) => SyncPairAnswerAsync(id, answer, ct);

    public Task<ServerPairing> GiveSyncKeyAsync(CancellationToken ct = default)
    {
        keyAsked = 0;
        return GiveSyncKeyStatusAsync(ct);
    }

    /// The device comes at the sixth look; not in the picture.
    public Task<ServerPairing> GiveSyncKeyStatusAsync(CancellationToken ct = default)
    {
        var done = ++keyAsked > 6 && Environment.GetEnvironmentVariable("SNAKE_OPEN") != "sync-give";
        return Task.FromResult(new ServerPairing
        {
            Id = "demo", State = done ? ServerPairing.Done : ServerPairing.Waiting, Device = done ? "Pixel" : null,
            Enter = [.. new PairPick[] { new(5, 0), new(27, 3), new(41, 1), new(21, 4), new(56, 2) }.Select(p => new PairJoin.Icon { N = p.N, Color = p.Color, Name = p.Name })],
        });
    }

    public Task GiveSyncKeyCancelAsync(string id, CancellationToken ct = default) => Task.CompletedTask;

    private Task<SyncHomeView> ChangeHome(Action change)
    {
        change();
        return Copy(home);
    }

    public Task<SyncHomeView> SyncHomeAsync(CancellationToken ct = default) => Copy(home);
    public Task<SyncHomeView> SetSyncHomeAsync(bool on, int port, CancellationToken ct = default) =>
        ChangeHome(() => (home.On, home.Port, home.Status.On, home.Status.Running) = (on, port, on, on));
    public Task<SyncHomeView> RemoveSyncDeviceAsync(string name, CancellationToken ct = default) => ChangeHome(() => home.Devices.RemoveAll(d => d.Name == name));
    public Task<SyncHomeView> RestoreSyncAsync(string tag, CancellationToken ct = default) => ChangeHome(() =>
    {
        var copy = home.Copies.Find(c => c.Tag == tag) ?? throw new HelperException("there is no such copy");
        home.Copies.Insert(0, home.Doc);
        home.Doc = new() { Tag = Guid.NewGuid().ToString(), At = DateTimeOffset.Now, By = copy.By };
    });
    public Task<SyncHomeView> ClearSyncHomeAsync(CancellationToken ct = default) => ChangeHome(() => (home.Doc, home.Copies, home.Damaged, home.Trouble) = (new(), [], false, ""));

    public Task<ServerPairing> SyncHomePairAsync(CancellationToken ct = default)
    {
        deviceAsked = 0;
        return SyncHomePairStatusAsync(ct);
    }

    /// As with the key.
    public async Task<ServerPairing> SyncHomePairStatusAsync(CancellationToken ct = default)
    {
        var p = await GiveSyncKeyStatusAsync(ct);
        var done = ++deviceAsked > 6 && Environment.GetEnvironmentVariable("SNAKE_OPEN") != "sync-home-pair";
        (p.State, p.Device) = done ? (ServerPairing.Done, "Tablet") : (ServerPairing.Waiting, null);
        (p.Nearby, p.Addresses, p.Qr) = (true, ["192.168.50.12:7445"], Snakey.SyncPrefix + "192.168.50.12:7445");
        if (done && home.Devices.All(d => d.Name != "Tablet")) home.Devices.Add(new() { Name = "Tablet", Pin = "sha256:sample-tablet" });
        return p;
    }

    public Task SyncHomePairCancelAsync(string id, CancellationToken ct = default) => Task.CompletedTask;

    public Task<SyncView> SyncHereAsync(string name, CancellationToken ct = default) => Change(700, () =>
    {
        home.Devices.RemoveAll(d => d.Name == name);
        home.Devices.Add(new() { Name = name, Pin = "sha256:sample-here" });
        sync = Synced();
        (sync.Home, sync.Here) = (name, true);
    });
}
