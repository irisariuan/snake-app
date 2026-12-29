using SnakeKit;

namespace Snake;

/// This computer as a server for other devices.
public sealed partial class AppModel
{
    /// The server's setup and state, with the changes the helper has not
    /// answered yet. Null: not known (yet).
    public ServerView? Server { get; private set; }
    /// Why it is not known, when the helper said why.
    public string? ServerProblem { get; private set; }
    /// The setup on screen (an empty one when nothing was set up yet).
    public ServerConfig ServerSetup => Server?.Config ?? new ServerConfig();

    private ServerEdits Edits => edits ??= new ServerEdits(
        v =>
        {
            Server = v;
            Changed?.Invoke();
        },
        () => Helper.ServerAsync(),
        (c, revision) => Helper.SetServerAsync(c, revision),
        (vpn, name) => Helper.RemoveVpnClientAsync(vpn, name),
        Why, Patience);
    private ServerEdits? edits;

    /// Reads the server's state; the Server page does it every two
    /// seconds while it is open.
    public async Task RefreshServer()
    {
        var was = ServerProblem;
        try
        {
            await Edits.Refresh();
            ServerProblem = null;
        }
        catch (Exception e)
        {
            // Just started, and not there yet (or stopped elsewhere, which
            // the status says in a moment): not a problem to show.
            ServerProblem = e.Message.Contains("routing is stopped") ? null : Said(e);
        }
        if (was != ServerProblem) Changed?.Invoke();
    }

    /// Whether other devices use this computer as their server, asked of
    /// the helper now. Null: no answer within a second, so not known.
    public async Task<bool?> ServesOthers()
    {
        using var limit = new CancellationTokenSource(TimeSpan.FromSeconds(1));
        try
        {
            // No config: nothing was ever set up.
            return (await Helper.ServerAsync(limit.Token).WaitAsync(limit.Token)).Config?.ServesAny == true;
        }
        catch (HelperException e) when (e.Older)
        {
            // It cannot be a server yet.
            return false;
        }
        catch (Exception)
        {
            return null;
        }
    }

    /// Shows a change of the server at once and saves it. Returns why it
    /// was refused, and so undone; null when it was saved. A setup that
    /// was saved but did not start is no refusal: the part that has the
    /// trouble says so on the page for as long as it lasts, also when it
    /// is not the part that was changed.
    public Task<string?> ChangeServer(Action<ServerConfig> edit) => Ended(Edits.Add(edit));

    public Task<string?> RemoveVpnClient(VpnClient client) => Ended(Edits.RemoveClient(client));

    private async Task<string?> Ended(Task<ServerEdits.Outcome> edit)
    {
        var end = await edit;
        if (end.Saved) return null;
        refusals++;
        return end.Why;
    }

    /// Changes refused so far.
    private int refusals;

    /// This model and those of the computers this one manages.
    private IEnumerable<AppModel> All => [this, .. remotes.Values];

    /// Changes no helper has answered yet: of the server, of the lists on
    /// the Devices page, and everything on another computer. Of what
    /// goes to this computer's helper besides (the sync too), only what did
    /// not reach it yet (a change waits while the one before it is saved, which can
    /// take long): with the rest the helper goes on without this app.
    private int Unanswered => Edits.Waiting + ComputersLine.Waiting + ControlLine.Waiting + SyncHomeLine.Waiting + PolicyLine.Waiting + SyncUnsent + Math.Max(0, KeptLine.Waiting - 1) + Joining.Count + (Computer is null ? Saves.Unsent : Line.Waiting);

    /// A change, or a client's profile, that would be lost if the app ended now.
    public bool Holds => All.Any(m => m.ProfileUnsaved || m.Unanswered > 0);

    /// Waits until the helpers have answered, at most ten seconds. False:
    /// a change was refused meanwhile (which has its own message), or
    /// they are still under way.
    public async Task<bool> Settled()
    {
        if (All.All(m => m.Unanswered == 0)) return true;
        var before = All.Sum(m => m.refusals);
        for (var i = 0; i < 100 && All.Any(m => m.Unanswered > 0); i++) await Task.Delay(100);
        return All.All(m => m.Unanswered == 0) && All.Sum(m => m.refusals) == before;
    }

    /// The wait for a device to pair that the helper was asked for last.
    private Task<ServerPairing>? pairing;
    /// How that wait is ended.
    private Func<string, Task>? cancel;

    /// Ends of waits that the helper has not answered yet.
    private Task stopping = Task.CompletedTask;

    /// The helper may be open to pairing.
    public bool Pairing => All.Any(m => m.pairing is not null || !m.stopping.IsCompleted);

    /// toManage: the device may manage this computer afterwards, rather
    /// than connect through it.
    public Task<ServerPairing> StartPairing(bool toManage) => toManage
        ? StartPairing(() => Helper.ControlPairStartAsync(), id => Helper.ControlPairCancelAsync(id))
        : StartPairing(() => Helper.ServerPairStartAsync(), id => Helper.ServerPairCancelAsync(id));

    private Task<ServerPairing> StartPairing(Func<Task<ServerPairing>> start, Func<string, Task> end)
    {
        cancel = end;
        return pairing = start();
    }

    /// The wait ended by itself.
    public void PairingOver() => pairing = null;

    /// Ends the wait, so the computer is not left open to pairing (the
    /// helper goes on without this app). Takes at most two seconds.
    public Task StopPairing()
    {
        foreach (var m in All)
        {
            if (m.pairing is not { } started || m.cancel is not { } end) continue;
            m.pairing = null;
            m.stopping = Task.WhenAll(m.stopping, Stop(started, end));
        }
        return Task.WhenAny(Task.WhenAll(All.Select(m => m.stopping)), Task.Delay(TimeSpan.FromSeconds(2)));

        static async Task Stop(Task<ServerPairing> wait, Func<string, Task> end)
        {
            try { await end((await wait).Id); }
            catch (Exception) { }
        }
    }

    /// A VPN app's client is being added, or its profile, which exists only
    /// in the dialog that made it, is not in a file yet.
    public bool ProfileUnsaved { get; set; }

    /// The app was asked to end while the profile is unsaved: its dialog says so.
    public event Action? ProfileWanted;

    /// Whether there is one, here or on another computer; its dialog
    /// then says that it is not saved.
    public bool RemindOfProfile()
    {
        var holders = All.Where(m => m.ProfileUnsaved).ToList();
        foreach (var m in holders) m.ProfileWanted?.Invoke();
        return holders.Count > 0;
    }
}
