using SnakeKit;
using Xunit;

public class SyncTests
{
    [Fact]
    public void ReadsTheHelpersAnswers()
    {
        var v = Json.Read<SyncView>("""
            {"home":"Home PC","addr":"192.168.1.20:7447","on":true,"busy":false,"has_key":true,"last":"2026-12-29T07:44:46Z","link_name":"Studio",
             "notes":[{"id":"1","at":"2026-12-29T07:00:00Z","kind":"policy_twice","name":"Work","copy":"Work (Laptop)"},{"id":"2","kind":"arrived_off","names":["A","B"]}],"revision":"a-1","later":1}
            """);
        Assert.True(v is { Home: "Home PC", On: true, HasKey: true, Paired: true, LinkName: "Studio", Revision: "a-1", Error: null });
        Assert.Equal(7, v.Last!.Value.UtcDateTime.Hour);
        Assert.Contains("\u201cWork (Laptop)\u201d", v.Notes[0].Text);
        Assert.Contains("A, B", v.Notes[1].Text);
        var off = Json.Read<SyncView>("""{"home":"","on":false,"busy":false,"has_key":false,"notes":null}""");
        Assert.False(off.Paired);
        Assert.Empty(off.Notes);
        // What cannot be read may be a pairing.
        Assert.True(Json.Read<SyncView>("""{"file_error":"unexpected end"}""").Paired);
        Assert.Equal("wrong icons", Json.Read<SyncView>("""{"error":"wrong icons"}""").Error);
    }

    /// Names come from other devices, and a newer helper can say more.
    [Fact]
    public void NotesAreSafeToShow()
    {
        Assert.DoesNotContain('\u202e', new SyncNote { Kind = "exit", Name = "a\u202eb" }.Text!);
        Assert.DoesNotContain('\u202e', new SyncNote { Kind = "arrived_off", Names = ["a\u202eb"] }.Text!);
        Assert.Null(new SyncNote { Kind = "later" }.Text);
    }

    [Fact]
    public void Addresses()
    {
        Assert.Equal("snake-sync:192.168.1.5:7447", Snakey.SyncTarget(" snake-sync:192.168.1.5:7447 "));
        Assert.Equal("192.168.1.5", Snakey.SyncTarget("192.168.1.5"));
        Assert.Null(Snakey.SyncTarget("a b"));
    }

    /// A change on screen that waits for its answer is not the helper's word yet.
    [Fact]
    public async Task KnowsTheHelpersLastWord()
    {
        SyncView? shown = null;
        var answer = new TaskCompletionSource<SyncView>();
        var line = new EditLine<SyncView>(v => shown = v, () => Task.FromResult(new SyncView { Home = "Home PC" }), e => e.Message);
        Assert.Null(line.Known);
        await line.Refresh();
        var end = line.Add(v => v.Home = "", () => answer.Task);
        Assert.False(shown!.Paired);
        Assert.True(line.Known!.Paired);
        answer.SetResult(new());
        Assert.Null(await end);
        Assert.False(line.Known.Paired);
    }

    [Fact]
    public async Task TheSampleHelperSyncs()
    {
        var h = new DemoHelper();
        Assert.False((await h.SyncAsync()).Paired);
        var join = await h.SyncPairAsync((await h.SyncNearbyAsync())[0].Addr, "PC");
        Assert.NotNull((await h.SyncPairAnswerAsync(join.Id, PairAnswer.Stop)).Error);
        Assert.True((await h.SyncPairAnswerAsync(join.Id, PairAnswer.Entered([]))).HasKey);
        Assert.Equal(5, (await h.GiveSyncKeyAsync()).Enter.Count);
        Assert.False((await h.EndSyncAsync()).Paired);
    }
}
