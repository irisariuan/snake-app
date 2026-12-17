namespace SnakeKit;

/// Which of the helper's answers may replace the state on screen.
///
/// An action shows its expected result at once (a guess of the
/// helper's state) and asks the helper. Every answer of the helper
/// carries its whole state, and the app also reads that state every
/// two seconds. Shown as they arrive, an answer or a reading that is
/// older than a guess takes the guess off the screen until the guess's
/// own answer comes: pause, then switch profile, and the pause's answer
/// showed the old profile. The rule here:
///
/// - While a change waits for its answer, nothing else replaces the
///   state: not a reading, not the answer to another change.
/// - A state that was asked for before the newest change was shown is
///   not shown.
/// - A refused change takes only its own guess off the screen, at
///   once: the guesses of the other changes still waiting stay.
/// - When that leaves the screen without the helper's word (an answer
///   was passed over and nothing waits any more, or a change was
///   refused), the state is read again at once.
/// - Of two readings under way at once, one asked for before the other
///   is not shown once the other came back: the slower, older one
///   would put the state back as it was before the newer reading (a
///   failed reading counts as one that came back).
///
/// shown is the state on screen and show puts one there; reread reads
/// the helper's state now (the reading comes back through Take) and
/// must not wait for it. All are functions, so the order can be tested
/// without a screen or a helper. A guess is given the state on screen
/// and returns the expected one; it must leave what it was given as it
/// is (work on a copy), because a refusal makes the guesses again from
/// the state before them. same tells whether two states say the same
/// (left out: whether they are one object). Use it from one thread (the
/// app's UI thread).
/// A moment in the order of what was shown (Shown), and which request
/// this is in the order asked (Asked).
public readonly record struct StatusMark(int Shown, long Asked);

public sealed class StatusLine<TStatus>(
    Func<TStatus?> shown,
    Action<TStatus?> show,
    Action reread,
    Func<TStatus, TStatus, bool>? same = null) where TStatus : class
{
    /// Changes and answers shown so far.
    private int count;

    /// Marks given out so far (the order requests were asked in).
    private long asks;

    /// The newest reading that came back (or failed), by StatusMark.Asked.
    private long newestRead;

    /// The state on screen before the guesses in guesses.
    private TStatus? before;

    /// The guesses on screen since then, in the order made: of the
    /// changes still waiting, and of those the helper took while
    /// another waited (their answers were passed over).
    private readonly List<(int Mark, Func<TStatus, TStatus> Guess)> guesses = [];

    /// The newest state passed over while a change waited: the answer
    /// to a request that showed no guess, or to another change.
    private TStatus? passedOver;

    /// The answers passed over while changes waited did not all say
    /// the same, or one of them carried no state: which of them the
    /// helper made last is not known.
    private bool unsure;

    /// An answer that is not shown now, or the last one.
    private void Pass(TStatus status)
    {
        if (passedOver is not null && !(same?.Invoke(passedOver, status) ?? ReferenceEquals(passedOver, status))) unsure = true;
        passedOver = status;
    }

    /// Changes whose answer has not come.
    public int Waiting { get; private set; }

    /// Now: for a request that shows nothing itself (a reading). Take
    /// it right before the request is sent: each mark is later in the
    /// order of asking than the ones before it.
    public StatusMark Mark => new(count, ++asks);

    /// Nothing waits, nothing was shown since mark, and no reading
    /// asked for after it came back.
    public bool IsFresh(StatusMark mark) => Settled(mark) && IsNewestReading(mark);

    /// No reading asked for after mark came back (or failed).
    public bool IsNewestReading(StatusMark mark) => mark.Asked >= newestRead;

    /// Nothing waits, and nothing was shown since mark.
    private bool Settled(StatusMark mark) => Waiting == 0 && count == mark.Shown;

    /// A change: its expected result is put on screen now (when a
    /// state is on screen), and its answer is waited for. End it with
    /// Took, Refused or Dropped.
    public int Begin(Func<TStatus, TStatus>? guess = null)
    {
        guess ??= s => s;
        count++;
        Waiting++;
        var now = shown();
        // (Also when a state came on screen only after the first of
        // the waiting changes was made.)
        if (guesses.Count == 0 || before is null) before = now;
        guesses.Add((count, guess));
        if (now is not null) show(guess(now));
        return count;
    }

    /// The helper took the change and answered with its state. Shown
    /// when this is the newest change and no other waits; a reading
    /// asked for before that is then older than the screen.
    public void Took(int mark, TStatus status)
    {
        Waiting--;
        if (Waiting > 0)
        {
            // Passed over: another change waits. The helper may still
            // have made this answer after that one's.
            Pass(status);
            return;
        }
        var fresh = count == mark;
        // Other answers came while this change waited, and one of them
        // may be newer than this one: the helper says which.
        Pass(status);
        var ask = !fresh || unsure;
        Settle();
        if (fresh) show(status);
        if (ask) reread();
    }

    /// The helper refused the change: its guess goes off the screen at
    /// once, the guesses of the other changes stay, and the helper is
    /// read once nothing waits.
    public void Refused(int mark)
    {
        Waiting--;
        guesses.RemoveAll(g => g.Mark == mark);
        if (before is not null)
        {
            var s = before;
            foreach (var made in guesses) s = made.Guess(s);
            show(s);
        }
        if (Waiting > 0) return;
        Settle();
        reread();
    }

    /// The helper took the change but its state did not come with the
    /// answer: the guess stays, and the helper is read once nothing
    /// waits.
    public void Dropped(int mark)
    {
        Waiting--;
        if (Waiting > 0)
        {
            unsure = true;
            return;
        }
        Settle();
        reread();
    }

    /// Nothing waits any more: the screen is the helper's again. What
    /// was asked for before this moment is older than the screen.
    private void Settle()
    {
        count++;
        guesses.Clear();
        before = null;
        passedOver = null;
        unsure = false;
    }

    /// A reading asked for at mark. Answers whether it was shown;
    /// false: the next reading comes anyway.
    public bool Take(TStatus status, StatusMark mark)
    {
        if (!IsNewestReading(mark)) return false;
        // Also when not shown (a change waits): what it read is newer
        // than any reading asked for before it.
        newestRead = mark.Asked;
        if (!Settled(mark)) return false;
        show(status);
        return true;
    }

    /// A reading asked for at mark failed. Answers whether the model may
    /// show the failure (it takes the state off the screen); a reading
    /// asked for before this one is then not shown over it.
    public bool Failed(StatusMark mark)
    {
        if (!IsNewestReading(mark)) return false;
        newestRead = mark.Asked;
        return Settled(mark);
    }

    /// The state that came with the answer to a request that showed no
    /// guess ("check the network"), sent at mark. Shown under the same
    /// rule; a reading asked before it is then older than the screen
    /// and is not shown.
    public void Answer(TStatus status, StatusMark mark)
    {
        // Not ordered against readings: once shown, it is newer than
        // every reading asked for before (count moves on).
        if (Settled(mark))
        {
            count++;
            show(status);
        }
        else if (Waiting == 0) reread();
        else Pass(status);
    }
}
