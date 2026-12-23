using SnakeKit;
using Xunit;

/// A screen and a helper for SaveQueue: configurations are lists of
/// words, and the helper refuses every list that holds a refused word.
public class SaveQueueTests
{
    private sealed class FarEnd
    {
        public List<string> Screen = [];
        public List<string> Has = [];
        public HashSet<string> Refused = [];
        /// Every configuration that reached the helper, in order.
        public List<string> Sent = [];
        /// The helper takes a save, and its answer does not arrive.
        public bool LoseAnswers;
        /// The helper cannot be asked what it has.
        public bool Down;
        /// How often the queue said the screen may not show what the helper has.
        public int Unsure;
        /// Saves, and readings of what the helper has, wait for Go().
        public bool HoldSaves, HoldReads;
        private readonly Queue<TaskCompletionSource> held = new();
        public readonly SaveQueue<List<string>> Queue;

        public FarEnd()
        {
            Queue = new SaveQueue<List<string>>(
                () => Screen,
                c => Screen = c,
                async next =>
                {
                    Sent.Add(string.Join(" ", next));
                    await Wait(HoldSaves);
                    if (next.FirstOrDefault(Refused.Contains) is { } word) throw new InvalidOperationException("no " + word);
                    Has = next;
                    if (LoseAnswers) throw new IOException("lost");
                },
                async () =>
                {
                    await Wait(HoldReads);
                    if (Down) throw new IOException("down");
                    return Has;
                },
                () => Unsure++,
                e => e.Message,
                (has, sent) => has.SequenceEqual(sent),
                TimeSpan.FromMilliseconds(300));
        }

        public int WaitingCalls => held.Count;

        private Task Wait(bool hold)
        {
            if (!hold) return Task.CompletedTask;
            // Continuations run inside Go(), on the test's thread.
            var gate = new TaskCompletionSource();
            held.Enqueue(gate);
            return gate.Task;
        }

        /// Lets the oldest waiting call through.
        public void Go() => held.Dequeue().SetResult();
    }

    private static string Words(List<string> c) => string.Join(" ", c);

    /// The outcome of a save that must have ended by now.
    private static async Task<SaveQueue<List<string>>.Outcome> Ended(Task<SaveQueue<List<string>>.Outcome> save)
    {
        Assert.True(save.IsCompleted, "the save has not ended yet");
        return await save;
    }

    /// The helper took the change and only the answer was lost: it is not
    /// told as undone, and the change made after it goes on.
    [Fact]
    public async Task ALostAnswerIsNoRefusal()
    {
        var far = new FarEnd { LoseAnswers = true, HoldSaves = true };
        var first = far.Queue.Add(["a"]);
        var second = far.Queue.Add(["a", "b"]);
        far.Go();
        Assert.True((await Ended(first)).Saved);
        Assert.Equal("a b", Words(far.Screen));
        far.Go();
        Assert.True((await Ended(second)).Saved);
        Assert.Equal(["a", "a b"], far.Sent);
        Assert.Equal("a b", Words(far.Screen));
    }

    /// The bug this guards: the answer to an older save was shown while
    /// a newer change was on screen, which then flicked back.
    [Fact]
    public async Task ANewerChangeStaysOnScreenWhileAnOlderSaveEnds()
    {
        var far = new FarEnd { HoldSaves = true, HoldReads = true };
        var first = far.Queue.Add(["a"]);
        var second = far.Queue.Add(["a", "b"]);
        Assert.Equal("a b", Words(far.Screen));
        Assert.Equal(["a"], far.Sent);
        far.Go();
        // The first save is through; the second is at the helper.
        Assert.True((await Ended(first)).Saved);
        Assert.Equal(["a", "a b"], far.Sent);
        Assert.Equal("a", Words(far.Has));
        Assert.Equal("a b", Words(far.Screen));
        far.Go();
        // The newest save reads the helper's copy back.
        Assert.Equal(1, far.WaitingCalls);
        far.Go();
        Assert.True((await Ended(second)).Saved);
        Assert.Equal("a b", Words(far.Screen));
        Assert.Same(far.Has, far.Screen);
    }

    /// A change made while the newest save reads the helper's copy back
    /// is not replaced by that copy.
    [Fact]
    public async Task AChangeMadeDuringTheReadBackStaysOnScreen()
    {
        var far = new FarEnd { HoldReads = true };
        var first = far.Queue.Add(["a"]);
        Assert.Equal(1, far.WaitingCalls);
        var second = far.Queue.Add(["a", "b"]);
        far.Go();
        Assert.True((await Ended(first)).Saved);
        Assert.Equal("a b", Words(far.Screen));
        far.Go();
        Assert.True((await Ended(second)).Saved);
        Assert.Equal("a b", Words(far.Has));
    }

