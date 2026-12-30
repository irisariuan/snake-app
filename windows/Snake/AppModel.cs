using Microsoft.UI.Dispatching;
using SnakeKit;

namespace Snake;

/// What the app knows, kept fresh from the helper. Pages listen to
/// Changed and redraw.
public sealed partial class AppModel
{
    public IHelperApi Helper { get; }
    public bool Demo { get; }

    public HelperStatus? Status { get; private set; }
    public ClientConfig Config { get; private set; } = new();
    public List<FlowRecord> Records { get; private set; } = [];
    /// They were read since the page that shows them opened: an empty list
    /// then means that there are none.
    public bool RecordsRead { get; private set; }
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

    /// The model of a computer this one manages, on the helper that makes
    /// the calls there (ComputersModel.cs).
    private AppModel(AppModel parent, Computer computer)
    {
        Helper = parent.Helper.Remote(computer.Id);
        Demo = parent.Demo;
        Computer = computer;
    }

    /// The model the environment asks for: SNAKE_DEMO=1 gives sample
    /// data without a helper, SNAKE_PIPE another pipe name.
    public static AppModel Make()
    {
        if (Environment.GetEnvironmentVariable("SNAKE_DEMO") == "1") return new AppModel(new DemoHelper(), true);
        var pipe = Environment.GetEnvironmentVariable("SNAKE_PIPE");
        return new AppModel(new HelperClient(string.IsNullOrEmpty(pipe) ? HelperClient.DefaultPipe : pipe), false);
    }

    /// When the helper is asked (see Rounds). This computer's model has the
    /// rounds; another one's is asked by the page about it.
    public Rounds Rounds { get; } = new();

    /// Starts asking the helper round after round. Call on the UI thread.
    public void Start()
    {
        timer = DispatcherQueue.GetForCurrentThread().CreateTimer();
        timer.Interval = Rounds.Quick;
        timer.Tick += async (_, _) =>
        {
            await Refresh();
            Pace();
        };
        timer.Start();
        _ = Refresh(withConfig: true);
    }

    /// The window came or went, or a round is over: sets the time to the next.
    public void Pace()
    {
        var now = DateTimeOffset.Now;
        if (Rounds.See(MainWindow.Main.InSight, now)) _ = Refresh();
        var wait = Rounds.Wait(now, Status?.Paused?.Until);
        // Setting it starts the timer's wait anew.
        if (timer is not null && timer.Interval != wait) timer.Interval = wait;
    }

    /// The notification area icon is pointed at or used: the state is read
    /// now, and often for a while.
    public void Hurry()
    {
        if (Rounds.Touch(DateTimeOffset.Now)) _ = Refresh();
        Pace();
    }

    private bool LooksAtActivity => Shown is { NeedsActivity: true } && MainWindow.Main.InSight;

    /// Reads the connections alone, while a change waits for its answer.
    /// What goes wrong is not said here: that answer, or the next whole
    /// round, says it.
    private async Task ReadActivity()
    {
        if (!LooksAtActivity) return;
        busy = true;
        try
        {
            var records = await Helper.RecordsAsync();
            if (Shown is not { NeedsActivity: true }) return;
            (Records, RecordsRead) = (records, true);
        }
        catch (HelperException e) when (e.Message.Contains("routing is stopped"))
        {
            // A start is on its way: there are none yet.
            if (Shown is not { NeedsActivity: true }) return;
            (Records, RecordsRead) = ([], true);
        }
        catch (Exception)
        {
            return;
        }
        finally
        {
            busy = false;
        }
        Changed?.Invoke();
    }

