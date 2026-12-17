using Microsoft.UI.Dispatching;
using SnakeKit;

namespace Snake;

/// What the app knows, kept fresh from the helper. Pages listen to
/// Changed and redraw.
public sealed class AppModel
{
    public IHelperApi Helper { get; }
    public bool Demo { get; }

    public HelperStatus? Status { get; private set; }
    public ClientConfig Config { get; private set; } = new();
    public List<FlowRecord> Records { get; private set; } = [];
    /// Why the helper cannot be asked; null when it answers.
    public string? Problem { get; private set; }
    /// True when nothing answers at all (not installed, or stopped).
    public bool HelperMissing { get; private set; }
    public bool Loaded { get; private set; }

    /// SHA-256 of the helper this app carries, null when it carries none.
    public string? BundledBuild { get; }
    public bool UpdateNeeded => HelperUpdate.Needed(Status, BundledBuild);

    public event Action? Changed;

    private DispatcherQueueTimer? timer;
    private bool busy;

    public AppModel(IHelperApi helper, bool demo)
    {
        Helper = helper;
        Demo = demo;
        BundledBuild = demo ? null : HelperUpdate.BuildOf(HelperInstall.BundledHelper);
    }

    /// The model the environment asks for: SNAKE_DEMO=1 gives sample
    /// data without a helper, SNAKE_PIPE another pipe name.
    public static AppModel Make()
    {
        if (Environment.GetEnvironmentVariable("SNAKE_DEMO") == "1") return new AppModel(new DemoHelper(), true);
        var pipe = Environment.GetEnvironmentVariable("SNAKE_PIPE");
        return new AppModel(new HelperClient(string.IsNullOrEmpty(pipe) ? HelperClient.DefaultPipe : pipe), false);
    }

    /// Starts asking the helper every two seconds. Call on the UI thread.
    public void Start()
    {
        timer = DispatcherQueue.GetForCurrentThread().CreateTimer();
        timer.Interval = TimeSpan.FromSeconds(2);
        timer.Tick += async (_, _) => await Refresh();
        timer.Start();
        _ = Refresh(withConfig: true);
    }

    public async Task Refresh(bool withConfig = false)
    {
        // Kept for the round that gets through: this one may be dropped
        // (another is under way, a change waits for its answer, or one
        // is shown while the helper is asked).
        if (withConfig) rereadConfig = true;
        if (busy || pending > 0) return;
        busy = true;
        var mark = changes;
        try
        {
            var status = await Helper.StatusAsync();
            // A change was shown while the helper was asked: this reading
            // is older than the screen and would flick the change back
            // until its own answer came. The next round reads again.
            if (changes != mark) return;
            Status = status;
            if (!Loaded || rereadConfig)
            {
                // Taken off before the read, so a request made while it
                // runs stays for the next round. Put back when the read
                // fails, or is not taken because a change newer than it
                // is on the screen.
                rereadConfig = false;
                try
                {
                    if (!await Saves.Reread()) rereadConfig = true;
                }
                catch
                {
                    rereadConfig = true;
                    throw;
                }
            }
            // A stopped helper keeps its settings readable but has no connections to show.
            Records = Status.Stopped == true ? [] : await Helper.RecordsAsync();
            Problem = null;
            HelperMissing = false;
            Loaded = true;
        }
        catch (Exception) when (changes != mark)
        {
            // A change was shown while the helper was asked. This older
            // round does not take it off the screen: the change's own
            // answer says what became of it, and the next round reads
            // again.
            return;
        }
        catch (HelperException e)
        {
            Status = null;
            Problem = e.Message;
            HelperMissing = e.NotRunning;
            Loaded = false;
        }
        catch (Exception e)
        {
            Status = null;
            Problem = e.Message;
            Loaded = false;
        }
        finally
        {
            busy = false;
        }
        Changed?.Invoke();
    }

    /// Changes waiting for the helper's answer. While any wait, the
    /// two-second refresh leaves the shown state alone, so it does not
    /// flick back to what the helper had before.
    private int pending;

    /// Counts the changes shown, so a refresh that was already asking
    /// the helper when one was made can tell that its reading is older.
    private int changes;

    /// The order of everything sent to the helper: one call at a time,
    /// in the order made. For the configuration it also keeps the screen
    /// and the helper in step (see SaveQueue).
    private SaveQueue<ClientConfig> Saves => saves ??= new SaveQueue<ClientConfig>(
        () => Config,
        c => Config = c,
        async next => Status = await Helper.SetConfigAsync(next),
        () => Helper.ConfigAsync(),
        () => rereadConfig = true,
        Why);
    private SaveQueue<ClientConfig>? saves;

    /// After a refusal the helper could not say what it has: the next
    /// refresh reads its configuration again.
    private bool rereadConfig;

    /// What Save returns for a change that was not sent because one
    /// before it was refused. The refusal's own message already counts
    /// it, so a page stays silent about it unless it has typed text to
    /// keep (an editor shows it and stays open).
    public const string UndoneWithEarlier = SaveQueue<ClientConfig>.UndoneWithEarlier;

    /// Runs one change of the helper's state with an instant result:
    /// show puts the expected state on screen at once; send asks the
    /// helper and applies its answer; on failure undo restores the state
    /// before, the helper's real state is read, and the reason returned
    /// for the caller's "Could not …" message.
    private async Task<string?> Optimistic(Action show, Func<Task> send, Action undo)
    {
        pending++;
        changes++;
        show();
        Changed?.Invoke();
        try
        {
            return await Saves.InTurn(async () =>
            {
                try
                {
                    await send();
                    return (string?)null;
                }
                catch (Exception e)
                {
                    undo();
                    await ReadStatus();
                    return Why(e);
                }
            });
        }
        finally
        {
            pending--;
            Changed?.Invoke();
        }
    }

