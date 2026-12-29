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
    }, () => Helper.SyncAsync(), e => Why(e, Said(e).ControlsShown()), patience: 2);
    private EditLine<SyncView>? syncLine;

    /// This computer syncs, or it is not known. By the helper's word, as a
    /// change on screen (a disconnect) may still wait for its answer.
    private bool MaySync => Computer is null && (SyncLine.Known?.Paired ?? !neverSyncs);

    /// Reads it, before the settings are there to be changed: a save must
    /// know whether this computer syncs. Gives back why there is no helper,
    /// when there is none.
    private async Task<HelperException?> RefreshSync()
    {
        var was = SyncProblem;
        HelperException? missing = null;
        try
        {
            await SyncLine.Refresh();
            (SyncProblem, neverSyncs) = (null, false);
        }
        catch (Exception e)
        {
            (SyncProblem, neverSyncs) = (Said(e), e is HelperException { Older: true });
            missing = e is HelperException { NotRunning: true } gone ? gone : null;
        }
        if (was != SyncProblem) Changed?.Invoke();
        return missing;
    }

    /// Changes that the helper makes only while this app waits for them:
    /// beginning anew, and syncing again what this computer had for itself.
    private int needsApp;

    /// Changes that would be lost if the app ended now (see Unanswered).
    private int SyncUnsent => needsApp > 0 ? SyncLine.Waiting : Math.Max(0, SyncLine.Waiting - 1);

    /// Paired, or got the key: shown at once.
    public void TookSync(SyncView made) => SyncLine.Took(made);

    // Changes, shown at once. Each returns why it was not made, null when it was.

    public Task<string?> SwitchSync(bool on) => Told(SyncLine.Add(v => v.On = on, () => Helper.SwitchSyncAsync(on)));
    /// The helper keeps the port when there is none.
    public Task<string?> MoveSync(string addr) => Told(SyncLine.Add(v => v.Addr = addr.Contains(':') ? addr : addr + v.Addr[Math.Max(0, v.Addr.LastIndexOf(':'))..], () => Helper.MoveSyncAsync(addr)));
    public Task<string?> SyncNow() => Told(SyncLine.Add(v => v.Busy = true, () => Helper.SyncNowAsync()));

    public async Task<string?> SyncAnew()
    {
        needsApp++;
        try { return await Told(SyncLine.Add(v => (v.Busy, v.Problem, v.Needs) = (true, "", ""), () => Helper.SyncAnewAsync())); }
        finally { needsApp--; }
    }

    public Task<string?> ClearSyncNotes() => Told(SyncLine.Add(v => v.Notes = [], () => Helper.ClearSyncNotesAsync()));

    /// Waits for a round under way, and until then the computer still syncs.
    public Task<string?> EndSync()
    {
        // What was still to be asked is over.
        foreach (var about in choices.Keys.ToList()) choices[about]++;
        return Told(SyncLine.Add(v => (v.Home, v.Addr, v.On, v.Busy, v.HasKey, v.Last, v.Problem, v.Needs, v.KeyFrom, v.LinkName, v.OwnSwitches, v.OwnDns, v.Tunnels, v.Notes, v.FileError) = ("", "", false, false, false, null, "", "", "", "", false, false, new(), [], ""),
            () => Helper.EndSyncAsync()));
    }

    /// Its sync, when it syncs and the pages about it are shown; else null.
    public SyncView? Syncing => ShowsSync && Sync is { Syncs: true } v ? v : null;

    /// Whether this computer has the tunnels that are saved for all devices.
    /// remove, with off: nobody shares them any more.
    public Task<string?> ShareTunnels(bool on, bool remove = false) => Told(SyncLine.Add(v =>
    {
        v.Tunnels.On = on;
        if (remove) v.Tunnels.Saved = [];
    }, () => Helper.ShareTunnelsAsync(on, remove)));

    /// Saves tunnels of this computer for all devices, with their keys, or
    /// takes them out.
    public Task<string?> SaveTunnels(List<string> tunnels, bool on) => Told(SyncLine.Add(v => v.Tunnels.Save(tunnels, on), () => Helper.SaveTunnelsAsync(tunnels, on)));

    /// Which tunnels of an exit (its uid) the devices share. save: those that
    /// the person also wants saved for all devices.
    public Task<string?> SetTunnelShare(string exit, string share, List<string> save) => Told(SyncLine.Add(v =>
    {
        v.Tunnels.Save(save, true);
        v.Tunnels.SetShare(exit, share);
    }, () => Helper.SetTunnelShareAsync(exit, share, save)));

    /// Missing tunnels (their ids) that got one of this computer in their
    /// place. True: the helper has it, and the settings on screen are still
    /// to be read (Refresh).
    public Dictionary<string, bool> Replaced { get; } = [];

    /// Uses a tunnel of this computer in the place of one that its exits lack.
    public async Task<string?> UseTunnelFor(string tunnel, string missing)
    {
        Replaced[missing] = false;
        Changed?.Invoke();
        // Nothing of it is in the state, so what became of it only its answer says.
        var problem = await Told(SyncLine.Add(_ => { }, () => Helper.UseTunnelForAsync(tunnel, missing), made: _ => false));
        if (problem is null) (Replaced[missing], rereadConfig) = (true, true);
        else Replaced.Remove(missing);
        Changed?.Invoke();
        return problem;
    }

    /// What can be only on this computer, with the changes the helper has
    /// not answered yet. Null: not known (yet).
    public SyncKept? Kept { get; private set; }
    /// Why it is not known.
    public string? KeptProblem { get; private set; }
    /// What it was last read for.
    private string? keptAt;
    /// How often that worked: the line keeps a failure to itself while something is shown.
    private int keptReads;

    private EditLine<SyncKept> KeptLine => keptLine ??= new(v =>
    {
        var same = Json.Write(v) == Json.Write(Kept);
        Kept = v;
        if (!same) Changed?.Invoke();
    }, async () =>
    {
        var read = await Helper.SyncKeptAsync();
        keptReads++;
        return read;
    }, e => Why(e, Said(e).ControlsShown()), patience: 2);
    private EditLine<SyncKept>? keptLine;

    /// Reads it again when the settings changed, here or by the sync.
    public async Task RefreshKept()
    {
        if (Sync is not { Home.Length: > 0 } v) return;
        var at = $"{v.Revision} {v.Last:O}";
        if (at == keptAt && Kept is not null) return;
        var (was, reads) = (KeptProblem, keptReads);
        try
        {
            await KeptLine.Refresh();
            KeptProblem = null;
            if (keptReads != reads) keptAt = at;
        }
        catch (Exception e) { KeptProblem = Said(e).ControlsShown(); }
        if (was != KeptProblem) Changed?.Invoke();
    }

    /// How a choice ended. Asks: the helper wants to know more first, and
    /// what is on screen went back. Still: no newer choice about the same thing was made.
    public sealed record Choice(string? Problem, SyncQuestion? Asks, Func<bool> Still);

    private readonly Dictionary<string, int> choices = [];

    /// make gets where to put what the helper asks. alone: the helper does not go on with it without this app.
    private async Task<Choice> Choose(string about, bool alone, Func<Action<SyncQuestion?>, Task<string?>> make)
    {
        var mine = choices[about] = choices.GetValueOrDefault(about) + 1;
        SyncQuestion? asks = null;
        if (alone) needsApp++;
        try
        {
            var problem = await Told(make(q => asks = q));
            return new(problem, asks, () => choices[about] == mine);
        }
        finally { if (alone) needsApp--; }
    }

    /// Whether this computer has its own switches of policies. agreed: what the person saw that syncing them changes here.
    public Task<Choice> OwnSwitches(bool own, List<SwitchChange>? agreed = null) => Choose("switches", !own, asks => SyncLine.Add(v => v.OwnSwitches = own, async () =>
    {
        var v = await Helper.OwnSwitchesAsync(own, agreed ?? []);
        asks(v.TakeQuestion());
        return v;
    }));

    /// Whether it has its own settings for encrypted DNS. which: those that count, SyncAsk.Here or There.
    public Task<Choice> OwnDns(bool own, string which = "") => Choose("dns", !own, asks => SyncLine.Add(v => v.OwnDns = own, async () =>
    {
        var v = await Helper.OwnDnsAsync(own, which);
        asks(v.TakeQuestion());
        return v;
    }));

    /// Has something be only on this computer, or on all devices again. answer: one of SyncAsk's.
    public Task<Choice> KeepHere(SyncItem item, bool here, string answer = "") => Choose($"{item.Kind} {item.Id}", false, asks => KeptLine.Add(all =>
    {
        // Theirs comes with the next round: until then it is still this computer's.
        if (all.Find(item.Kind, item.Id) is { } i) (i.Here, i.Taking) = (here || answer == SyncAsk.Take, answer == SyncAsk.Take);
    }, async () =>
    {
        var v = await Helper.KeepHereAsync(item.Kind, item.Id, here, answer);
        asks(v.TakeQuestion());
        TookSync(v);
        return await Helper.SyncKeptAsync();
    }));

    /// Waits to hand this computer's key over to another device.
    public Task<ServerPairing> StartGivingKey() => StartPairing(() => Helper.GiveSyncKeyAsync(), id => Helper.GiveSyncKeyCancelAsync(id));
}