    public async Task Refresh(bool withConfig = false)
    {
        if (Computer is not null)
        {
            await RefreshRemote();
            return;
        }
        // Kept for the round that gets through: this one may be dropped
        // (another is under way, a change waits for its answer, or one
        // is shown while the helper is asked).
        if (withConfig) rereadConfig = true;
        if (busy) return;
        if (Line.Waiting > 0)
        {
            // The state on screen waits for the change's answer; the
            // connections do not depend on it.
            await ReadActivity();
            return;
        }
        busy = true;
        // What a reading begun now shows.
        var replaced = Replaced.Where(r => r.Value).Select(r => r.Key).ToList();
        var missing = await RefreshSync();
        var mark = Line.Mark;
        try
        {
            // It was waited for once already.
            if (missing is not null) throw missing;
            var status = await Helper.StatusAsync();
            // A change was shown while the helper was asked: this reading
            // is older than the screen and would flick the change back
            // until its own answer came. The next round reads again.
            if (!Line.Take(status, mark)) return;
            // Another app may have changed the settings.
            if (!Loaded || rereadConfig || Outdated(status))
            {
                // Taken off before the read, so a request made while it
                // runs stays for the next round. Put back when the read
                // fails, or is not taken because a change newer than it
                // is on the screen.
                rereadConfig = false;
                try
                {
                    if (!await Saves.Reread()) rereadConfig = true;
                    else foreach (var id in replaced) Replaced.Remove(id);
                }
                catch
                {
                    rereadConfig = true;
                    throw;
                }
            }
            // Up to 500 connections: only while somebody looks at them.
            if (LooksAtActivity)
            {
                // A stopped helper keeps its settings readable but has no connections to show.
                var records = status.Stopped == true ? [] : await Helper.RecordsAsync();
                if (Shown is { NeedsActivity: true }) (Records, RecordsRead) = (records, true);
            }
            Problem = null;
            HelperMissing = false;
            Loaded = true;
            _ = MitmLists.LookIfDue();
            _ = MakeExits();
        }
        catch (Exception) when (!Line.IsFresh(mark))
        {
            // A change was shown, or a newer reading came back, while
            // the helper was asked. This older round does not take it
            // off the screen: the change's own
            // answer says what became of it, and the next round reads
            // again.
            return;
        }
        catch (HelperException e)
        {
            // Fresh (the filter above): a reading asked for before this
            // round is not shown over its failure.
            Line.Failed(mark);
            Status = null;
            Problem = Format.Sentence(e.Message);
            HelperMissing = e.NotRunning;
            Loaded = false;
        }
        catch (Exception e)
        {
            Line.Failed(mark);
            Status = null;
            Problem = Format.Sentence(e.Message);
            Loaded = false;
        }
        finally
        {
            busy = false;
        }
        Changed?.Invoke();
    }

    /// Which of the helper's answers may replace the state on screen
    /// (see StatusLine): none while a change waits for its answer, so
    /// the two-second refresh does not flick it back to what the helper
    /// had before, and none that was asked for before the newest change
    /// was shown. That holds for a refresh that was already asking the
    /// helper when a change was made, and for the answer to an older
    /// change, which showed the state from before the newer one.
    private StatusLine<HelperStatus> Line => line ??= new StatusLine<HelperStatus>(
        () => Status,
        s => Status = s,
        // In its turn, so the reading does not cross a later call's
        // answer (a pause sent right after) and land on top of it.
        () => _ = Saves.InTurn(async () =>
        {
            await ReadStatus();
            Changed?.Invoke();
            return 0;
        }, change: false),
        (a, b) => Json.Write(a) == Json.Write(b));
    private StatusLine<HelperStatus>? line;

    /// The state the helper answered the save now in its turn with.
    private HelperStatus? saveAnswer;

    /// The order of everything sent to the helper: one call at a time,
    /// in the order made. For the configuration it also keeps the screen
    /// and the helper in step (see SaveQueue).
    private SaveQueue<ClientConfig> Saves => saves ??= new SaveQueue<ClientConfig>(
        () => Config,
        c => Config = c,
        async next =>
        {
            saveAnswer = null;
            var c = next.Copy();
            c.Revision = Based(next);
            var answer = await Helper.SetConfigAsync(c);
            revisions.Saved(c.Revision, answer.Revision);
            saveAnswer = answer;
        },
        () => Helper.ConfigAsync(),
        () => rereadConfig = true,
        Why,
        (has, sent) =>
        {
            if (!has.Holds(sent)) return false;
            revisions.Saved(Based(sent), has.Revision);
            return true;
        });
    private SaveQueue<ClientConfig>? saves;

    /// Which settings this app's saves made (see Revisions).
    private readonly Revisions revisions = new();

    /// The revision that settings are saved on. This computer's helper has
    /// none while it routes nothing, unless the computer syncs: then what
    /// came from other devices would be lost without it.
    private string? Based(ClientConfig c) =>
        Computer is null && Status is { ConfigRevision: null } && !MaySync ? null : revisions.Newest(c.Revision);

    /// The helper has other settings than the screen. While it routes nothing
    /// its state names no revision, and neither do the settings read from it,
    /// unless the computer syncs: it may have changed a followed router's
    /// policies just before it stopped.
    private bool Outdated(HelperStatus now) =>
        (now.ConfigRevision ?? (Computer is null ? SyncLine.Known?.Revision : null)) != revisions.Newest(Config.Revision);

    /// After a refusal the helper could not say what it has: the next
    /// refresh reads its configuration again.
    private bool rereadConfig;

