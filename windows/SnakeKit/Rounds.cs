namespace SnakeKit;

/// How often the app asks this computer's helper for its state: every two
/// seconds while somebody may look at the window, and seldom while it is
/// closed to the notification area or minimised. Then only the icon and its
/// tooltip show the state. UI thread only.
public sealed class Rounds
{
    public static readonly TimeSpan Quick = TimeSpan.FromSeconds(2);

    /// Late enough to let the computer rest, and soon enough for the icon:
    /// trouble shows there within a quarter of a minute. Whoever points at
    /// the icon has the state read at once (Touch).
    public static readonly TimeSpan Slow = TimeSpan.FromSeconds(15);

    /// How long the quick rounds go on after the window went away or the
    /// icon was used: what was just begun (a tunnel's restart) is followed.
    public static readonly TimeSpan After = TimeSpan.FromSeconds(20);

    private DateTimeOffset quickUntil;
    private TaskCompletionSource? coming;

    /// Somebody may look at the window. True at first: it is about to open.
    public bool Seen { get; private set; } = true;

    /// The window is in sight, or not. True when it just came: the state is
    /// to be read at once.
    public bool See(bool seen, DateTimeOffset now)
    {
        if (seen == Seen) return false;
        Seen = seen;
        if (!seen)
        {
            quickUntil = now + After;
            return false;
        }
        var waited = coming;
        coming = null;
        waited?.SetResult();
        return true;
    }

    /// The icon is pointed at or used. True when the rounds were slow: the
    /// state is to be read at once.
    public bool Touch(DateTimeOffset now)
    {
        var slow = !IsQuick(now);
        quickUntil = now + After;
        return slow;
    }

    /// The time to the next round. A pause that ends by itself is looked at
    /// just after its end.
    public TimeSpan Wait(DateTimeOffset now, DateTimeOffset? pauseEnds)
    {
        if (IsQuick(now)) return Quick;
        if (pauseEnds is not { } end || end <= now) return Slow;
        var wait = end - now + TimeSpan.FromSeconds(1);
        return wait < Quick ? Quick : wait < Slow ? wait : Slow;
    }

    /// Returns once the window is in sight.
    public Task WhenSeen(CancellationToken ct = default) =>
        Seen ? Task.CompletedTask : (coming ??= new(TaskCreationOptions.RunContinuationsAsynchronously)).Task.WaitAsync(ct);

    // The second part: a clock that was set back does not keep them quick.
    private bool IsQuick(DateTimeOffset now) => Seen || (now < quickUntil && quickUntil - now <= After);
}
