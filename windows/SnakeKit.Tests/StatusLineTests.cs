using SnakeKit;
using Xunit;

public class StatusLineTests
{
    /// A stand-in for the helper's state.
    private sealed record State(bool Paused = false, bool Restarting = false, int Profile = 1);

    private State? screen = new();
    private int rereads;
    private readonly StatusLine<State> line;

    public StatusLineTests() => line = new StatusLine<State>(() => screen, s => screen = s, () => rereads++, (a, b) => a == b);

    private int Begin(Func<State, State> guess) => line.Begin(guess);

    [Fact]
    public void AChangeShowsAtOnceAndItsAnswerReplacesTheGuess()
    {
        var pause = Begin(s => s with { Paused = true });
        Assert.True(screen!.Paused);
        line.Took(pause, new State(Paused: true, Profile: 2));
        Assert.Equal(new State(Paused: true, Profile: 2), screen);
        Assert.Equal(0, rereads);
    }

    /// The finding: pause, then switch profile. The pause's answer was
    /// made before the switch and showed the old profile.
    [Fact]
    public void AnOlderAnswerDoesNotReplaceANewerGuess()
    {
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        line.Took(pause, new State(Paused: true));
        Assert.Equal(new State(Paused: true, Profile: 3), screen);
        line.Took(pick, new State(Paused: true, Restarting: true, Profile: 3));
        Assert.Equal(new State(Paused: true, Restarting: true, Profile: 3), screen);
        // The two answers differ, and the helper may have made the
        // first one last: it is asked.
        Assert.Equal(1, rereads);
    }

    /// The helper switched profile first and paused second, but the
    /// pause's answer came first and was passed over.
    [Fact]
    public void AnEarlierChangesNewerAnswerIsReadAgain()
    {
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        line.Took(pause, new State(Paused: true, Profile: 3));
        line.Took(pick, new State(Profile: 3));
        Assert.Equal(new State(Profile: 3), screen);
        Assert.Equal(1, rereads);
    }

    [Fact]
    public void TwoAnswersThatAgreeAreNotReadAgain()
    {
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        line.Took(pause, new State(Paused: true, Profile: 3));
        line.Took(pick, new State(Paused: true, Profile: 3));
        Assert.Equal(new State(Paused: true, Profile: 3), screen);
        Assert.Equal(0, rereads);
    }

    /// Three changes; the helper did the first one last (it ends
    /// paused), but the answers came in the order made. The last two
    /// agree with each other, not with the first.
    [Fact]
    public void AnAnswerPassedOverEarlierIsNotForgotten()
    {
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        var resume = Begin(s => s with { Paused = false });
        line.Took(pause, new State(Paused: true, Profile: 3));
        line.Took(pick, new State(Profile: 3));
        line.Took(resume, new State(Profile: 3));
        Assert.Equal(1, rereads);
    }

    /// A change taken without a state while another waits: the other
    /// one's answer may be the older.
    [Fact]
    public void AChangeTakenWithoutAStateWhileAnotherWaitsIsReadAgain()
    {
        // The older change ends without a state, the newer one's answer
        // looks fresh: only the trace of the first makes the line ask.
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        line.Dropped(pause);
        Assert.Equal(0, rereads);
        line.Took(pick, new State(Profile: 3));
        Assert.Equal(1, rereads);
        // The other order.
        pause = Begin(s => s with { Paused = true });
        pick = Begin(s => s with { Profile = 4 });
        line.Dropped(pick);
        Assert.Equal(1, rereads);
        line.Took(pause, new State(Paused: true));
        Assert.Equal(2, rereads);
    }

    /// A reading asked for while changes waited stays older than the
    /// screen however they ended.
    [Fact]
    public void AReadingAskedWhileChangesWaitedIsNeverShown()
    {
        // The last answer was not the newest change's.
        var first = Begin(s => s with { Restarting = true });
        var second = Begin(s => s with { Paused = true });
        var during = line.Mark;
        line.Took(second, new State(Paused: true));
        line.Took(first, new State(Restarting: true));
        Assert.False(line.Take(new State(Profile: 9), during));
        // Taken without a state.
        first = Begin(s => s with { Profile = 4 });
        during = line.Mark;
        line.Dropped(first);
        Assert.False(line.Take(new State(Profile: 9), during));
        // Refused.
        first = Begin(s => s with { Paused = true });
        second = Begin(s => s with { Profile = 5 });
        during = line.Mark;
        line.Refused(first);
        line.Refused(second);
        Assert.False(line.Take(new State(Profile: 9), during));
        // Asked after they ended: shown.
        Assert.True(line.Take(new State(Profile: 6), line.Mark));
        Assert.Equal(new State(Profile: 6), screen);
    }