    /// What Save returns for a change that was not sent because one
    /// before it was refused. The refusal's own message already counts
    /// it, so a page stays silent about it unless it has typed text to
    /// keep (an editor shows it and stays open).
    public static string UndoneWithEarlier => SaveQueue<ClientConfig>.UndoneWithEarlier;

    /// Runs one change of the helper's state with an instant result:
    /// guess makes the expected state (on a copy of the one on screen),
    /// which is shown at once; send asks the helper, whose answer is
    /// shown unless a newer change is on screen (see StatusLine). On
    /// failure the guess goes off the screen, the helper's real state is
    /// read, and the reason is returned for the caller's "Could not …"
    /// message.
    private async Task<string?> Optimistic(Action<HelperStatus> guess, Func<Task<HelperStatus>> send)
    {
        var mark = Line.Begin(Guess(guess));
        var ended = false;
        Changed?.Invoke();
        try
        {
            return await Saves.InTurn(async () =>
            {
                try
                {
                    var answer = await send();
                    ended = true;
                    Line.Took(mark, answer);
                    return (string?)null;
                }
                catch (Exception e)
                {
                    if (!ended) Line.Refused(mark);
                    ended = true;
                    // The app may be waiting for it before it closes (see Settled).
                    refusals++;
                    return Why(e);
                }
            });
        }
        finally
        {
            if (!ended) Line.Dropped(mark);
            Changed?.Invoke();
        }
    }

    /// The helper's state now, shown under the rule of StatusLine; what
    /// is shown stays when the helper cannot be asked.
    private async Task ReadStatus()
    {
        var mark = Line.Mark;
        try { Line.Take(await Helper.StatusAsync(), mark); }
        catch (Exception) { }
    }

    /// Shows a configuration at once and saves it in its turn. A refusal
    /// puts the helper's configuration back on screen (and with it every
    /// change made after the refused one, which is then not sent) and
    /// returns the reason. guess makes what else the change means (the
    /// expected state of the helper, on a copy of the one on screen); a
    /// refusal takes that back.
    private async Task<string?> SaveShown(ClientConfig next, Action<HelperStatus>? guess = null)
    {
        var mark = Line.Begin(guess is null ? null : Guess(guess));
        var ended = false;
        var save = Saves.Add(next);
        Changed?.Invoke();
        try
        {
            var outcome = await save;
            ended = true;
            if (outcome.Saved)
            {
                // The helper's state came with the save's answer.
                if (saveAnswer is { } answer) Line.Took(mark, answer);
                else Line.Dropped(mark);
                return null;
            }
            // Not saved (refused, or undone with a change before it):
            // its guess goes off the screen, then the helper's own word.
            Line.Refused(mark);
            // The app may be waiting for it before it closes (see Settled).
            refusals++;
            return outcome.Undone ? outcome.Why
                : (outcome.Unsure ? Tr.T("This may not have been saved. ") : "") + outcome.Why + SaveQueue<ClientConfig>.AlsoUndone(outcome.Later);
        }
        finally
        {
            if (!ended) Line.Dropped(mark);
            Changed?.Invoke();
        }
    }

    /// What went wrong. About another computer, "the helper" would be
    /// read as that one's.
    public string Said(Exception e) => Computer is not null && e is HelperException { NotRunning: true }
        ? Tr.T("Snake's helper on this computer is not running.")
        : Format.Sentence(e.Message);

    /// Why a change was refused.
    private string Why(Exception e) => Why(e, Said(e));

    private string Why(Exception e, string why)
    {
        // An older helper refuses settings it does not know yet.
        return UpdateNeeded && e is HelperException { NotRunning: false }
            ? why + Tr.T("\n\nThe helper on this computer is not the one that came with this app. Update it on the Helper page, then save again.")
            : why;
    }

    /// A guess for StatusLine: made on a copy, so the state it was
    /// given stays as it was.
    private static Func<HelperStatus, HelperStatus> Guess(Action<HelperStatus> change) => shown =>
    {
        var copy = Json.Read<HelperStatus>(Json.Write(shown))!;
        change(copy);
        return copy;
    };

    /// Changes the configuration and saves it. The change shows at once;
    /// if the helper refuses it, the helper's settings are shown again.
    /// Returns what the helper said when it refused, null when saved.
    public async Task<string?> Save(Action<ClientConfig> change)
    {
        // Without the helper's settings in hand, a save would replace them with an empty set.
        if (!ConfigRead) return Problem ?? Tr.T("The helper's settings are not loaded yet.");
        var next = Config.Copy();
        change(next);
        next.SettleExits();
        return await SaveShown(next);
    }

