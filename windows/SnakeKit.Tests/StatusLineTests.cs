using SnakeKit;
using Xunit;

public class StatusLineTests
{
    /// A stand-in for the helper's state.
    private sealed record State(bool Paused = false, bool Restarting = false, int Profile = 1);

    private State? screen = new();
    private int rereads;
    private readonly StatusLine<State> line;

    public StatusLineTests() => line = new StatusLine<State>(s => screen = s, () => rereads++);

    private int Begin(Func<State, State> guess) => line.Begin(() => screen = guess(screen!));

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
        Assert.Equal(0, rereads);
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
    public void ARefusalPutsBackWhatWasShownAndReadsTheHelper()
    {
        var before = screen;
        var pause = Begin(s => s with { Paused = true });
        line.Refused(pause, before);
        Assert.Equal(new State(), screen);
        Assert.Equal(1, rereads);
    }

    /// Putting back the state from before an older change would take
    /// the newer guess away with it.
    [Fact]
    public void ARefusedOlderChangeLeavesTheNewerGuess()
    {
        var before = screen;
        var pause = Begin(s => s with { Paused = true });
        var pick = Begin(s => s with { Profile = 3 });
        line.Refused(pause, before);
        Assert.Equal(new State(Paused: true, Profile: 3), screen);
        Assert.Equal(0, rereads);
        // The last answer was made after the refusal: it has the truth.
        line.Took(pick, new State(Profile: 3));
        Assert.Equal(new State(Profile: 3), screen);
        Assert.Equal(0, rereads);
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

    [Fact]
    public void ADroppedChangeReadsTheHelper()
    {
        var pick = Begin(s => s with { Profile = 4 });
        line.Dropped(pick);
        Assert.Equal(new State(Profile: 4), screen);
        Assert.Equal(1, rereads);
    }
}
