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
/// - When that leaves the screen without the helper's word (an answer
///   was passed over and nothing waits any more), the state is read
///   again at once.
///
/// show puts a state on screen; reread reads the helper's state now
/// (the reading comes back through Take) and must not wait for it. Both
/// are functions, so the order can be tested without a screen or a
/// helper. Use it from one thread (the app's UI thread).
public sealed class StatusLine<TStatus>(Action<TStatus?> show, Action reread) where TStatus : class
{
    /// Changes and answers shown so far.
    private int count;

    /// Changes whose answer has not come.
    public int Waiting { get; private set; }

    /// Now: for a request that shows nothing itself (a reading).
    public int Mark => count;

    /// Nothing waits, and nothing was shown since mark.
    public bool IsFresh(int mark) => Waiting == 0 && count == mark;

    /// A change: guess puts its expected result on screen now, and its
    /// answer is waited for. End it with Took, Refused or Dropped.
    public int Begin(Action? guess = null)
    {
        count++;
        Waiting++;
        guess?.Invoke();
        return count;
    }

    /// The helper took the change and answered with its state. Shown
    /// when this is the newest change and no other waits.
    public void Took(int mark, TStatus status)
    {
        Waiting--;
        if (IsFresh(mark)) show(status);
        else if (Waiting == 0) reread();
    }

    /// The helper refused the change: before, the state before its
    /// guess, comes back when nothing was shown since, and the helper
    /// is read once nothing waits.
    public void Refused(int mark, TStatus? before)
    {
        Waiting--;
        if (IsFresh(mark)) show(before);
        if (Waiting == 0) reread();
    }

    /// The change ended without the helper's state and with nothing to
    /// put back: the helper is read once nothing waits.
    public void Dropped(int mark)
    {
        Waiting--;
        if (Waiting == 0) reread();
    }

    /// A reading asked for at mark. Answers whether it was shown;
    /// false: the next reading comes anyway.
    public bool Take(TStatus status, int mark)
    {
        if (!IsFresh(mark)) return false;
        show(status);
        return true;
    }

    /// The state that came with the answer to a request that showed no
    /// guess ("check the network"), sent at mark. Shown under the same
    /// rule; a reading asked before it is then older than the screen
    /// and is not shown.
    public void Answer(TStatus status, int mark)
    {
        if (IsFresh(mark))
        {
            count++;
            show(status);
        }
        else if (Waiting == 0) reread();
    }
}
