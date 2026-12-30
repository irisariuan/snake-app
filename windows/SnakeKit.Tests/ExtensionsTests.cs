using System.Text.Json;
using Xunit;

namespace SnakeKit.Tests;

public class ExtensionsTests
{
    private static ClientConfig Config(string? domain = null, string? mitm = null) => new()
    {
        Extensions = [new() { Name = "Work", Code = "x" }],
        Policies = [new() { Id = 1, Name = "P", Domains = domain is null ? [] : [domain], Mitm = mitm is null ? [] : [mitm] }],
    };

    [Theory]
    [InlineData("extension:work", 1)]
    [InlineData("extension[onfail=block]:Work;is:late", 1)]
    [InlineData("if:extension:WORK", 1)]
    [InlineData("extension : work", 1)]
    [InlineData("extension [onfail=block] : work", 1)]
    [InlineData("extension:work2", 0)]
    [InlineData("extension:my-work", 0)]
    [InlineData("work", 0)]
    [InlineData("noextension:work", 0)]
    public void FindsThePoliciesThatAsk(string line, int n) => Assert.Equal(n, Config(line).PoliciesAsking("Work").Count);

    [Fact]
    public void FindsMitmRules()
    {
        Assert.Single(Config(mitm: "extension:example.com;run:\"work\"").PoliciesAsking("Work"));
        Assert.Empty(Config(mitm: "extension:example.com;run:work-2").PoliciesAsking("Work"));
    }

    [Fact]
    public void ChecksWhatIsSaved()
    {
        var c = Config("extension:work");
        foreach (var bad in new[] { "", "-a", "a b", "a:b", new string('a', 65), "a\U000E002D" }) Assert.NotNull(c.SaveExtension(new() { Name = bad }, null));
        foreach (var good in new[] { "work²", "partⅣ", "a.b_c-1" }) Assert.Null(ExtensionCode.NameProblem(good));
        Assert.NotNull(c.SaveExtension(new() { Name = "WORK" }, null));
        Assert.Contains("P", c.SaveExtension(new() { Name = "other" }, "Work"));
        Assert.NotNull(c.SaveExtension(new() { Name = "a", Code = new string('é', ExtensionCode.Most / 2 + 1) }, null));
        Assert.Null(c.SaveExtension(new() { Name = " work ", Code = "y" }, "Work"));
        Assert.Null(c.SaveExtension(new() { Name = "cafe\u0301" }, null));
        Assert.Equal(["work", "caf\u00e9"], c.Extensions.Select(x => x.Name));
        Assert.Null(new ClientConfig { Extensions = [new() { Name = "s\u0131ra" }] }.Extension("sira"));
        c.RemoveExtension("CAF\u00c9");
        Assert.Single(c.Extensions);
    }

    [Fact]
    public void AlwaysSendsTheCodeAndKeepsWhatItDoesNotKnow()
    {
        // Without the field the helper keeps what it has.
        Assert.Contains("\"extensions\":[]", Json.Write(new ClientConfig()));
        var c = Json.Read<ClientConfig>("""{"extensions":[{"name":"a","code":"x","later":1}]}""");
        Assert.Equal("x", c.Copy().Extension("A")!.Code);
        Assert.Contains("\"later\":1", Json.Write(c));
    }

    [Fact]
    public void MakesANameOfAFile()
    {
        Assert.Equal("work-hours", ExtensionCode.NameOf("work hours.js"));
        Assert.Equal("js", ExtensionCode.NameOf(".js"));
        Assert.Equal("ключ-1", ExtensionCode.NameOf("ключ 1.js"));
        Assert.Equal("a", ExtensionCode.NameOf("_a.js"));
        Assert.Equal(21, ExtensionCode.NameOf(new string('名', 30) + ".js").Length);
        Assert.Equal("caf\u00e9", ExtensionCode.NameOf("cafe\u0301.js"));
    }

    [Fact]
    public void FindsALine()
    {
        Assert.Equal((2, 4), Extensions.LineRange("a\nbc\n\nd", 2));
        Assert.Null(Extensions.LineRange("a\nbc\n\nd", 3));
        Assert.Equal((6, 7), Extensions.LineRange("a\nbc\n\nd", 4));
        Assert.Null(Extensions.LineRange("a\nbc\n\nd", 5));
        Assert.DoesNotContain('\r', ExtensionCode.Start + ExtensionCode.StartMessages);
    }

