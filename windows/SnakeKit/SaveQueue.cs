namespace SnakeKit;

/// The order of the changes the app shows at once and saves behind the
/// scenes (the rule for every client: an action shows its result
/// instantly, and a refusal puts it back with the reason).
///
/// Every change is put on screen when it is made. The saves go to the
/// helper one after another, in that order. Two rules keep the screen
/// and the helper in step:
///
/// - The helper's answer to a save only replaces what is on screen when
///   no change was shown after it. Otherwise the newer change would
///   flick back until its own save is through.
/// - When the helper refuses a save, the screen goes back to what the
///   helper has, and the changes shown after the refused one go with
///   it, since they were made on top of it. Their saves are not sent:
///   each would carry the refused change to the helper again.
///
/// The app gives it the screen and the helper as functions, so the
/// order can be tested without either: shown and show read and set
/// what is on screen, send saves at the helper, saved reads what the
/// helper has, explain words a refusal. unsure is called when, after
/// a refusal, the helper could not say what it has: the screen then
/// shows what it showed before the change, which may not be what the
/// helper has (a save can fail on the way back, after the helper took
/// it), so the app should read it again when it can. Use it from one
/// thread (the app's UI thread). holds says that what the helper has is
/// what was sent: the save went through and only its answer was lost.
/// reaches is how long a call may take to reach the helper (see Unsent).
public sealed class SaveQueue<TConfig>(
    Func<TConfig> shown,
    Action<TConfig> show,
    Func<TConfig, Task> send,
    Func<Task<TConfig>> saved,
    Action unsure,
    Func<Exception, string> explain,
    Func<TConfig, TConfig, bool>? holds = null,
    TimeSpan? reaches = null)
{
    /// How a save ended. Why is null when the helper took the change.
    /// Undone: it was not sent, because a change before it was refused
    /// and this one was made on top of it. Later: how many changes were
    /// undone with this refused one. Unsure: the helper could not be asked
    /// what it has, so it may have taken the change after all. Note: saved,
    /// but the helper has a word about it.
    public readonly record struct Outcome(string? Why, bool Undone, int Later = 0, bool Unsure = false, string? Note = null)
    {
        public bool Saved => Why is null;
    }

    /// What a change hears that was undone before its turn.
    public static string UndoneWithEarlier => Tr.T("A change made before it was refused, so this one was not saved.");

    /// The words for a refusal that took later changes with it ("" for none).
    public static string AlsoUndone(int later) => later switch
    {
        < 1 => "",
        1 => Tr.T(" The change made after it was undone too."),
        _ => Tr.F($" The {later} changes made after it were undone too."),
    };

    /// Changes shown so far, and refusals so far.
    private int made, rounds;
    /// Saves the helper has not answered yet.
    private int waiting;
    private Task last = Task.CompletedTask;

    /// Work that would be lost if the app ended now: it waits for its turn
    /// behind other work, or its turn came so lately that the call may not
    /// have reached the helper. The helper finishes a call that reached it
    /// without the app.
    public int Unsent { get; private set; }

    /// A call that has not failed by then is with the helper: connecting to
    /// it gives up after 2 s, for the save and for asking what it has then
    /// (HelperClient).
    private readonly TimeSpan reached = reaches ?? TimeSpan.FromSeconds(5);

    /// Runs work when everything queued before it has ended. A
    /// SemaphoreSlim does not do this: when several callers wait,
    /// "there is no guaranteed order, such as FIFO or LIFO" (.NET
    /// documentation of SemaphoreSlim). change: the work changes
    /// something, so it counts as Unsent.
    public Task<T> InTurn<T>(Func<Task<T>> work, bool change = true)
    {
        var previous = last;
        if (change) Unsent++;
        var mine = Next();
        last = mine;
        return mine;

        async Task<T> Next()
        {
            // Its own caller heard how it ended.
            try { await previous; }
            catch (Exception) { }
            var doing = Work();
            if (change) _ = Sent(doing);
            return await doing;
        }

        async Task<T> Work() => await work();

        async Task Sent(Task doing)
        {
            await Task.WhenAny(doing, Task.Delay(reached));
            Unsent--;
        }
    }

    /// Puts a configuration on screen now and in line for the helper.
    public Task<Outcome> Add(TConfig next)
    {
        var before = shown();
        show(next);
        var number = ++made;
        var round = rounds;
        waiting++;
        return InTurn(async () =>
        {
            try { return await Save(); }
            finally { waiting--; }
        });

        async Task<Outcome> Save()
        {
            // Undone by a refusal before its turn came: sending it
            // would bring the refused change back.
            if (round != rounds) return new Outcome(UndoneWithEarlier, true);
            try
            {
                await send(next);
            }
            catch (Exception e)
            {
                var why = explain(e);
                // What the helper really has, or what was shown before
                // this change when the helper cannot be asked.
                var back = before;
                var asked = true;
                try { back = await saved(); }
                catch (Exception) { asked = false; }
                if (asked && holds?.Invoke(back, next) == true)
                {
                    if (number == made) show(back);
                    return new Outcome(null, false);
                }
                // One step, without a wait: changes shown while the
                // helper was asked are undone with this one.
                rounds++;
                show(back);
                if (!asked) unsure();
                return new Outcome(why, false, made - number, !asked);
            }
            // The helper may complete what it was given (an older form
            // moved, a folder added): its copy is shown, unless a newer
            // change is on screen, whose own save follows.
            if (number == made)
            {
                try
                {
                    var has = await saved();
                    if (number == made) show(has);
                }
                catch (Exception) { }
            }
            return new Outcome(null, false);
        }
    }

    /// A change that the helper makes by itself (following a router), not by
    /// a save. change makes what the screen shows of it at once (null:
    /// nothing, and then it is not undone with a refused one). It takes its
    /// turn between the saves: they are made on top of each other.
    ///
    /// The saves in line behind it were not made on what the helper itself
    /// put in (a profile). Only when the helper has just what the screen
    /// showed may they be sent as made on it: holds finds that out.
    public Task<Outcome> Call(Func<TConfig, TConfig>? change, Func<Task> call)
    {
        var before = shown();
        if (change is not null)
        {
            show(change(before));
            made++;
        }
        var built = shown();
        var number = made;
        var round = rounds;
        waiting++;
        return InTurn(async () =>
        {
            try { return await Make(); }
            finally { waiting--; }
        });

        async Task<Outcome> Make()
        {
            if (change is not null && round != rounds) return new Outcome(UndoneWithEarlier, true);
            string? why = null;
            try { await call(); }
            catch (Exception e) { why = explain(e); }
            var has = before;
            var asked = true;
            try { has = await saved(); }
            catch (Exception) { asked = false; }
            var holding = asked && holds?.Invoke(has, built) == true;
            if (why is null || (change is not null && holding))
            {
                // The helper changed the configuration in its own way.
                if (!asked) unsure();
                else if (number == made) show(has);
                return new Outcome(null, false, Note: why);
            }
            var later = change is null ? 0 : made - number;
            if (change is not null)
            {
                rounds++;
                show(has);
            }
            else if (asked && number == made) show(has);
            if (!asked) unsure();
            return new Outcome(why, false, later, !asked);
        }
    }

    /// The app's regular reading of the helper's configuration onto
    /// the screen. Not while a save waits, and not when a change was
    /// shown while the helper was asked: the reading is then older than
    /// the screen, and showing it would take that change away (for
    /// good, when its save had ended before the reading arrived).
    /// Answers whether it was shown; false means read again later.
    public async Task<bool> Reread()
    {
        if (waiting > 0) return false;
        var mark = made;
        var has = await saved();
        if (made != mark) return false;
        show(has);
        return true;
    }
}
