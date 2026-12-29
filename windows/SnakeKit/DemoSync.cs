namespace SnakeKit;

/// A sample sync through a computer at home.
public sealed partial class DemoHelper
{
    /// For pictures, SNAKE_OPEN=sync-on (sync-give) starts with a sync that
    /// goes, =sync-key (sync-take) with one that has no key yet.
    private SyncView sync = Environment.GetEnvironmentVariable("SNAKE_OPEN") switch
    {
        "sync-on" or "sync-give" => Synced(new SyncNote { Id = "1", At = DateTimeOffset.Now.AddHours(-1), Kind = "policy_twice", Name = "Work", Copy = "Work (Laptop)" }),
        "sync-key" or "sync-take" => new() { Home = "Home PC", Addr = "192.168.50.20:7447", On = true, Problem = "this device does not have the key for what your devices share", Needs = SyncView.NeedsKey, KeyFrom = "Pixel" },
        _ => new(),
    };
    private int keyAsked;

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
}
