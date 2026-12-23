using SnakeKit;
using Xunit;

public class PairingTests
{
    [Fact]
    public void SixtyFourIconsInHandshakeOrder()
    {
        Assert.Equal(64, PairingIcons.All.Length);
        Assert.Equal("Fork", PairingIcons.Number(0)!.Name);
        Assert.Equal("User", PairingIcons.Number(63)!.Name);
        Assert.Null(PairingIcons.Number(64));
        Assert.All(PairingIcons.All, i => Assert.NotEmpty(i.Shapes));
        Assert.StartsWith("F0 M", PairingIcons.All[0].Shapes[0].Markup);
    }

    [Fact]
    public void PairTargetFromText()
    {
        Assert.Equal("snakey-pair:192.168.50.1:7445,home.example.net:7445",
            Snakey.PairTarget("scan: snakey-pair:192.168.50.1:7445,home.example.net:7445 \n"));
        Assert.Equal("203.0.113.7", Snakey.PairTarget(" 203.0.113.7 "));
        Assert.Null(Snakey.PairTarget("snakey-pair:"));
        Assert.Null(Snakey.PairTarget("two words"));
        Assert.Null(Snakey.PairTarget("https://x"));
    }

    [Fact]
    public void AnswersFromTheHelper()
    {
        var j = Json.Read<PairJoin>("""{"id":"ab12","icons":[{"n":3,"name":"Sidewinder"}]}""");
        Assert.Equal("ab12", j.Id);
        Assert.Equal(3, j.Icons[0].N);
        Assert.False(j.Enter);
        Assert.True(Json.Read<PairJoin>("""{"id":"ab12","enter":true,"icons":[]}""").Enter);
        var ok = Json.Read<PairResult>("""{"conf":"{}","pin":"sha256:1","mamba_key":"k","listed":"pc"}""");
        Assert.Equal("k", ok.Made!.MambaKey);
        var no = Json.Read<PairResult>("""{"error":"the icons differ"}""");
        Assert.Null(no.Made);
    }

    [Fact]
    public void RequestsAsTheHelperReadsThem()
    {
        Assert.Equal("""{"entered":[{"n":3,"color":4},{"n":0,"color":0}]}""", PairAnswer.Entered([new(3, 4), new(0, 0)]).Body);
        Assert.Equal("""{"colors":true}""", PairAnswer.Wait);
        Assert.Equal("""{"where":"h:1","name":"PC","colors":true}""", PairAnswer.Join("h:1", "PC"));
    }

    [Fact]
    public void EntryHoldsAsManyIconsAsTheOtherSideShows()
    {
        var e = new PairEntry(4);
        foreach (var n in new[] { 5, 5, 0 }) e.Add(n);
        Assert.False(e.IsFull);
        e.Add(63);
        e.Add(1);
        Assert.True(e.IsFull);
        Assert.Equal([5, 5, 0, 63], e.Numbers);
    }

    [Fact]
    public void GroupsHoldEveryIconOnceAndColoursHaveTheirNumbers()
    {
        Assert.Equal(Enumerable.Range(0, 64), PairingGroup.All.SelectMany(g => g.Icons).Order());
        Assert.All(PairingGroup.All, g => Assert.Equal(8, g.Icons.Length));
        Assert.Equal(6, PairingGroup.Of(6)!.Icons[0]);
        Assert.Null(PairingGroup.Of(64));
        // snakey/pair/icons.go ColorNames, in order.
        Assert.Equal(["Red", "Yellow", "Green", "Blue", "Purple"], PairColor.All.Select(c => c.Mark.Name));
        Assert.Null(PairColor.Number(5));
        Assert.Null(PairColor.Number(null));
    }

    [Fact]
    public void EntryHoldsFiveIconsInTheirColours()
    {
        var e = PairEntry.OfServer();
        foreach (var (n, c) in new[] { (6, 0), (6, 3), (40, 3), (0, 4) })
        {
            e.Color = c;
            e.Add(n);
        }
        Assert.False(e.IsFull);
        e.Undo();
        foreach (var n in new[] { 63, 1, 2 }) e.Add(n);
        Assert.True(e.IsFull);
        Assert.Equal([new(6, 0), new(6, 3), new(40, 3), new(63, 4), new(1, 4)], e.Picks);
        Assert.Equal("Blue Key", e.Picks[1].Name);
        Assert.Equal("Key", new PairPick(6).Name);
    }

    [Fact]
    public void EntryHoldsPlainIcons()
    {
        var e = new PairEntry(7);
        e.Undo();
        e.Add(64);
        e.Add(-1);
        Assert.Empty(e.Numbers);
        foreach (var n in new[] { 5, 5, 0, 63, 1, 2 }) e.Add(n);
        Assert.False(e.IsFull);
        e.Add(3);
        e.Add(4);
        Assert.True(e.IsFull);
        Assert.Equal([5, 5, 0, 63, 1, 2, 3], e.Numbers);
        e.Undo();
        Assert.Equal([5, 5, 0, 63, 1, 2], e.Numbers);
    }
}
