namespace SnakeKit;

/// Shows changes of the server's setup at once and sends them to the
/// helper one after another.
///
/// A change is kept as an edit, not as a whole setup: when its turn
/// comes, the helper's setup is read and the edit made on top of that.
/// The helper changes the setup by itself too (a device that pairs is
/// added to it, and gets an address), and a whole setup from the app's
/// older reading would take the device out again. The setup goes back with
/// the revision it was read at, and where the helper changed it in
/// between, the edit is made again on the newer one.
///
/// So an edit must say what it wants, not how to get there from the
/// screen ("the switch is on", "no device with this pin"): it is made
/// several times, on different readings. A refused edit leaves the
/// screen; the ones made after it stay, because they do not carry it.
///
/// show puts the helper's word, with the edits still waiting made on it,
/// on screen (null: nothing is known). read, write and remove ask the
/// helper (GET and PUT /v1/server, and DELETE of a VPN app's client by
/// name, which a saved setup cannot do). explain words a refusal.
/// patience is as in EditLine. Use it from one thread (the app's UI thread).
public sealed class ServerEdits(
    Action<ServerView?> show,
    Func<Task<ServerView>> read,
    Func<ServerConfig, string?, Task<ServerView>> write,
    Func<ServerVpn, string, Task<ServerView>> remove,
    Func<Exception, string> explain,
    int patience = 0)
{
    /// How an edit ended. Why is null when it was saved. Saved with a
    /// Why: the helper could not start with it (a port that another
    /// program uses, for example). Not saved: the screen shows the
    /// helper's setup again.
    public readonly record struct Outcome(bool Saved, string? Why);

    /// What the helper said last.
    private ServerView? has;
    /// The edits on screen that the helper has not answered.
    private readonly List<Action<ServerConfig>> pending = [];
    /// Edits made and answered so far: a reading asked for before the
    /// newest of them is older than the screen.
    private int changes;
    private int asks, newestRead, misses;
    private Task last = Task.CompletedTask;

    /// Edits the helper has not answered yet.
    public int Waiting => pending.Count;

    /// Makes a change. The task ends when the helper has answered it.
    public Task<Outcome> Add(Action<ServerConfig> edit) => Add(edit, async () =>
    {
        for (var left = Tries - 1; ; left--)
        {
            var from = await read();
            var c = from.Config ?? new ServerConfig();
            edit(c);
            try { return await write(c, from.Revision); }
            catch (HelperException e) when (left > 0 && e.ChangedMeanwhile) { }
        }
    });

    /// How often an edit is made at most while the setup changes under it.
    public const int Tries = 4;

    /// Removes a client of the OpenVPN or the WireGuard server.
    public Task<Outcome> RemoveClient(VpnClient client) => Add(c => c.Remove(client), () => remove(client.Vpn, client.Name));

    private Task<Outcome> Add(Action<ServerConfig> edit, Func<Task<ServerView>> send)
    {
        changes++;
        pending.Add(edit);
        ShowNow();
        var mine = InTurn(last);
        last = mine;
        return mine;

        async Task<Outcome> InTurn(Task previous)
        {
            // Its own caller heard how it ended.
            try { await previous; }
            catch (Exception) { }
            try
            {
                Finish(edit, await send());
                return new Outcome(true, null);
            }
            catch (Exception e)
            {
                var why = explain(e);
                // The helper saves first and starts then: a setup it
                // could not start with is there all the same.
                ServerView? now = null;
                try { now = await read(); }
                catch (Exception) { }
                var saved = now?.Config is { } c && Holds(c, edit);
                Finish(edit, now);
                return new Outcome(saved, now is null ? why + "\n\n" + EditLine<ServerView>.Unsure : why);
            }
        }
    }

    /// The regular reading. It is not shown over a change made since it
    /// was asked for, nor over a newer reading. A reading that failed is
    /// as old as one that came back: it takes the setup off the screen,
    /// and throws, only where it would have been shown.
    public async Task Refresh()
    {
        var mark = changes;
        var ask = ++asks;
        ServerView? answer = null;
        Exception? failure = null;
        try { answer = await read(); }
        catch (Exception e) { failure = e; }
        if (pending.Count > 0 || changes != mark || ask <= newestRead) return;
        newestRead = ask;
        misses = failure is null ? 0 : misses + 1;
        if (failure is not null && misses <= patience && has is not null) return;
        has = answer;
        ShowNow();
        if (failure is not null) System.Runtime.ExceptionServices.ExceptionDispatchInfo.Throw(failure);
    }

    /// Ends when every edit made until now, or while it waits, has ended.
    public async Task Settled()
    {
        while (pending.Count > 0) await last;
    }

    private void Finish(Action<ServerConfig> edit, ServerView? answer)
    {
        changes++;
        pending.Remove(edit);
        if (answer is not null) has = answer;
        ShowNow();
    }

    private void ShowNow()
    {
        if (has is null || pending.Count == 0)
        {
            show(has);
            return;
        }
        var c = has.Config?.Copy() ?? new ServerConfig();
        foreach (var edit in pending) edit(c);
        show(new ServerView
        {
            Config = c, Status = has.Status, Gateway = has.Gateway, OpenVpn = has.OpenVpn, WireGuard = has.WireGuard,
            Serving = has.Serving, FileError = has.FileError, Revision = has.Revision,
        });
    }

    /// The setup already is as the edit wants it.
    private static bool Holds(ServerConfig c, Action<ServerConfig> edit)
    {
        var again = c.Copy();
        edit(again);
        return Json.Write(again) == Json.Write(c);
    }
}