    [Fact]
    public void AnswersInTheOtherOrderLeaveTheGuessesAndReadAgain()
    {
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        line.Took(pick, new State(Profile: 3));
        Assert.Equal(new State(Paused: true, Profile: 3), screen);
        Assert.Equal(0, rereads);
        line.Took(pause, new State(Paused: true));
        Assert.Equal(new State(Paused: true, Profile: 3), screen);
        Assert.Equal(1, rereads);
    }

    [Fact]
    public void ARefusalTakesTheGuessOffAndReadsTheHelper()
    {
        var pause = Begin(s => s with { Paused = true });
        line.Refused(pause);
        Assert.Equal(new State(), screen);
        Assert.Equal(1, rereads);
    }

    /// Leaving the refused guess would show "paused" beside "Could not
    /// pause"; putting back the state from before it would take the
    /// newer guess away.
    [Fact]
    public void ARefusedOlderChangeTakesOnlyItsOwnGuessAway()
    {
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        line.Refused(pause);
        Assert.Equal(new State(Profile: 3), screen);
        Assert.Equal(0, rereads);
        // The last answer was made after the refusal: it has the truth.
        line.Took(pick, new State(Restarting: true, Profile: 3));
        Assert.Equal(new State(Restarting: true, Profile: 3), screen);
        Assert.Equal(0, rereads);
    }

    [Fact]
    public void ARefusedNewerChangeTakesOnlyItsOwnGuessAway()
    {
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        line.Refused(pick);
        Assert.Equal(new State(Paused: true), screen);
        Assert.Equal(0, rereads);
        line.Took(pause, new State(Paused: true));
        // Its answer is older than the newest change shown: read again.
        Assert.Equal(1, rereads);
    }

    /// The helper took the pause while the profile switch waited; then
    /// the switch is refused. The pause stays on screen.
    [Fact]
    public void ARefusalKeepsTheGuessOfAChangeTheHelperTook()
    {
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        line.Took(pause, new State(Paused: true));
        Assert.Equal(new State(Paused: true, Profile: 3), screen);
        line.Refused(pick);
        Assert.Equal(new State(Paused: true), screen);
        Assert.Equal(1, rereads);
    }

    /// Two guesses of the same thing: the refused older one must not
    /// come back over the newer one.
    [Fact]
    public void ARefusedPauseUnderANewerResume()
    {
        screen = new State(Paused: true);
        var pause = Begin(s => s with { Paused = true });
        var resume = Begin(s => s with { Paused = false });
        line.Refused(pause);
        Assert.Equal(new State(Paused: false), screen);
        line.Took(resume, new State(Paused: false));
        Assert.Equal(new State(Paused: false), screen);
    }

    [Fact]
    public void WithNoStateOnScreenAChangeStillCounts()
    {
        screen = null;
        var reading = line.Mark;
        var pause = Begin(s => s with { Paused = true });
        Assert.Null(screen);
        Assert.False(line.Take(new State(), reading));
        line.Took(pause, new State(Paused: true));
        Assert.Equal(new State(Paused: true), screen);
    }

    [Fact]
    public void AReadingIsNotShownOverAChange()
    {
        var early = line.Mark;
        var pause = Begin(s => s with { Paused = true });
        var during = line.Mark;
        Assert.False(line.Take(new State(), early));
        Assert.False(line.Take(new State(), during));
        Assert.True(screen!.Paused);
        line.Took(pause, new State(Paused: true));
        // Asked before the answer: older than the screen.
        Assert.False(line.Take(new State(), early));
        Assert.False(line.Take(new State(), during));
        Assert.True(screen!.Paused);
        Assert.True(line.Take(new State(Paused: true, Profile: 5), line.Mark));
        Assert.Equal(new State(Paused: true, Profile: 5), screen);
    }