    /// Watches the part of the settings that an editor changes: another app
    /// may change it while the editor is open. Then the editor says so once,
    /// and saving again replaces that change.
    public Func<string?> Watch(Func<ClientConfig, object?> part)
    {
        var was = Json.Write(part(Config));
        return () =>
        {
            var now = Json.Write(part(Config));
            if (now == was) return null;
            was = now;
            return Tr.T("This was changed or removed while it was open here. Save again to replace that change, or cancel to keep it.");
        };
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
        if (!ConfigRead) return Problem ?? Tr.T("The helper's settings are not loaded yet.");
        if (Config.ProfilePick == id) return null;
        var next = Config.Copy();
        next.ProfilePick = id;
        return await SaveShown(next, s =>
        {
            var (p, why) = next.ProfileAt(s.HomeRouterKey());
            s.Profile = p is null ? null : new ProfileStatus { Id = p.Id, Name = p.Name, Why = why };
        });
    }

    /// Starts or stops routing; the helper keeps running either way.
    /// Shown at once; returns what the helper said when it could not.
    public async Task<string?> SetRouting(bool on)
    {
        var problem = await Optimistic(
            s =>
            {
                s.Stopped = on ? null : true;
                s.Paused = null;
                // Stopped, it has no revision (see Based).
                if (!on) (s.Tunnels, s.ConfigRevision) = ([], null);
            },
            async () => on ? await Helper.StartAsync() : await Helper.StopAsync());
        // The settings have another revision since.
        if (problem is null) await Refresh(withConfig: true);
        return problem;
    }

    /// Pauses for some minutes (0: until resumed), or resumes (null).
    /// Shown at once; returns what the helper said when it could not.
    public async Task<string?> SetPause(int? minutes)
    {
        // Made once: a guess can be made again, and the end of the pause must not move.
        var paused = minutes is { } length ? new PauseStatus { Until = length > 0 ? DateTimeOffset.Now.AddMinutes(length) : null } : null;
        return await Optimistic(
            s => s.Paused = paused,
            async () => minutes is { } m ? await Helper.PauseAsync(m) : await Helper.ResumeAsync());
    }

    /// Tunnels being restarted: shown as "Restarting" until the helper answers.
    public HashSet<string> Restarting { get; } = [];

    /// Restarts a tunnel. Shown at once; returns what the helper said when it could not.
    public async Task<string?> RestartTunnel(string id)
    {
        Restarting.Add(id);
        return await Optimistic(
            s =>
            {
                if (s.Tunnels.FirstOrDefault(t => t.Id == id) is { } t)
                {
                    t.Error = TunnelStatus.RestartingError;
                    t.LastHandshake = null;
                    t.Protocol = null;
                }
            },
            async () =>
            {
                try { return await Helper.RestartTunnelAsync(id); }
                finally { Restarting.Remove(id); }
            });
    }

    /// What the rule list page is reading, and how its refreshes went.
    public RuleListWork Lists { get; } = new();
    public MitmListWork MitmLists => field ??= new(this);

    /// Has the pages look whether what they show has changed.
    public void Redraw() => Changed?.Invoke();

    /// Tunnels being checked now: their rows say "Checking…".
    public HashSet<string> Checking { get; } = [];

    /// Asks through a tunnel whether it answers and where it comes out; its
    /// row then says what was found. Returns what the helper said when it
    /// could not.
    public async Task<string?> CheckTunnel(string id)
    {
        if (!Checking.Add(id)) return null;
        Changed?.Invoke();
        try
        {
            await Helper.CheckTunnelAsync(id);
            await Refresh();
            return null;
        }
        catch (HelperException e) { return Format.Sentence(e.Message); }
        finally
        {
            Checking.Remove(id);
            Changed?.Invoke();
        }
    }

    /// The line of a tunnel's row about its health.
    public string? HealthText(TunnelStatus t) => Checking.Contains(t.Id) ? Tr.T("Checking…") : t.HealthText;

    private bool triedExits;

    /// Has this computer's own settings go by exits, once per start. A
    /// refusal is not said: a page that shows exits then offers it.
    private async Task MakeExits()
    {
        if (triedExits || Config.UseExits == true || Status?.Knows("exits") != true || Line.Waiting > 0) return;
        triedExits = true;
        await Save(c => c.UseExits = true);
    }

    /// Where a page of it is.
    public string PageName(string name) => Computer is null ? Tr.F($"{name} page") : Tr.F($"{name} page of {Here}");

    public async Task CheckHome()
    {
        try
        {
            var mark = Line.Mark;
            Line.Answer(await Helper.CheckHomeAsync(), mark);
            Changed?.Invoke();
        }
        catch (HelperException) { }
    }
}