    /// The bug this guards: after a refusal the next save in line still
    /// went out, and it carried the refused change with it.
    [Fact]
    public async Task ARefusedChangeIsNotSentAgainWithTheNextOne()
    {
        var far = new FarEnd { Has = ["start"], Screen = ["start"], Refused = ["a"], HoldSaves = true };
        var first = far.Queue.Add(["start", "a"]);
        var second = far.Queue.Add(["start", "a", "b"]);
        var third = far.Queue.Add(["start", "a", "b", "c"]);
        far.Go();
        Assert.Equal(new SaveQueue<List<string>>.Outcome("no a", false, 2), (await Ended(first)));
        Assert.Equal(0, far.Unsure);
        Assert.Equal(new SaveQueue<List<string>>.Outcome(SaveQueue<List<string>>.UndoneWithEarlier, true), (await Ended(second)));
        Assert.True((await Ended(third)).Undone);
        Assert.Equal(["start a"], far.Sent);
        Assert.Equal("start", Words(far.Screen));
        // A change made after the screen went back is saved as usual.
        far.HoldSaves = false;
        var fourth = far.Queue.Add(["start", "d"]);
        Assert.True((await Ended(fourth)).Saved);
        Assert.Equal("start d", Words(far.Has));
        Assert.Equal("start d", Words(far.Screen));
    }

    /// A change made while the helper is asked what it has is made on
    /// top of the refused one too.
    [Fact]
    public async Task AChangeMadeWhileTheHelperIsAskedIsUndoneToo()
    {
        var far = new FarEnd { Refused = ["a"], HoldReads = true };
        var first = far.Queue.Add(["a"]);
        Assert.Equal(1, far.WaitingCalls);
        var second = far.Queue.Add(["a", "x"]);
        Assert.Equal("a x", Words(far.Screen));
        far.Go();
        Assert.Equal(new SaveQueue<List<string>>.Outcome("no a", false, 1), await Ended(first));
        Assert.True((await Ended(second)).Undone);
        Assert.Equal(["a"], far.Sent);
        Assert.Empty(far.Screen);
    }

    /// The helper cannot say what it has: the screen shows what it
    /// showed before the refused change.
    [Fact]
    public async Task AnUnreachableHelperPutsBackWhatWasShownBefore()
    {
        var far = new FarEnd { Has = ["start"], Screen = ["start"] };
        Assert.True((await Ended(far.Queue.Add(["start", "a"]))).Saved);
        far.Refused = ["b"];
        far.Down = true;
        var refused = far.Queue.Add(["start", "a", "b"]);
        Assert.Equal("no b", (await Ended(refused)).Why);
        Assert.Equal("start a", Words(far.Screen));
        // The app is told to read the helper's configuration again:
        // the screen may not show what the helper has.
        Assert.Equal(1, far.Unsure);
    }

    [Fact]
    public void RefusalWords()
    {
        Assert.Equal("", SaveQueue<int>.AlsoUndone(0));
        Assert.Equal(" The change made after it was undone too.", SaveQueue<int>.AlsoUndone(1));
        Assert.Equal(" The 3 changes made after it were undone too.", SaveQueue<int>.AlsoUndone(3));
    }

    /// Other work (pause, restart a tunnel) keeps its place in the same
    /// line, and a failure in it does not stop the line.
    [Fact]
    public async Task OtherWorkTakesItsTurnInTheSameLine()
    {
        var far = new FarEnd { HoldSaves = true };
        var order = new List<string>();
        var save = far.Queue.Add(["a"]);
        var failing = far.Queue.InTurn<int>(() => { order.Add("fails"); throw new InvalidOperationException("no"); });
        var after = far.Queue.InTurn(() => { order.Add("after"); return Task.FromResult(far.Sent.Count); });
        Assert.Empty(order);
        far.Go();
        // The save reads the helper's copy back before the next in line runs.
        Assert.True((await Ended(save)).Saved);
        await Assert.ThrowsAsync<InvalidOperationException>(() => failing);
        Assert.Equal(1, await after);
        Assert.Equal(["fails", "after"], order);
    }

    /// The regular reading must not take a change off the screen: not
    /// one whose save still waits, and not one made while the helper
    /// was asked (its save may have ended before the reading arrived).
    [Fact]
    public async Task AReadingOlderThanTheScreenIsNotShown()
    {
        var far = new FarEnd { Has = ["start"] };
        // Nothing waits: the helper's configuration is shown.
        Assert.True(await far.Queue.Reread());
        Assert.Equal("start", Words(far.Screen));
        // A save waits: no reading.
        far.HoldSaves = true;
        var save = far.Queue.Add(["start", "a"]);
        Assert.False(await far.Queue.Reread());
        Assert.Equal("start a", Words(far.Screen));
        far.Go();
        Assert.True((await Ended(save)).Saved);
        // A change is made, and saved, while the helper is asked: the
        // reading, taken before it, is dropped.
        far.HoldSaves = false;
        far.HoldReads = true;
        var reading = far.Queue.Reread();
        Assert.Equal(1, far.WaitingCalls);
        far.HoldReads = false;
        Assert.True((await Ended(far.Queue.Add(["start", "a", "b"]))).Saved);
        far.Go();
        Assert.False(await reading);
        Assert.Equal("start a b", Words(far.Screen));
    }