    [Fact]
    public void AnAnswerWithoutAGuessIsNotShownOverAGuess()
    {
        var check = line.Mark;
        var pause = Begin(s => s with { Paused = true });
        line.Answer(new State(Profile: 2), check);
        Assert.Equal(new State(Paused: true), screen);
        Assert.Equal(0, rereads);
        line.Took(pause, new State(Paused: true, Profile: 2));
        Assert.Equal(new State(Paused: true, Profile: 2), screen);
    }

    /// "Check the network" is answered while a pause waits, and passed
    /// over. Which of the two the helper did last is not known: read.
    [Fact]
    public void AnAnswerPassedOverWhileAChangeWaitedIsReadAgain()
    {
        var pause = Begin(s => s with { Paused = true });
        line.Answer(new State(Profile: 2), line.Mark);
        Assert.Equal(0, rereads);
        line.Took(pause, new State(Paused: true));
        Assert.Equal(new State(Paused: true), screen);
        Assert.Equal(1, rereads);
    }

    [Fact]
    public void AnAnswerPassedOverIsReadAgainWhenNothingWaits()
    {
        var check = line.Mark;
        var pause = Begin(s => s with { Paused = true });
        line.Took(pause, new State(Paused: true));
        line.Answer(new State(Profile: 2), check);
        Assert.Equal(new State(Paused: true), screen);
        Assert.Equal(1, rereads);
    }

    [Fact]
    public void AnAnswerIsShownAndOlderReadingsAreNot()
    {
        var reading = line.Mark;
        line.Answer(new State(Profile: 2), line.Mark);
        Assert.Equal(new State(Profile: 2), screen);
        Assert.False(line.Take(new State(), reading));
        Assert.Equal(new State(Profile: 2), screen);
    }

    /// The helper took the change but its state did not come with the
    /// answer: the guess stays and the helper is read.
    [Fact]
    public void AChangeTakenWithoutAStateReadsTheHelper()
    {
        var pick = Begin(s => s with { Profile = 4 });
        line.Dropped(pick);
        Assert.Equal(new State(Profile: 4), screen);
        Assert.Equal(1, rereads);
    }

    /// The finding: two readings under way at once; the slower, older
    /// one came back last.
    [Fact]
    public void AnOlderReadingDoesNotReplaceANewerOne()
    {
        var older = line.Mark;
        var newer = line.Mark;
        Assert.True(line.Take(new State(Paused: true), newer));
        Assert.False(line.Take(new State(), older));
        Assert.Equal(new State(Paused: true), screen);
        Assert.False(line.IsNewestReading(older));
        Assert.False(line.IsFresh(older));
        Assert.True(line.IsFresh(newer));
        Assert.Equal(0, rereads);
    }

    [Fact]
    public void ReadingsInTheOrderAskedAreBothShown()
    {
        var older = line.Mark;
        var newer = line.Mark;
        Assert.True(line.Take(new State(Profile: 2), older));
        Assert.True(line.Take(new State(Profile: 3), newer));
        Assert.Equal(new State(Profile: 3), screen);
    }

    [Fact]
    public void FailuresTakeTheirTurnAmongReadings()
    {
        var older = line.Mark;
        var newer = line.Mark;
        Assert.True(line.Take(new State(Paused: true), newer));
        Assert.False(line.Failed(older));
        var first = line.Mark;
        var second = line.Mark;
        Assert.True(line.Failed(second));
        Assert.False(line.Take(new State(), first));
        Assert.Equal(new State(Paused: true), screen);
    }

    /// Not shown while a change waits, but still newer than the
    /// readings asked for before it.
    [Fact]
    public void AReadingPassedOverForAChangeStillOrdersReadings()
    {
        var older = line.Mark;
        var newer = line.Mark;
        var change = line.Begin(s => s with { Profile = 5 });
        Assert.False(line.Take(new State(), newer));
        line.Took(change, new State(Profile: 5));
        Assert.False(line.Failed(older));
        Assert.Equal(new State(Profile: 5), screen);
    }

    /// A save's answer is not ordered against readings.
    [Fact]
    public void AnAnswerAfterANewerReadingIsShown()
    {
        var check = line.Mark;
        var reading = line.Mark;
        Assert.True(line.Take(new State(Profile: 1), reading));
        line.Answer(new State(Profile: 2), check);
        Assert.Equal(new State(Profile: 2), screen);
        Assert.Equal(0, rereads);
    }
}
