namespace SnakeKit;

/// A sample sync through a computer at home.
public sealed partial class DemoHelper
{
    /// For pictures, SNAKE_OPEN=sync-on (sync-give) starts with a sync that
    /// goes, =sync-key (sync-take) with one that has no key yet, =sync-home
    /// (sync-home-pair) with this computer as the home device.
    private SyncView sync = Environment.GetEnvironmentVariable("SNAKE_OPEN") switch
    {
        "sync-on" or "sync-give" => Synced(new SyncNote { Id = "1", At = DateTimeOffset.Now.AddHours(-1), Kind = "policy_twice", Name = "Work", Copy = "Work (Laptop)" }),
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
        new() { Home = "Home PC", Addr = "192.168.50.20:7447", On = true, HasKey = true, Last = DateTimeOffset.Now.AddMinutes(-4), Notes = [.. notes] };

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
