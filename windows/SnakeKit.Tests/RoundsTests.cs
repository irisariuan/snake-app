using SnakeKit;
using Xunit;

public class RoundsTests
{
    private static readonly DateTimeOffset T0 = new(2026, 12, 30, 12, 0, 0, TimeSpan.Zero);
    private static DateTimeOffset At(double seconds) => T0.AddSeconds(seconds);

    private static Rounds Hidden()
    {
        var r = new Rounds();
        r.See(false, T0);
        return r;
    }

    [Fact]
    public void QuickWhileSeen()
    {
        var r = new Rounds();
        Assert.Equal(Rounds.Quick, r.Wait(T0, null));
        Assert.Equal(Rounds.Quick, r.Wait(At(9999), At(9999.5)));
        Assert.False(r.See(true, T0)); // nothing new
    }

    [Fact]
    public void SlowSoonAfterItWentAway()
    {
        var r = Hidden();
        Assert.Equal(Rounds.Quick, r.Wait(At(19), null));
        Assert.Equal(Rounds.Slow, r.Wait(At(20), null));
        // Told again that it is away: not quick again.
        Assert.False(r.See(false, At(30)));
        Assert.Equal(Rounds.Slow, r.Wait(At(30), null));
    }

    [Fact]
    public void ReadAtOnceWhenItComesBack()
    {
        var r = Hidden();
        Assert.True(r.See(true, At(60)));
        Assert.Equal(Rounds.Quick, r.Wait(At(600), null));
    }

    [Fact]
    public void TheIconIsUsed()
    {
        var r = Hidden();
        // Quick still: the next round comes soon enough.
        Assert.False(r.Touch(At(5)));
        Assert.True(r.Touch(At(60)));
        // The pointer moves on over it.
        Assert.False(r.Touch(At(60.1)));
        Assert.Equal(Rounds.Quick, r.Wait(At(79), null));
        Assert.Equal(Rounds.Slow, r.Wait(At(81), null));
        Assert.False(new Rounds().Touch(T0)); // the window is in sight
    }

    [Fact]
    public void ThePausesEndIsNotMissed()
    {
        var r = Hidden();
        Assert.Equal(Rounds.Slow, r.Wait(At(60), At(600)));
        Assert.Equal(TimeSpan.FromSeconds(6), r.Wait(At(60), At(65)));
        Assert.Equal(Rounds.Quick, r.Wait(At(60), At(60.2)));
        Assert.Equal(Rounds.Slow, r.Wait(At(60), At(59))); // over
    }

    [Fact]
    public void AClockSetBackDoesNotKeepThemQuick()
    {
        var r = Hidden();
        Assert.Equal(Rounds.Slow, r.Wait(At(-3600), null));
    }

    [Fact]
    public async Task PagesWaitUntilItIsSeen()
    {
        var r = new Rounds();
        Assert.True(r.WhenSeen().IsCompleted);
        r.See(false, T0);
        Task a = r.WhenSeen(), b = r.WhenSeen();
        using var closed = new CancellationTokenSource();
        var c = r.WhenSeen(closed.Token);
        closed.Cancel();
        await Assert.ThrowsAnyAsync<OperationCanceledException>(() => c);
        Assert.False(a.IsCompleted || b.IsCompleted);
        r.See(true, At(1));
        await Task.WhenAll(a, b).WaitAsync(TimeSpan.FromSeconds(5));
        // Away again: waits anew.
        r.See(false, At(2));
        Assert.False(r.WhenSeen().IsCompleted);
    }
}