    /// A change behind a slow save is lost when the app ends before its
    /// turn; one that reached the helper is not, however long that takes.
    [Fact]
    public async Task AChangeBehindASlowSaveIsNotSentYet()
    {
        var far = new FarEnd { HoldSaves = true };
        Assert.Equal(0, far.Queue.Unsent);
        var first = far.Queue.Add(["a"]);
        var second = far.Queue.Add(["a", "b"]);
        Assert.Equal(2, far.Queue.Unsent);
        while (far.Queue.Unsent == 2) await Task.Delay(20);
        // The first is with the helper, which has not answered it.
        Assert.False(first.IsCompleted);
        Assert.Equal(1, far.Queue.Unsent);
        far.Go();
        Assert.True((await first).Saved);
        while (far.WaitingCalls == 0) await Task.Delay(5);
        Assert.Equal(["a", "a b"], far.Sent);
        far.Go();
        Assert.True((await second).Saved);
        await Assert.ThrowsAsync<InvalidOperationException>(() => far.Queue.InTurn<int>(() => throw new InvalidOperationException()));
        while (far.Queue.Unsent > 0) await Task.Delay(5);
        // Asking the helper for its state is no change.
        var asking = new TaskCompletionSource<int>();
        var asked = far.Queue.InTurn(() => asking.Task, change: false);
        Assert.Equal(0, far.Queue.Unsent);
        asking.SetResult(1);
        Assert.Equal(1, await asked);
        Assert.Equal(0, far.Queue.Unsent);
    }

    /// What the helper changes by itself takes its turn, and a newer change
    /// stays on screen.
    [Fact]
    public async Task ACallTakesItsTurnBetweenTheSaves()
    {
        var far = new FarEnd { Screen = ["a", "followed"], Has = ["a", "followed"], HoldSaves = true };
        var first = far.Queue.Add(["a", "followed", "b"]);
        var asked = false;
        var call = far.Queue.Call(c => [.. c.Where(w => w != "followed")], () =>
        {
            asked = true;
            far.Has = ["a", "b", "by-helper"];
            return Task.CompletedTask;
        });
        Assert.Equal("a b", Words(far.Screen));
        var last = far.Queue.Add(["a", "b", "c"]);
        Assert.False(asked);
        far.Go();
        Assert.True((await Ended(first)).Saved);
        Assert.True((await Ended(call)).Saved);
        Assert.True(asked);
        Assert.Equal("a b c", Words(far.Screen));
        far.Go();
        Assert.True((await Ended(last)).Saved);
    }

    /// Refused: the screen goes back, with what was changed since. A call
    /// that showed nothing takes nothing with it.
    [Fact]
    public async Task ARefusedCallIsUndone()
    {
        var far = new FarEnd { Screen = ["a"], Has = ["a"] };
        var gate = new TaskCompletionSource();
        var call = far.Queue.Call(c => [.. c, "x"], async () => { await gate.Task; throw new IOException("no x"); });
        var later = far.Queue.Add(["a", "x", "y"]);
        gate.SetResult();
        Assert.Equal(new("no x", false, 1), await Ended(call));
        Assert.True((await Ended(later)).Undone);
        Assert.Equal("a", Words(far.Screen));
        Assert.Empty(far.Sent);

        gate = new();
        var quiet = far.Queue.Call(null, async () => { await gate.Task; throw new IOException("no"); });
        var kept = far.Queue.Add(["a", "z"]);
        gate.SetResult();
        Assert.Equal(new("no", false), await Ended(quiet));
        Assert.True((await Ended(kept)).Saved);
        Assert.Equal("a z", Words(far.Screen));
    }

    /// Made, with a word about it; and one whose answer was lost while the
    /// helper is gone.
    [Fact]
    public async Task WhatBecameOfACallIsAsked()
    {
        var far = new FarEnd { Screen = ["a"], Has = ["a"] };
        var made = await Ended(far.Queue.Call(c => [.. c, "z"], () =>
        {
            far.Has = ["a", "z"];
            throw new IOException("but");
        }));
        Assert.Equal(new(null, false, Note: "but"), made);
        Assert.Equal("a z", Words(far.Screen));
        far.Down = true;
        var lost = await Ended(far.Queue.Call(null, () => throw new IOException("lost")));
        Assert.Equal(new("lost", false, 0, true), lost);
        Assert.Equal(1, far.Unsure);
        Assert.Equal("a z", Words(far.Screen));
    }
}
