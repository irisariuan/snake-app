using Xunit;

namespace SnakeKit.Tests;

public class OpenListTests
{
    private const string Web = "https://lists.example/x";

    private static RuleListImport Sites(int left, params string[] lines) => new() { List = new() { Domains = [.. lines] }, LeftOutCount = left };
    private static MitmListImport Tab(int left, params string[] lines) => new() { List = new() { Lines = [.. lines] }, LeftOutCount = left };

    private static Task<OpenList> Read(RuleListImport? sites, MitmListImport? tab, string text = "x", bool mitm = true) => OpenList.Read(text, "x", Web,
        _ => sites is null ? throw new InvalidOperationException("no rule list") : Task.FromResult(sites),
        mitm ? _ => tab is null ? throw new InvalidOperationException("no MITM list") : Task.FromResult(tab) : null);

    [Fact]
    public async Task FindsOutTheKind()
    {
        // Sites are both: a list for the rules, as it was before.
        Assert.False((await Read(Sites(0, "a.example"), Tab(0, "a.example"))).IsMitm);
        Assert.False((await Read(Sites(2, "a.example"), Tab(2, "a.example"))).IsMitm);
        Assert.False((await Read(Sites(2, "a.example"), null)).IsMitm);
        var l = await Read(Sites(2, "a.example"), Tab(0, "a.example", "replace:a.example;text:a;to:b"));
        Assert.True(l.IsMitm);
        Assert.Equal(("x", Web), (l.AsMitm.List.Name, l.AsMitm.List.Source));
        Assert.True((await Read(null, Tab(0, "script:x"))).IsMitm);
        // Not where MITM lists cannot be saved, nor for a text that says what it is.
        Assert.False((await Read(Sites(2, "a.example"), Tab(0, "a.example"), mitm: false)).IsMitm);
        Assert.False((await Read(Sites(2, "a.example"), Tab(0, "a.example"), "@rules 2.1\nx")).IsMitm);
        // Neither: why it is no rule list.
        Assert.Equal("no rule list", (await Assert.ThrowsAsync<InvalidOperationException>(() => Read(null, null))).Message);
        Assert.Equal("no rule list", (await Assert.ThrowsAsync<InvalidOperationException>(() => Read(null, null, mitm: false))).Message);
    }

    [Fact]
    public void ChangesWithWhatWasTyped()
    {
        var l = new OpenList().Changed("Ads", "", "a.example\r\r# x\rreplace:a.example;text:a;to:b");
        Assert.True(l.IsMitm && l.Typed);
        Assert.Equal("Ads", l.AsMitm.List.Name);
        Assert.Equal(["a.example", "# x", "replace:a.example;text:a;to:b"], l.AsMitm.List.Lines);
        l = l.Changed("Ads 2", Web, "b.example\n# y");
        Assert.False(l.IsMitm);
        Assert.Equal(("Ads 2", Web, "b.example\n# y"), (l.AsRules.List.Name, l.AsRules.List.Source, l.AsRules.List.Text()));
        Assert.False(new OpenList().Changed("", "", "").Typed);
    }

    [Fact]
    public async Task KeepsWhatTheOtherReaderMade()
    {
        var l = await Read(Sites(2, "a.example"), Tab(3, "a.example"));
        var tab = l.Changed("x", Web, "a.example");
        Assert.NotNull(tab.AsMitm.Note);
        Assert.False(tab.Typed);
        var back = tab.Changed("x", Web, null);
        Assert.Equal(Json.Write(l.AsRules), Json.Write(back.AsRules));
        // Something was typed: that counts.
        var typed = back.Changed("x", Web, "b.example");
        Assert.Equal(["b.example"], typed.AsMitm.List.Lines);
        Assert.Null(typed.AsMitm.Note);
    }
}