    [Fact]
    public void ReadsWhatTheCodeAnswered()
    {
        static ExtensionTrial T(string s) => Json.Read<ExtensionTrial>(s);
        Assert.Equal(["request"], T("""{"info":{"functions":["request"]}}""").Info!.Names);
        var bad = T("""{"error":{"kind":"syntax","message":"unexpected token","line":3,"column":1}}""");
        Assert.True(bad.Info is null && bad.Outcome is null && bad.Error!.Shown.Contains('3'));
        Assert.Contains("yes", T("""{"verdict":{"yes":true}}""").Outcome);
        Assert.Contains("late", T("""{"verdict":{"word":"late"}}""").Outcome);
        Assert.Contains("says no", T("""{"verdict":{}}""").Outcome);
        Assert.Contains("nothing", T("""{"change":{},"lines":[{"number":1,"text":"GET /"}]}""").Outcome);
        Assert.Contains("changes this", T("""{"change":{},"lines":[{"kind":"-","text":"a: b"}]}""").Outcome);
        Assert.NotNull(T("""{"change":{},"body_state":"cut"}""").BodyNote);
        Assert.Null(T("""{"change":{}}""").BodyNote);
    }

    [Fact]
    public void SaysWhenOneIsPaused()
    {
        var s = Json.Read<HelperStatus>("""{"version":"1","extensions":[{"name":"a","allowed":true,"paused":"2026-12-24T10:00:00Z"}]}""");
        Assert.True(s.ExtensionPaused);
        Assert.Equal("An extension is paused", new TraySummary(s, DateTimeOffset.Now).Title);
    }

    [Fact]
    public async Task TheDemoAsksAgainAfterAChange()
    {
        var demo = new DemoHelper();
        var info = (await demo.ExtensionsAsync())[1];
        Assert.True(!info.Allowed && info.Before is not null);
        var shown = await demo.ShownCodeAsync("clean-up");
        Assert.True(shown.Changed);
        await Assert.ThrowsAsync<HelperException>(() => demo.AllowExtensionAsync("clean-up", "other"));
        Assert.All(await demo.AllowExtensionAsync("clean-up", shown.Code), x => Assert.True(x.Allowed));
        Assert.False((await demo.ShownCodeAsync("clean-up")).Changed);
    }

    [Fact]
    public async Task SwitchesWhatItAsksFor()
    {
        var demo = new DemoHelper();
        var list = await demo.ExtensionsAsync();
        Assert.Equal([false, false, true], list.Select(x => x.HasStorage && x.HasSwitches));
        var shown = await demo.ShownCodeAsync("block-list");
        Assert.True(shown.HasSwitches && shown.Wishes.Count(w => !w.HasSwitch) == 1);
        Assert.EndsWith("named above:", shown.Warning);
        list = await demo.AllowExtensionAsync("block-list", shown.Code, new(["storage"], shown.Knows));
        Assert.Equal(["storage"], list[2].Wishes.Where(w => w.Open == true).Select(w => w.Door));

        var all = await demo.ExtensionStorageAsync("block-list");
        Assert.Equal(["Its own storage", "Shared storage \u201cseen\u201d"], all.Select(s => s.Title));
        Assert.Equal(["2 values \u00b7 3 KB", "1 value \u00b7 1 KB"], all.Select(s => s.Detail));
        var now = await demo.EmptyExtensionStorageAsync("block-list", "own");
        Assert.Equal(["Nothing in it", "1 value \u00b7 1 KB"], now.Select(s => s.Detail));
    }

    [Fact]
    public async Task OnlyWatches()
    {
        var demo = new DemoHelper();
        var shown = await demo.ShownCodeAsync("block-list");
        Assert.False(shown.Watch ?? false);
        var list = await demo.AllowExtensionAsync("block-list", shown.Code, new([], shown.Knows, Watch: true));
        Assert.True(list[2] is { Allowed: true, Watch: true } && (await demo.ShownCodeAsync("block-list")).Watch == true);
        list = await demo.AllowExtensionAsync("block-list", shown.Code);
        Assert.False(list[2].Watch ?? false);

        var log = Json.Read<List<ExtensionLogLine>>("""[{"time":"2026-12-24T10:00:00Z","text":"would block a.example","would":true}]""");
        Assert.True(log[0].Would == true && log[0].Shown.EndsWith("would block a.example"));
        Assert.False(new ExtensionTrial.Functions { Names = ["websocket", "timer"] }.CanTry);
        Assert.True(new ExtensionTrial.Functions { Names = ["timer", "request"] }.CanTry);
    }

    [Fact]
    public void ReadsWhatTheHelperSays()
    {
        var i = Json.Read<List<ExtensionInfo>>("""[{"name":"a","closed":true,"wishes":[{"door":"network a.example","kind":"network","sites":"a.example","text":"x"}]},{"name":"b","wishes":null}]""");
        Assert.True(i[0].Closed == true && i[0].HasSwitches && !i[0].HasStorage && i[1].Wishes.Count == 0);
        var c = Json.Read<ShownCode>("""{"code":"","lines":[],"wishes":[{"door":"to b","kind":"to","text":"x"}],"knows":[{"what":"contents","from":"a"}],"say":["x"],"pages":true}""");
        Assert.Equal([new("contents", "a")], c.Knows);
        Assert.Contains("whose pages it changes", c.Warning);
        // As the helper reads it.
        Assert.Equal("""{"what":"contents","from":"a"}""", Json.Write(c.Knows[0]));
    }
}