    /// The helper's state after a refusal; what is shown stays when it cannot be asked.
    private async Task ReadStatus()
    {
        try { Status = await Helper.StatusAsync(); }
        catch (Exception) { }
    }

    /// Shows a configuration at once and saves it in its turn. A refusal
    /// puts the helper's configuration back on screen (and with it every
    /// change made after the refused one, which is then not sent) and
    /// returns the reason. show puts on screen what else the change
    /// means (a guess of the helper's state), undo takes that back.
    private async Task<string?> SaveShown(ClientConfig next, Action? show = null, Action? undo = null)
    {
        pending++;
        changes++;
        show?.Invoke();
        var save = Saves.Add(next);
        Changed?.Invoke();
        try
        {
            var outcome = await save;
            if (outcome.Saved) return null;
            // Refused: back to what was shown before, then the helper's
            // own word. Undone with a change before it: that refusal put
            // the screen back, and this change's "before" may hold its
            // guess, so only the helper is asked.
            if (!outcome.Undone) undo?.Invoke();
            // In its turn, so the reading does not cross a later call's
            // answer (a pause sent right after) and land on top of it.
            if (!outcome.Undone || undo is not null) await Saves.InTurn(async () => { await ReadStatus(); return 0; });
            return outcome.Undone ? outcome.Why : outcome.Why + SaveQueue<ClientConfig>.AlsoUndone(outcome.Later);
        }
        finally
        {
            pending--;
            Changed?.Invoke();
        }
    }

    private string Why(Exception e)
    {
        // An older helper refuses settings it does not know yet.
        var why = Format.Sentence(e.Message);
        return UpdateNeeded && e is HelperException { NotRunning: false }
            ? why + "\n\nThe helper on this computer is not the one that came with this app. Update it on the Helper page, then save again."
            : why;
    }

    private HelperStatus? StatusCopy() => Status is null ? null : Json.Read<HelperStatus>(Json.Write(Status));

    /// Changes the configuration and saves it. The change shows at once;
    /// if the helper refuses it, the helper's settings are shown again.
    /// Returns what the helper said when it refused, null when saved.
    public async Task<string?> Save(Action<ClientConfig> change)
    {
        // Without the helper's settings in hand, a save would replace them with an empty set.
        if (!Loaded) return Problem ?? "The helper's settings are not loaded yet.";
        var next = Config.Copy();
        change(next);
        return await SaveShown(next);
    }

    /// Turns a policy on or off in the running profile (no profile: its
    /// own switch). Shown at once.
    public Task<string?> SetPolicy(int id, bool on)
    {
        var shown = Config.ShownProfile(Status);
        return Save(c => c.SetSwitch(id, on, shown));
    }

    /// Switches profile (null: automatically, by router). The profile and
    /// the policy switches change on screen at once; a refusal puts both
    /// back and returns the reason.
    public async Task<string?> PickProfile(int? id)
    {
        if (!Loaded) return Problem ?? "The helper's settings are not loaded yet.";
        if (Config.ProfilePick == id) return null;
        var beforeStatus = Status;
        var next = Config.Copy();
        next.ProfilePick = id;
        return await SaveShown(next,
            () =>
            {
                if (StatusCopy() is { } s)
                {
                    var (p, why) = next.ProfileAt(s.HomeRouterKey());
                    s.Profile = p is null ? null : new ProfileStatus { Id = p.Id, Name = p.Name, Why = why };
                    Status = s;
                }
            },
            () => Status = beforeStatus);
    }

    /// Starts or stops routing; the helper keeps running either way.
    /// Shown at once; returns what the helper said when it could not.
    public async Task<string?> SetRouting(bool on)
    {
        var before = Status;
        return await Optimistic(
            () =>
            {
                if (StatusCopy() is { } s)
                {
                    s.Stopped = on ? null : true;
                    s.Paused = null;
                    if (!on) s.Tunnels = [];
                    Status = s;
                }
            },
            async () => Status = on ? await Helper.StartAsync() : await Helper.StopAsync(),
            () => Status = before);
    }

    /// Pauses for some minutes (0: until resumed), or resumes (null).
    /// Shown at once; returns what the helper said when it could not.
    public async Task<string?> SetPause(int? minutes)
    {
        var before = Status;
        return await Optimistic(
            () =>
            {
                if (StatusCopy() is { } s)
                {
                    s.Paused = minutes is { } m ? new PauseStatus { Until = m > 0 ? DateTimeOffset.Now.AddMinutes(m) : null } : null;
                    Status = s;
                }
            },
            async () => Status = minutes is { } m ? await Helper.PauseAsync(m) : await Helper.ResumeAsync(),
            () => Status = before);
    }

    /// Tunnels being restarted: shown as "Restarting" until the helper answers.
    public HashSet<string> Restarting { get; } = [];

    /// Restarts a tunnel. Shown at once; returns what the helper said when it could not.
    public async Task<string?> RestartTunnel(string id)
    {
        var before = Status;
        return await Optimistic(
            () =>
            {
                Restarting.Add(id);
                if (StatusCopy() is { } s && s.Tunnels.FirstOrDefault(t => t.Id == id) is { } t)
                {
                    t.Error = TunnelStatus.RestartingError;
                    t.LastHandshake = null;
                    t.Protocol = null;
                    Status = s;
                }
            },
            async () =>
            {
                try { Status = await Helper.RestartTunnelAsync(id); }
                finally { Restarting.Remove(id); }
            },
            () => Status = before);
    }

    public async Task CheckHome()
    {
        try
        {
            Status = await Helper.CheckHomeAsync();
            Changed?.Invoke();
        }
        catch (HelperException) { }
    }
}
