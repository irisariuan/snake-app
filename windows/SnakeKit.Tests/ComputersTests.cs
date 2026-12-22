using SnakeKit;
using Xunit;

public class ComputersTests
{
    [Fact]
    public void ReadsTheHelpersAnswers()
    {
        var list = Json.Read<List<Computer>>("""[{"id":"a1","name":"Studio","addr":"192.168.1.5:7446","added":"2026-12-21T10:00:00Z"}]""");
        Assert.Equal(("a1", "Studio", "192.168.1.5:7446"), (list[0].Id, list[0].Name, list[0].Addr));
        Assert.Equal("Studio", Json.Read<ComputerPaired>("""{"id":"a1","name":"Studio","addr":"x:1"}""").Made?.Name);
        var no = Json.Read<ComputerPaired>("""{"error":"the icons differed"}""");
        Assert.Null(no.Made);
        Assert.Equal("the icons differed", no.Error);
        var c = Json.Read<ControlView>("""{"on":true,"port":9000,"controllers":[{"name":"Phone","pin":"p","added":"2026-12-21T10:00:00Z"}],"status":{"on":true,"running":false,"error":"in use","port":9000,"seen":[]}}""");
        Assert.True(c is { On: true, Port: 9000, Status: { On: true, Running: false, Error: "in use" } });
        Assert.Equal("Phone", Assert.Single(c.Controllers).Name);
        Assert.Empty(Json.Read<ControlView>("""{"on":false,"port":7446,"controllers":null,"status":{"on":false,"running":false}}""").Controllers);
    }

    /// Just switched, the words are still about the other position.
    [Theory]
    [InlineData(true, false, "Not tunnelled", "Not tunnelled")]
    [InlineData(true, false, "Off", "Turning on…")]
    [InlineData(false, false, "Blocked", "Off")]
    [InlineData(false, false, "Off", "Off")]
    [InlineData(true, true, "Off", "Its folder is off")]
    public void SaysHowAPolicyGoes(bool on, bool folderOff, string text, string detail) =>
        Assert.Equal(detail, new PolicySwitch { On = on, FolderOff = folderOff, Text = text }.Detail);

    /// Every call for a computer goes to that computer, never here.
    [Fact]
    public void CallsForAComputer()
    {
        Assert.Equal(("/v1/server", 15), HelperClient.Route("/v1/server", 15, null));
        Assert.Equal(("/v1/remote/a%2F1/server/pair/x/answer", 25), HelperClient.Route("/v1/server/pair/x/answer", 15, "a/1"));
    }

    [Fact]
    public void Addresses()
    {
        Assert.Equal("snake-control:192.168.1.5:7445", Snakey.ControlTarget(" snake-control:192.168.1.5:7445 "));
        Assert.Equal("192.168.1.5", Snakey.ControlTarget("192.168.1.5"));
        Assert.Null(Snakey.ControlTarget("a b"));
        Assert.Equal("snakey-pair:h:1", Snakey.PairTarget("x snakey-pair:h:1 y"));
    }

    [Fact]
    public async Task DemoAnswersForItsComputers()
    {
        var h = new DemoHelper();
        var was = await h.PoliciesAsync();
        var now = await h.SetPolicyAsync(was[0].Id, !was[0].On);
        Assert.NotEqual(was[0].On, now[0].On);
        Assert.Equal("nas", Assert.Single(await h.RemoveComputerAsync("studio")).Id);
        Assert.Empty((await h.RemoveControllerAsync("Phone")).Controllers);
        Assert.False((await h.SetControlAsync(false, 9000)).Status.Running);
    }

    private sealed class Far
    {
        public List<int> Value = [1, 2, 3];
        public bool Down;
        /// Holds the answers to changes back.
        public Task Gate = Task.CompletedTask;
        public List<int>? Screen;
        public EditLine<List<int>> Line;

        public Far(int patience = 0) => Line = new(v => Screen = v, async () =>
        {
            await Task.Yield();
            return Down ? throw new HelperException("down") : [.. Value];
        }, e => e.Message, patience);

        public Task<string?> Remove(int n, bool refuse = false, bool lose = false) => Line.Add(v => v.Remove(n), async () =>
        {
            await Gate;
            if (refuse) throw new HelperException("no");
            Value.Remove(n);
            return lose ? throw new HelperException("lost") : [.. Value];
        });
    }

    [Fact]
    public async Task ShowsAtOnceAndSends()
    {
        var far = new Far();
        await far.Line.Refresh();
        var gate = new TaskCompletionSource();
        far.Gate = gate.Task;
        var (a, b) = (far.Remove(1), far.Remove(3));
        Assert.Equal([2], far.Screen!);
        Assert.Equal(2, far.Line.Waiting);
        gate.SetResult();
        Assert.Null(await a);
        Assert.Null(await b);
        await far.Line.Settled();
        Assert.Equal([2], far.Screen!);
        Assert.Equal([2], far.Value);
    }

    [Fact]
    public async Task ARefusedChangeGoesBack()
    {
        var far = new Far();
        await far.Line.Refresh();
        Assert.Equal("no", await far.Remove(1, refuse: true));
        Assert.Equal([1, 2, 3], far.Screen!);
        far.Down = true;
        Assert.Equal("no\n\n" + EditLine<List<int>>.Unsure, await far.Remove(1, refuse: true));
    }

    /// Its answer was lost, but the change is there.
    [Fact]
    public async Task AChangeThatWasMadeIsNotRefused()
    {
        var far = new Far();
        await far.Line.Refresh();
        Assert.Null(await far.Remove(1, lose: true));
        Assert.Equal([2, 3], far.Screen!);
    }

    /// A few lost readings do not clear the screen of a computer.
    [Fact]
    public async Task Patience()
    {
        var far = new Far(patience: 2) { Down = true };
        await Assert.ThrowsAsync<HelperException>(far.Line.Refresh);
        far.Down = false;
        await far.Line.Refresh();
        far.Down = true;
        await far.Line.Refresh();
        await far.Line.Refresh();
        Assert.Equal([1, 2, 3], far.Screen!);
        await Assert.ThrowsAsync<HelperException>(far.Line.Refresh);
        Assert.Null(far.Screen);
    }

    /// A reading asked for before a pairing's result does not undo it.
    [Fact]
    public async Task AnOlderReadingDoesNotShow()
    {
        var far = new Far();
        var reading = far.Line.Refresh();
        far.Line.Took([9]);
        await reading;
        Assert.Equal([9], far.Screen!);
    }
}
