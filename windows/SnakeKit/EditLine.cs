namespace SnakeKit;

/// Shows changes of something the helper has at once, and sends them one
/// after another. Each change is made on the helper's newest word, so a
/// refused one leaves the screen and the others stay. (For the server's
/// setup there is ServerEdits, which has to send it whole.)
///
/// show puts the helper's word, with the changes still waiting made on
/// it, on screen (null: nothing is known). explain words a refusal.
/// patience: readings in a row that may fail before the screen forgets
/// what was there (a computer on a network that loses a call at times).
/// Use it from one thread (the app's UI thread).
public sealed class EditLine<T>(Action<T?> show, Func<Task<T>> read, Func<Exception, string> explain, int patience = 0) where T : class
{
    /// Added to a reason when the helper could not be asked whether the
    /// change was made all the same.
    public static string Unsure => Tr.T("It may have been made all the same: there was no answer.");

    private T? has;
    private readonly List<Action<T>> pending = [];
    /// Changes made and answered so far: a reading asked for before the
    /// newest of them is older than the screen.
    private int changes;
    private int asks, newestRead, misses;
    private Task last = Task.CompletedTask;

    /// The helper's last word, without them.
    public T? Known => has;

    /// Changes the helper has not answered yet.
    public int Waiting => pending.Count;

    /// Makes a change; send makes it at the helper and answers what it has
    /// then. Returns why it was not made, null when it was. A change that
    /// the helper has after all (its answer was lost) is made: when the
    /// edit would change nothing, or as made says.
    public Task<string?> Add(Action<T> edit, Func<Task<T>> send, Func<T, bool>? made = null)
    {
        changes++;
        pending.Add(edit);
        ShowNow();
        var mine = InTurn(last);
        last = mine;
        return mine;

        async Task<string?> InTurn(Task previous)
        {
            // Its own caller heard how it ended.
            try { await previous; }
            catch (Exception) { }
            try
            {
                Finish(edit, await send());
                return null;
            }
            catch (Exception e)
            {
                T? now = null;
                try { now = await read(); }
                catch (Exception) { }
                Finish(edit, now);
                if (now is null) return explain(e) + "\n\n" + Unsure;
                return made?.Invoke(now) ?? Json.Write(With(now, [edit])) == Json.Write(now) ? null : explain(e);
            }
        }
    }

    /// Something was changed at the helper by a call of its own (a
    /// pairing), with this result.
    public void Took(T value)
    {
        changes++;
        has = value;
        ShowNow();
    }

    /// The regular reading: not shown over a change made since it was
    /// asked for, nor over a newer reading. Throws only where it would
    /// have been shown, and nothing is known then.
    public async Task Refresh()
    {
        var mark = changes;
        var ask = ++asks;
        T? answer = null;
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

    /// Ends when every change made until now, or while it waits, has ended.
    public async Task Settled()
    {
        while (pending.Count > 0) await last;
    }

    private void Finish(Action<T> edit, T? answer)
    {
        changes++;
        pending.Remove(edit);
        if (answer is not null) has = answer;
        ShowNow();
    }

    private void ShowNow() => show(has is null ? null : With(has, pending));

    private static T With(T value, List<Action<T>> edits)
    {
        if (edits.Count == 0) return value;
        var copy = Json.Read<T>(Json.Write(value));
        foreach (var edit in edits) edit(copy);
        return copy;
    }
}
