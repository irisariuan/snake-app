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
        c => Helper.SetServerAsync(c),
        name => Helper.RemoveOpenVpnClientAsync(name),
        Why);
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
            ServerProblem = e.Message.Contains("routing is stopped") ? null : Format.Sentence(e.Message);
        }
        if (was != ServerProblem) Changed?.Invoke();
    }

    /// Shows a change of the server at once and saves it. Returns why it
    /// was refused, and so undone; null when it was saved. A setup that
    /// was saved but did not start is no refusal: the part that has the
    /// trouble says so on the page for as long as it lasts, also when it
    /// is not the part that was changed.
    public Task<string?> ChangeServer(Action<ServerConfig> edit) => Ended(Edits.Add(edit));

    public Task<string?> RemoveOpenVpnClient(OpenVpnClient client) => Ended(Edits.RemoveClient(client));

    private async Task<string?> Ended(Task<ServerEdits.Outcome> edit)
    {
        var end = await edit;
        if (end.Saved) return null;
        ServerRefusals++;
        return end.Why;
    }

    /// Changes refused so far.
    public int ServerRefusals { get; private set; }

    /// A change of the server, or a profile, that would be lost if the app ended now.
    public bool ServerHolds => ProfileUnsaved || Edits.Waiting > 0;

    /// Waits until the helper has answered the server's changes, at most
    /// ten seconds. False: one was refused meanwhile (which has its own
    /// message), or they are still under way.
    public async Task<bool> ServerSettled()
    {
        if (Edits.Waiting == 0) return true;
        var before = ServerRefusals;
        await Task.WhenAny(Edits.Settled(), Task.Delay(TimeSpan.FromSeconds(10)));
        return Edits.Waiting == 0 && ServerRefusals == before;
    }

    /// The wait for a device to pair that the helper was asked for last.
    private Task<ServerPairing>? pairing;

    /// Ends of waits that the helper has not answered yet.
    private Task stopping = Task.CompletedTask;

    /// The helper may be open to pairing.
    public bool Pairing => pairing is not null || !stopping.IsCompleted;

    public Task<ServerPairing> StartPairing() => pairing = Helper.ServerPairStartAsync();

    /// The wait ended by itself.
    public void PairingOver() => pairing = null;

    /// Ends the wait, so the computer is not left open to pairing (the
    /// helper goes on without this app). Takes at most two seconds.
    public Task StopPairing()
    {
        if (pairing is { } started)
        {
            pairing = null;
            stopping = Task.WhenAll(stopping, Stop(started));
        }
        return Task.WhenAny(stopping, Task.Delay(TimeSpan.FromSeconds(2)));

        async Task Stop(Task<ServerPairing> wait)
        {
            try { await Helper.ServerPairCancelAsync((await wait).Id); }
            catch (Exception) { }
        }
    }

    /// An OpenVPN client is being added, or its profile, which exists only
    /// in the dialog that made it, is not in a file yet.
    public bool ProfileUnsaved { get; set; }

    /// The app was asked to end while the profile is unsaved: its dialog says so.
    public event Action? ProfileWanted;

    public void RemindOfProfile() => ProfileWanted?.Invoke();
}
