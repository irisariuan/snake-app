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

    /// Another device changed rules to version 2: the note names what was kept.
    [Theory]
    [InlineData("rules_apart", "Work (only here)", ", switched off.")]
    [InlineData("list_kept", "Work (version 1)", "goes on with the list as it was")]
    public void SaysWhatVersion2LeftApart(string kind, string copy, string says)
    {
        var text = new SyncNote { Kind = kind, Name = "Work\u202e", Copy = copy }.Text!;
        Assert.Contains($"\u201c{copy}\u201d", text);
        Assert.Contains(says, text);
        Assert.DoesNotContain('\u202e', text);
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

    [Fact]
    public void ReadsTheHomeDevicesPart()
    {
        var v = Json.Read<SyncHomeView>("""
            {"on":true,"port":7447,"devices":[{"name":"Pixel","pin":"sha256:a","added":"2026-12-29T07:00:00Z"}],"status":{"on":true,"running":true},
             "doc":{"tag":"t2","line":"l","at":"2026-12-29T08:00:00Z","by":"Pixel","size":9},"copies":[{"tag":"t1","at":"2026-12-28T08:00:00Z","size":8}],"link":"Studio"}
            """);
        Assert.True(v is { On: true, Status.Running: true, Damaged: false, FileError: "", Trouble: "", Doc: { Tag: "t2", By: "Pixel" } });
        Assert.Equal("Pixel", Assert.Single(v.Devices).Name);
        Assert.Equal("t1", Assert.Single(v.Copies).Tag);
        // One that was never on.
        v = Json.Read<SyncHomeView>("""{"on":false,"port":7447,"devices":null,"status":{"on":false,"running":false},"doc":{"tag":"","at":"0001-01-01T00:00:00Z","size":0},"copies":[]}""");
        Assert.True(v is { On: false, Devices.Count: 0, Copies.Count: 0, Doc.Tag: "" });
        Assert.True(Json.Read<SyncView>("""{"home":"Desk","here":true}""").Here);
    }

    [Fact]
    public async Task TheSampleHelperIsAHomeDevice()
    {
        var h = new DemoHelper();
        Assert.True((await h.SetSyncHomeAsync(true, 7447)).Status.Running);
        Assert.StartsWith(Snakey.SyncPrefix, (await h.SyncHomePairAsync()).Qr);
        Assert.True((await h.SyncHereAsync("Desk")).Here);
        Assert.Equal("Desk", Assert.Single((await h.SyncHomeAsync()).Devices).Name);
        Assert.Empty((await h.RemoveSyncDeviceAsync("Desk")).Devices);
    }

    [Fact]
    public void ReadsWhatIsOnlyHere()
    {
        var k = Json.Read<SyncKept>("""
            {"items":[{"kind":"policy","id":"1","name":"Work","here":true,"there":true},{"kind":"list","id":"L","name":"L","here":true,"taking":true}],
             "waits":[{"kind":"policy","id":"2","name":"B","why":[{"kind":"uses","item":{"kind":"list","id":"L"},"name":"a\u202eb"},{"kind":"later"}]}]}
            """);
        Assert.True(k.Find("policy", "1")!.Stays);
        Assert.False(k.Items[1].Stays);
        Assert.Equal("L", k.Waits[0].Why[0].Uses!.Id);
        Assert.DoesNotContain('\u202e', k.Waits[0].Why[0].Text);
        Assert.Null(k.Waits[0].Why[1].Uses);
        var v = Json.Read<SyncView>("""{"home":"Home PC","own_switches":true,"changes":[{"name":"Work","profile":"Trip","on":true,"id":"1/2"}]}""");
        Assert.True(v.OwnSwitches);
        Assert.Contains("Trip", Assert.Single(v.TakeQuestion()!.Changes).Text);
        Assert.Null(v.TakeQuestion());
        Assert.Equal(["C"], Json.Read<SyncView>("""{"ask":{"asks":"keep","used_by":["C"]}}""").TakeQuestion()!.Item!.UsedBy);
    }

    [Fact]
    public void KnowsWhatIsOnlyHere()
    {
        var c = Json.Read<ClientConfig>("""
            {"folders":[{"name":"Office","only_here":true},{"name":"Team","parent":"Office"}],
             "policies":[{"id":1,"name":"A","only_here":true},{"id":2,"name":"B","folder":"Team"},{"id":3,"name":"C"}]}
            """);
        Assert.Equal([true, true, false], c.Policies.Select(c.OnlyHere));
    }

    [Fact]
    public async Task TheSampleHelperKeepsThingsHere()
    {
        var h = new DemoHelper();
        Assert.Equal(SyncAsk.AsksKeep, (await h.KeepHereAsync("policy", "1", true, "")).TakeQuestion()!.Item!.Asks);
        Assert.Null((await h.KeepHereAsync("policy", "1", true, SyncAsk.Keep)).TakeQuestion());
        Assert.True((await h.SyncKeptAsync()).Find("policy", "1") is { Here: true, There: true });
    }

    [Fact]
    public async Task SavesTunnelsForAllDevices()
    {
        var read = Json.Read<SyncView>("""{"home":"Home PC","on":true,"tunnels":{"on":false,"saved":["t2"],"shares":{"u1":"all"}}}""");
        Assert.True(read.Syncs);
        Assert.False(read.Tunnels.IsSaved("t2"));
        SyncView? shown = null;
        var answer = new TaskCompletionSource<SyncView>();
        var line = new EditLine<SyncView>(v => shown = v, () => Task.FromResult(read), e => e.Message);
        await line.Refresh();
        var made = line.Add(v => v.Tunnels.Save(["t1"], true), () => answer.Task);
        Assert.True(shown!.Tunnels.IsSaved("t1"));
        answer.SetException(new HelperException("no"));
        Assert.Equal("no", await made);
        Assert.False(shown.Tunnels.On);
        // What is as usual is left out, as the helper does: made, though its answer was lost.
        Assert.Null(await line.Add(v => v.Tunnels.SetShare("u2", SyncTunnels.ShareSaved), () => throw new HelperException("lost")));
        // Taking one out does not switch it on.
        read.Tunnels.Save(["t2"], false);
        Assert.Equal(["t2"], read.Tunnels.Saved);
    }

    [Fact]
    public void AsksOnlyForTunnelsThatAreOnlyHere()
    {
        var c = Json.Read<ClientConfig>("""
            {"tunnels":[{"id":"t1","name":"One"},{"id":"t2","name":"Two"},{"id":"t3","name":"Three"}],
             "exits":[{"id":"e1","uid":"u1","name":"A","tunnels":["t1"]},{"id":"e2","uid":"u2","name":"B","only_here":true,"tunnels":["t1"]},
             {"id":"e3","uid":"u3","name":"C","missing":[{"kind":"tunnel","id":"m1","name":"Far"},{"kind":"tunnel","id":"own","type":"own"},{"kind":"router","id":"r"}]},
             {"id":"e4","name":"D","missing":[{"kind":"tunnel","id":"m1","name":"Far"}]}]}
            """);
        var t = new SyncTunnels { Saved = ["t2"], Shares = new() { ["u1"] = SyncTunnels.ShareAll } };
        List<string> all = ["t1", "t2", "t3", "gone"];
        // It shares its whole list already: only what is added.
        Assert.Equal(["t3"], t.ToAsk(c.Exits[0], all, SyncTunnels.ShareAll, c));
        Assert.Empty(t.ToAsk(c.Exits[0], all, SyncTunnels.ShareOwn, c));
        Assert.Empty(t.ToAsk(c.Exits[1], all, SyncTunnels.ShareAll, c));
        Assert.Equal(["t1", "t3"], t.ToAsk(c.Exits[2], all, SyncTunnels.ShareAll, c));
        Assert.Empty(t.ToAsk(c.Exits[3], all, SyncTunnels.ShareAll, c));
        Assert.Equal(["m1"], c.MissingTunnels().Select(m => m.Id()));
    }

    [Fact]
    public async Task TheSampleHelperSharesTunnels()
    {
        var h = new DemoHelper();
        Assert.True((await h.SaveTunnelsAsync(["office"], true)).Tunnels.IsSaved("office"));
        Assert.Equal(SyncTunnels.ShareAll, (await h.SetTunnelShareAsync("sample-e3", SyncTunnels.ShareAll, [])).Tunnels.Shares["sample-e3"]);
        Assert.False((await h.ShareTunnelsAsync(false, true)).Tunnels.On);
    }
}
