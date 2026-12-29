using SnakeKit;

namespace Snake;

/// This computer's sync with the person's other devices (SnakeKit/Sync.cs).
public sealed partial class AppModel
{
    /// The page is not finished: only the sample data shows it. The rest
    /// works for a computer that syncs, which none does before it can be paired.
    private static readonly bool syncIsReady = false;

    /// The Sync page is offered.
    public bool ShowsSync => Computer is null && (syncIsReady || Demo);

    /// How it goes, with the changes the helper has not answered yet.
    /// Null: not known (yet).
    public SyncView? Sync { get; private set; }
    /// Why it is not known, when the helper said why.
    public string? SyncProblem { get; private set; }
    /// The helper answers, but not about a sync: it is older.
    private bool neverSyncs;

    private EditLine<SyncView> SyncLine => syncLine ??= new(v =>
    {
        // It is read every two seconds, and mostly the same.
        var same = Json.Write(v) == Json.Write(Sync);
        Sync = v;
        if (!same) Changed?.Invoke();
    }, () => Helper.SyncAsync(), Why, patience: 2);
    private EditLine<SyncView>? syncLine;

    /// This computer syncs, or it is not known. By the helper's word, as a
    /// change on screen (a disconnect) may still wait for its answer.
    private bool MaySync => Computer is null && (SyncLine.Known?.Paired ?? !neverSyncs);

    /// Reads it, before the settings are there to be changed: a save must
    /// know whether this computer syncs. Never throws.
    private async Task RefreshSync()
    {
        var was = SyncProblem;
        try
        {
            await SyncLine.Refresh();
            (SyncProblem, neverSyncs) = (null, false);
        }
        catch (Exception e)
        {
            (SyncProblem, neverSyncs) = (Said(e), e is HelperException { NotRunning: false, Silent: false });
        }
        if (was != SyncProblem) Changed?.Invoke();
    }

    /// Paired, or got the key: shown at once.
    public void TookSync(SyncView made) => SyncLine.Took(made);

    // Changes, shown at once. Each returns why it was not made, null when it was.

    public Task<string?> SwitchSync(bool on) => Told(SyncLine.Add(v => v.On = on, () => Helper.SwitchSyncAsync(on)));
    public Task<string?> MoveSync(string addr) => Told(SyncLine.Add(v => v.Addr = addr, () => Helper.MoveSyncAsync(addr)));
    public Task<string?> SyncNow() => Told(SyncLine.Add(v => v.Busy = true, () => Helper.SyncNowAsync()));
    public Task<string?> SyncAnew() => Told(SyncLine.Add(v => (v.Busy, v.Problem, v.Needs) = (true, "", ""), () => Helper.SyncAnewAsync()));
    public Task<string?> ClearSyncNotes() => Told(SyncLine.Add(v => v.Notes = [], () => Helper.ClearSyncNotesAsync()));

    /// Waits for a round under way, and until then the computer still syncs.
    public Task<string?> EndSync() => Told(SyncLine.Add(
        v => (v.Home, v.Addr, v.On, v.Busy, v.HasKey, v.Last, v.Problem, v.Needs, v.KeyFrom, v.LinkName, v.Notes, v.FileError) = ("", "", false, false, false, null, "", "", "", "", [], ""),
        () => Helper.EndSyncAsync()));

    /// Waits to hand this computer's key over to another device.
    public Task<ServerPairing> StartGivingKey() => StartPairing(() => Helper.GiveSyncKeyAsync(), id => Helper.GiveSyncKeyCancelAsync(id));
}
